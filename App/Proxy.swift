import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Network)
import Network
#endif

/// One proxy: requests sent to `listenPort` on this Mac are passed on to the server at `host:port`.
struct ProxyRoute: Codable, Identifiable, Equatable {
    var id = UUID()
    var listenPort: Int
    var host: String
    var port: Int

    var target: String { "\(host):\(port)" }
    /// What a client uses as its base URL.
    var clientURL: String { "http://127.0.0.1:\(listenPort)/v1" }
}

/// Proxy mode: Tokenmeter listens on a port of this Mac and passes every request on to an inference server,
/// unchanged, streaming the answer back as it arrives. Standing in the middle, it sees what the servers' own
/// counters don't say: which app sent each request, how long the first token took, and (for servers with no
/// counters at all) how many tokens went by. Each finished request becomes a note in the `RequestLedger`.
///
/// Point a client at `http://127.0.0.1:<listen port>/v1` instead of the server's own address. Nothing is stored
/// of the requests or answers themselves.
@MainActor
final class ProxyStore: ObservableObject {
    static let shared = ProxyStore()
    private static let key = "proxyRoutes"

    @Published private(set) var routes: [ProxyRoute] = []
    /// Why a route isn't listening, by route id.
    @Published private(set) var problems: [UUID: String] = [:]
    /// Who each proxy passed requests on for in the last day, in this run of Tokenmeter: the Topology page's lines.
    @Published private(set) var sightings: [ProxySighting] = []
    #if canImport(Network)
    private var listeners: [UUID: NWListener] = [:]
    private let queue = DispatchQueue(label: "tokenmeter.proxy")
    #else
    private var listeners: [UUID: SocketListener] = [:]
    #endif

    private init() {
        if let data = Prefs.defaults.data(forKey: Self.key), let saved = try? JSONDecoder().decode([ProxyRoute].self, from: data) {
            routes = saved
        }
    }

    /// Opens every saved route's port.
    func start() { for route in routes { listen(route) } }

    /// Adds a route from a listen port and a target "host:port". Returns what is wrong with them, or nil.
    func add(listenPort: Int, target: String) -> String? {
        guard (1024...65535).contains(listenPort) else { return "The port to listen on must be between 1024 and 65535." }
        guard !routes.contains(where: { $0.listenPort == listenPort }) else { return "Port \(listenPort) already has a proxy." }
        let target = target.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "http://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let colon = target.lastIndex(of: ":"), let port = Int(target[target.index(after: colon)...]), (1...65535).contains(port),
              !target[..<colon].isEmpty else { return "The server is written as host:port, such as 127.0.0.1:8080." }
        let host = String(target[..<colon])
        guard !(LocalHost.isThisMac(host) && port == listenPort) else { return "A proxy can't pass requests on to itself." }
        let route = ProxyRoute(listenPort: listenPort, host: host, port: port)
        routes.append(route)
        save()
        listen(route)
        return nil
    }

    /// Notes that a proxy passed on a request from `client`.
    func saw(_ client: String, listenPort: Int, server: String, at: Date) {
        sightings.removeAll { at.timeIntervalSince($0.last) > Topology.span }
        if let index = sightings.firstIndex(where: { $0.listenPort == listenPort && $0.client == client && $0.server == server }) {
            sightings[index].requests += 1
            sightings[index].last = at
        } else {
            sightings.append(ProxySighting(listenPort: listenPort, client: client, server: server, requests: 1, last: at))
        }
    }

    func remove(_ id: UUID) {
        #if canImport(Network)
        listeners[id]?.cancel()
        #else
        listeners[id]?.stop()
        #endif
        listeners[id] = nil
        problems[id] = nil
        routes.removeAll { $0.id == id }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(routes) { Prefs.defaults.set(data, forKey: Self.key) }
        #if os(Linux)
        Prefs.defaults.synchronize()
        #endif
    }

    #if canImport(Network)
    private func listen(_ route: ProxyRoute) {
        guard let port = NWEndpoint.Port(rawValue: UInt16(route.listenPort)) else { return }
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port)
            let listener = try NWListener(using: parameters)
            listener.stateUpdateHandler = { [weak self] state in
                guard case .failed(let error) = state else { return }
                Task { @MainActor in self?.problems[route.id] = "Port \(route.listenPort) can't be opened: \(error.localizedDescription)" }
            }
            listener.newConnectionHandler = { [queue] connection in
                connection.start(queue: queue)
                ProxyExchange(client: connection, route: route).readRequest(Data())
            }
            listener.start(queue: queue)
            listeners[route.id] = listener
            problems[route.id] = nil
        } catch {
            problems[route.id] = "Port \(route.listenPort) can't be opened: \(error.localizedDescription)"
        }
    }
    #else
    /// On Linux the port is a plain socket (`SocketListener`); the exchange is the same.
    private func listen(_ route: ProxyRoute) {
        let listener = SocketListener()
        do {
            try listener.start(port: route.listenPort, network: false) { connection in
                ProxyExchange(client: connection, route: route).readRequest(Data())
            }
            listeners[route.id] = listener
            problems[route.id] = nil
        } catch {
            problems[route.id] = "Port \(route.listenPort) can't be opened: \(error.localizedDescription)"
        }
    }
    #endif
}

