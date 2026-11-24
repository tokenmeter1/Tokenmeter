import Foundation
import Network

/// The status endpoint: a small local HTTP server other programs ask for Tokenmeter's figures. Other parts of
/// the app add their own routes to it with `route`, so the app opens one port.
///
/// - `GET /status`: the `StatusReport` JSON (`?history=1` adds the last five minutes of samples).
/// - `GET /metrics`: the same figures in the Prometheus text format.
/// - `GET /`: a line saying what this is.
/// - `GET /shared/history`: the Usage and Performance history, only while Share Usage History is on (`SharedHistory`).
/// - `GET /shared/room`: the Machine Room frames of a stretch, for a machine filling in its own gaps, under the same setting (`SharedRoom`).
/// - `POST /mcp`: Tokenmeter as an MCP server for coding agents on this Mac (`MCP`).
///
/// Off until switched on in Settings. It listens on this Mac only unless "Let Other Machines Read It" is on, which
/// another Mac's Tokenmeter needs to show this one. It has no key: anyone who can reach the port can read the
/// model names, speeds and token counts, and nothing else.
@MainActor
final class StatusEndpoint: ObservableObject {
    static let shared = StatusEndpoint()

    enum Key {
        static let enabled = "statusEndpoint"
        static let network = "statusEndpointNetwork"
        static let port = "statusEndpointPort"
    }

    /// Why the endpoint isn't listening, when it should be, with a free port to move to when its own is taken.
    @Published private(set) var problem: PortProblem?
    @Published private(set) var listening = false
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "tokenmeter.status")

    typealias Handler = @MainActor (LocalRequest) -> LocalResponse
    private var routes: [String: Handler] = [:]

    private init() {
        route("GET", "/status") { request in
            LocalResponse(body: StatusEndpoint.report(history: request.has(query: "history=1") || request.has(query: "history=true")).json())
        }
        route("GET", "/metrics") { _ in
            LocalResponse(type: "text/plain; version=0.0.4; charset=utf-8", body: Data(StatusEndpoint.report(history: false).prometheus().utf8))
        }
        route("GET", "/") { _ in
            .text("Tokenmeter status endpoint. GET /status for JSON (add ?history=1 for the last five minutes), GET /metrics for Prometheus.\n")
        }
    }

    /// Adds a route to the local server, such as `route("POST", "/v1/agent-reports") { request in … }`.
    func route(_ method: String, _ path: String, _ handler: @escaping Handler) {
        routes["\(method.uppercased()) \(path)"] = handler
    }

    func respond(to request: LocalRequest) -> LocalResponse {
        // Another machine looking at this Mac keeps its figures fresh though its own window is shut.
        EngineMonitor.shared.noteAsked(request)
        if let handler = routes["\(request.method.uppercased()) \(request.path)"] { return handler(request) }
        let known = routes.keys.contains { $0.hasSuffix(" " + request.path) }
        return known ? .text("That method isn't answered here.\n", code: 405) : .text("Not found. Try /status or /metrics.\n", code: 404)
    }

    static var port: Int {
        let saved = Prefs.defaults.integer(forKey: Key.port)
        return (1...65535).contains(saved) ? saved : StatusReport.defaultPort
    }

    /// Starts, restarts or stops the listener to match the settings.
    func apply() {
        if ServiceLink.isClient {
            // The background service listens on this port; it only needs to know whether other machines may read it.
            let open = Prefs.defaults.bool(forKey: Key.enabled) && Prefs.defaults.bool(forKey: Key.network)
            if let problem = ServiceLink.change("POST", "/settings", json: ["shareStatus": open]) { AppStore.shared.errorMessage = problem }
            problem = nil
            listening = Prefs.defaults.bool(forKey: Key.enabled)
            return
        }
        listener?.cancel()
        listener = nil
        listening = false
        problem = nil
        guard Prefs.defaults.bool(forKey: Key.enabled), let port = NWEndpoint.Port(rawValue: UInt16(Self.port)) else { return }
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            let listener: NWListener
            if Prefs.defaults.bool(forKey: Key.network) {
                listener = try NWListener(using: parameters, on: port)
            } else {
                parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port)
                listener = try NWListener(using: parameters)
            }
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self, self.listener === listener else { return }
                    switch state {
                    case .ready: self.listening = true
                    case .failed(let error):
                        self.listening = false
                        self.problem = Self.portProblem(error)
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { [queue] connection in
                connection.start(queue: queue)
                StatusHTTP.receive(connection, buffer: Data())
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            problem = Self.portProblem(error)
        }
    }

    /// Why the port couldn't be listened on, naming the program on it and a free port to use instead.
    private static func portProblem(_ error: Error) -> PortProblem {
        PortCheck.problem(port: port, error: error, what: "the status endpoint", network: Prefs.defaults.bool(forKey: Key.network),
                          avoiding: Set(ProxyStore.shared.routes.map(\.listenPort)))
    }

    /// Moves the endpoint to another port, such as the free one its problem offers. Other machines that watch this
    /// Mac need the new port added after its name (`name.local:7734`).
    func use(port: Int) {
        guard (1024...65535).contains(port) else { return }
        Prefs.defaults.set(port, forKey: Key.port)
        apply()
        AppStore.shared.notice = "The status endpoint moved to port \(String(port)). Machines that watch this Mac need it after its name, such as \(StatusReport.machineName).local:\(String(port))."
    }

    /// This Mac's figures now.
    static func report(history: Bool) -> StatusReport { StatusReport.current(history: history) }
    static var machineName: String { StatusReport.machineName }
}