/// The client's side of a proxied request: the Mac's Network.framework connection, or a socket on Linux.
/// Sends go out in the order they are made.
protocol ProxyClient: AnyObject {
    /// The next bytes from the client, whether it has finished sending, and whether the connection failed.
    func receive(maximumLength: Int, _ handler: @escaping @Sendable (_ data: Data?, _ ended: Bool, _ failed: Bool) -> Void)
    /// Sends bytes; `last` closes the sending side after them. The handler hears whether it failed.
    func send(_ data: Data, last: Bool, _ handler: @escaping @Sendable (_ failed: Bool) -> Void)
    func cancel()
}

#if canImport(Network)
extension NWConnection: ProxyClient {
    func receive(maximumLength: Int, _ handler: @escaping @Sendable (Data?, Bool, Bool) -> Void) {
        receive(minimumIncompleteLength: 1, maximumLength: maximumLength) { data, _, ended, error in handler(data, ended, error != nil) }
    }

    func send(_ data: Data, last: Bool, _ handler: @escaping @Sendable (Bool) -> Void) {
        send(content: data, isComplete: last, completion: .contentProcessed { handler($0 != nil) })
    }
}
#endif

/// One request through the proxy: read it from the client, send it to the server, stream the answer back, and
/// note what it said about itself. It keeps itself alive through its callbacks until the answer is over.
final class ProxyExchange: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    /// The largest request passed on, in bytes (prompts with images can be large).
    static let bodyLimit = 256 * 1_048_576
    /// Headers that belong to one hop, which each side sets for itself.
    private static let hopHeaders: Set<String> = ["host", "connection", "content-length", "transfer-encoding", "keep-alive",
                                                  "proxy-connection", "proxy-authorization", "upgrade", "te", "trailer",
                                                  "accept-encoding", "expect"]

    private let client: any ProxyClient
    private let route: ProxyRoute
    private let started = Date()
    private var firstByte: Date?
    private var sniffer = ProxySniffer()
    private var clientName = DayUsage.unidentified
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var headSent = false
    private var finished = false
    private var path = ""
    private var status = 0
    private var continued = false

    init(client: any ProxyClient, route: ProxyRoute) {
        self.client = client
        self.route = route
    }

    // MARK: The request

    func readRequest(_ buffer: Data) {
        client.receive(maximumLength: 262_144) { [self] data, ended, failed in
            var buffer = buffer
            if let data { buffer.append(data) }
            guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                if failed || ended || buffer.count > 262_144 { client.cancel() } else { readRequest(buffer) }
                return
            }
            let lines = String(decoding: buffer[..<end.lowerBound], as: UTF8.self).split(separator: "\r\n")
            var headers: [(name: String, value: String)] = []
            for line in lines.dropFirst() {
                guard let colon = line.firstIndex(of: ":") else { continue }
                headers.append((String(line[..<colon]), line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)))
            }
            func header(_ name: String) -> String? { headers.first { $0.name.lowercased() == name }?.value }
            if header("transfer-encoding")?.lowercased().contains("chunked") == true {
                return fail(411, "Tokenmeter's proxy needs a Content-Length on the request.")
            }
            let length = Int(header("content-length") ?? "") ?? 0
            guard length <= Self.bodyLimit else { return fail(413, "The request is larger than Tokenmeter's proxy passes on.") }
            let body = buffer[end.upperBound...]
            if body.count < length {
                if failed || ended { return client.cancel() }
                // A client that waits for the go-ahead before sending its body gets it once.
                if !continued, header("expect")?.lowercased() == "100-continue" {
                    continued = true
                    client.send(Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), last: false) { _ in }
                }
                return readRequest(buffer)
            }
            let parts = (lines.first ?? "").split(separator: " ")
            guard parts.count >= 2 else { return fail(400, "Bad request.") }
            forward(method: String(parts[0]), target: String(parts[1]), headers: headers, body: Data(body.prefix(length)))
        }
    }

    private func forward(method: String, target: String, headers: [(name: String, value: String)], body: Data) {
        let host = route.host.contains(":") && !route.host.hasPrefix("[") ? "[\(route.host)]" : route.host
        guard let url = URL(string: "http://\(host):\(route.port)\(target)") else { return fail(400, "Bad request.") }
        path = target
        var request = URLRequest(url: url)
        request.httpMethod = method
        var named: [String: String] = [:]
        for header in headers {
            named[header.name.lowercased()] = header.value
            if !Self.hopHeaders.contains(header.name.lowercased()) { request.addValue(header.value, forHTTPHeaderField: header.name) }
        }
        if !body.isEmpty { request.httpBody = body }
        clientName = ProxySniffer.client(headers: named)
        sniffer.read(request: body)

        let configuration = URLSessionConfiguration.ephemeral
        // A model can think for a long time before its first token, and write for longer.
        configuration.timeoutIntervalForRequest = 1800
        configuration.timeoutIntervalForResource = 86_400
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        self.session = session
        let task = session.dataTask(with: request)
        self.task = task
        task.resume()
        watchClient()
    }

    /// A client that goes away (the user pressed stop) ends the request to the server too, so it stops writing.
    private func watchClient() {
        client.receive(maximumLength: 4096) { [self] _, ended, failed in
            if ended || failed { task?.cancel() } else { watchClient() }
        }
    }

    // MARK: The answer

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let response = response as? HTTPURLResponse else { return completionHandler(.cancel) }
        status = response.statusCode
        var head = "HTTP/1.1 \(response.statusCode) \(HTTPURLResponse.localizedString(forStatusCode: response.statusCode).capitalized)\r\n"
        for (name, value) in response.allHeaderFields {
            guard let name = name as? String, let value = value as? String else { continue }
            // URLSession has already undone any compression, and the answer goes on in chunks of its own.
            if Self.hopHeaders.contains(name.lowercased()) || name.lowercased() == "content-encoding" { continue }
            head += "\(name): \(value)\r\n"
        }
        head += "Transfer-Encoding: chunked\r\nConnection: close\r\n\r\n"
        headSent = true
        client.send(Data(head.utf8), last: false) { [self] failed in if failed { task?.cancel() } }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !data.isEmpty else { return }
        if firstByte == nil { firstByte = Date() }
        sniffer.read(response: data)
        var chunk = Data("\(String(data.count, radix: 16))\r\n".utf8)
        chunk.append(data)
        chunk.append(Data("\r\n".utf8))
        client.send(chunk, last: false) { [self] failed in if failed { task?.cancel() } }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard !finished else { return }
        finished = true
        session.finishTasksAndInvalidate()
        if headSent {
            client.send(Data("0\r\n\r\n".utf8), last: true) { [client] _ in client.cancel() }
        } else {
            let cancelled = (error as? URLError)?.code == .cancelled
            if cancelled { client.cancel() } else { fail(502, "No answer from \(route.target): \(error?.localizedDescription ?? "the connection closed").") }
        }
        sniffer.finish()
        note()
    }

    /// Answers the client with an error of the proxy's own, in the shape OpenAI clients expect.
    private func fail(_ code: Int, _ message: String) {
        let body = (try? JSONSerialization.data(withJSONObject: ["error": ["message": message, "type": "tokenmeter_proxy_error", "code": code]])) ?? Data()
        let reason = [400: "Bad Request", 411: "Length Required", 413: "Payload Too Large", 502: "Bad Gateway"][code] ?? "Error"
        var data = Data("HTTP/1.1 \(code) \(reason)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
        data.append(body)
        client.send(data, last: true) { [client] _ in client.cancel() }
    }

    /// Tells the ledger about a request that generated something. Listing models and the like isn't noted.
    private func note() {
        let generates = ["/chat/completions", "/completions", "/responses", "/messages", "/api/chat", "/api/generate"]
        let route = path.split(separator: "?").first.map(String.init) ?? path
        guard status == 200, generates.contains(where: { route.hasSuffix($0) }) else { return }
        let now = Date()
        let output = sniffer.outputTokens
        guard sniffer.prompt + output > 0 else { return }
        let note = RequestNote(server: UsageStore.serverKey(host: self.route.host, port: self.route.port), model: sniffer.model,
                               client: clientName, prompt: sniffer.prompt, cached: min(sniffer.cached, sniffer.prompt), output: output,
                               ttftMs: firstByte.map { $0.timeIntervalSince(started) * 1000 },
                               durationMs: now.timeIntervalSince(started) * 1000, at: now)
        let timing = OutsideTiming(server: note.server, model: note.model, by: "proxy", session: nil, at: now,
                                   prompt: note.prompt, cached: note.cached, output: sniffer.output, firstTokenMs: note.ttftMs,
                                   totalMs: note.durationMs, prefillMs: sniffer.prefillMs, decodeMs: sniffer.decodeMs,
                                   loadMs: sniffer.loadMs)
        let port = self.route.listenPort
        Task { @MainActor in
            RequestLedger.shared.note(note)
            RequestLogStore.shared.addOutside(timing)
            ProxyStore.shared.saw(note.client, listenPort: port, server: note.server, at: now)
        }
    }
}