/// Just enough HTTP for the local server: reads one request (with its body, up to 1 MB), answers, and closes.
enum StatusHTTP {
    static let bodyLimit = 1_048_576

    static func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, finished, error in
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                let lines = head.split(separator: "\r\n")
                var headers: [String: String] = [:]
                for line in lines.dropFirst() {
                    guard let colon = line.firstIndex(of: ":") else { continue }
                    headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                }
                headers[LocalRequest.peerHeader] = LocalRequest.peer(loopback: isLoopback(connection.endpoint), headers: headers)
                let length = Int(headers["content-length"] ?? "") ?? 0
                guard length <= bodyLimit else { return send(connection, .text("Too large.\n", code: 413)) }
                let body = buffer[end.upperBound...]
                if body.count >= length {
                    answer(connection, line: String(lines.first ?? ""), headers: headers, body: Data(body.prefix(length)))
                } else if error != nil || finished {
                    connection.cancel()
                } else {
                    receive(connection, buffer: buffer)
                }
            } else if error != nil || finished || buffer.count > 65_536 {
                connection.cancel()
            } else {
                receive(connection, buffer: buffer)
            }
        }
    }

    /// Whether the connection came from this Mac.
    static func isLoopback(_ endpoint: NWEndpoint) -> Bool {
        guard case let .hostPort(host, _) = endpoint else { return false }
        switch host {
        case .ipv4(let address): return address.isLoopback
        case .ipv6(let address): return address.isLoopback || address.asIPv4?.isLoopback == true
        case .name(let name, _): return name == "localhost"
        @unknown default: return false
        }
    }

    private static func answer(_ connection: NWConnection, line: String, headers: [String: String], body: Data) {
        let parts = line.split(separator: " ")
        guard parts.count >= 2 else { return send(connection, .text("Bad request\n", code: 400)) }
        let target = String(parts[1])
        let question = target.firstIndex(of: "?")
        let request = LocalRequest(method: String(parts[0]), path: question.map { String(target[..<$0]) } ?? target,
                                   query: question.map { String(target[target.index(after: $0)...]) } ?? "",
                                   headers: headers, body: body)
        Task { @MainActor in send(connection, StatusEndpoint.shared.respond(to: request)) }
    }

    private static func send(_ connection: NWConnection, _ response: LocalResponse) {
        var data = Data(response.head.utf8)
        data.append(response.body)
        connection.send(content: data, completion: .contentProcessed { _ in connection.cancel() })
    }
}
