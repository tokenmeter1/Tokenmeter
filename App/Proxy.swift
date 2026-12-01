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
    /// Whether the port is open on every network address (IPv4), so a Docker container, a VM or another machine
    /// on the local network can use the proxy too. Off, it answers this machine only (127.0.0.1).
    var network = false

    init(id: UUID = UUID(), listenPort: Int, host: String, port: Int, network: Bool = false) {
        self.id = id
        self.listenPort = listenPort
        self.host = host
        self.port = port
        self.network = network
    }

    /// Routes saved before `network` existed read as this-machine-only.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        listenPort = try values.decode(Int.self, forKey: .listenPort)
        host = try values.decode(String.self, forKey: .host)
        port = try values.decode(Int.self, forKey: .port)
        network = try values.decodeIfPresent(Bool.self, forKey: .network) ?? false
    }

    var target: String { "\(host):\(port)" }
    /// What a client on this machine uses as its base URL.
    var clientURL: String { "http://127.0.0.1:\(listenPort)/v1" }

    /// The base URLs a container, a VM or another machine can use when the proxy is open to the network: one per
    /// address of this machine (`AgentNetwork.addresses()`), empty when it isn't open.
    func networkURLs(_ addresses: [String]) -> [String] {
        guard network else { return [] }
        return addresses.map { "http://\($0.contains(":") && !$0.hasPrefix("[") ? "[\($0)]" : $0):\(listenPort)/v1" }
    }

    /// Whether a proxy open to the network takes a connection from `address`: this machine, the private ranges
    /// (home and office networks, Docker's and VMs' bridges), link-local, and the shared range Tailscale uses.
    /// Anyone else (a public address, when the machine has one) is turned away, since the proxy has no key of its own;
    /// this machine itself is always let in, whichever of its addresses it uses.
    static func letsIn(_ address: String) -> Bool { allowsPeer(address) || LocalHost.isThisMac(address) }

    static func allowsPeer(_ address: String) -> Bool {
        var text = address.lowercased()
        if text.hasPrefix("[") { text = String(text.dropFirst().prefix { $0 != "]" }) }
        if let percent = text.firstIndex(of: "%") { text = String(text[..<percent]) }
        if text.hasPrefix("::ffff:"), text.contains(".") { text = String(text.dropFirst(7)) }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
        if parts.count == 4 {
            switch (parts[0], parts[1]) {
            case (127, _), (10, _): return true
            case (172, 16...31), (192, 168), (169, 254): return true
            case (100, 64...127): return true
            default: return false
            }
        }
        guard text.contains(":") else { return false }
        // IPv6: loopback, unique local (fc00::/7) and link-local (fe80::/10).
        if text == "::1" { return true }
        let first = UInt16(text.split(separator: ":", omittingEmptySubsequences: false).first.map(String.init) ?? "", radix: 16) ?? 0
        return (first & 0xFE00) == 0xFC00 || (first & 0xFFC0) == 0xFE80
    }
}

/// Proxy mode: Tokenmeter listens on a port of this Mac and passes every request on to an inference server,
/// unchanged, streaming the answer back as it arrives. Standing in the middle, it sees what the servers' own
/// counters don't say: which app sent each request, how long the first token took, and (for servers with no
/// counters at all) how many tokens went by. Each finished request becomes a note in the `RequestLedger`.
///
/// Point a client at `http://127.0.0.1:<listen port>/v1` instead of the server's own address; a route open to the
/// network also answers on this machine's other addresses, for Docker containers and VMs. Nothing is stored of
/// the requests or answers themselves.
@MainActor
final class ProxyStore: ObservableObject {
    static let shared = ProxyStore()
    private static let key = "proxyRoutes"

    @Published private(set) var routes: [ProxyRoute] = []
    /// Why a route isn't listening, by route id, with a free port to move it to when its own is taken.
    @Published private(set) var problems: [UUID: PortProblem] = [:]
    /// Who each proxy passed requests on for in the last day, in this run of Tokenmeter: the Topology page's lines.
    @Published private(set) var sightings: [ProxySighting] = []
    /// The address each proxy's latest connection came from, and when, by listen port: Connect an Agent's
    /// "a request reached the model from the container".
    private(set) var peers: [Int: (address: String, time: Date)] = [:]
    /// Who called the proxies from another address than this machine's, in this run of Tokenmeter: what Insights'
    /// "isn't named" finding is made from.
    private(set) var callers: [ProxyCaller] = []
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
    func start() {
        for route in routes { listen(route) }
        // From this version the proxy's first token is the first piece with content, not the first byte: the
        // History graphs say so where the figures change.
        if !routes.isEmpty, !ServiceLink.isClient, !Prefs.defaults.bool(forKey: Self.firstContentKey) {
            Prefs.defaults.set(true, forKey: Self.firstContentKey)
            MarkerStore.shared.add("Engine Proxy first token now counts the first content, not the first byte", server: nil)
        }
    }
    private static let firstContentKey = "proxyFirstContentMarker"

    // MARK: Shown from the background service

    struct Mirror: Codable {
        struct Peer: Codable { var address: String; var time: Date }
        var routes: [ProxyRoute]
        var problems: [String: PortProblem]
        var sightings: [ProxySighting]
        var peers: [String: Peer]
    }

    func mirror(since: Double?) -> Mirror {
        Mirror(routes: routes, problems: Dictionary(uniqueKeysWithValues: problems.map { ($0.key.uuidString, $0.value) }),
               sightings: sightings,
               peers: Dictionary(uniqueKeysWithValues: peers.map { (String($0.key), Mirror.Peer(address: $0.value.address, time: $0.value.time)) }))
    }

    func adopt(_ mirror: Mirror) -> Double? {
        if routes != mirror.routes { routes = mirror.routes }
        let problems = Dictionary(uniqueKeysWithValues: mirror.problems.compactMap { key, value in UUID(uuidString: key).map { ($0, value) } })
        if self.problems != problems { self.problems = problems }
        if sightings != mirror.sightings { sightings = mirror.sightings }
        peers = Dictionary(uniqueKeysWithValues: mirror.peers.compactMap { key, value in Int(key).map { ($0, (value.address, value.time)) } })
        return nil
    }

    /// Adds a route from a listen port and a target "host:port". Returns what is wrong with them, or nil.
    func add(listenPort: Int, target: String, network: Bool = false) -> String? {
        if ServiceLink.isClient {
            return ServiceMirror.change("POST", "/proxies", json: ["listenPort": listenPort, "target": target, "network": network], refresh: ["proxies"])
        }
        guard (1024...65535).contains(listenPort) else { return "The port to listen on must be between 1024 and 65535." }
        guard !routes.contains(where: { $0.listenPort == listenPort }) else { return "Port \(listenPort) already has an Engine Proxy." }
        let target = target.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "http://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let colon = target.lastIndex(of: ":"), let port = Int(target[target.index(after: colon)...]), (1...65535).contains(port),
              !target[..<colon].isEmpty else { return "The server is written as host:port, such as 127.0.0.1:8080." }
        let host = String(target[..<colon])
        guard !(LocalHost.isThisMac(host) && port == listenPort) else { return "An Engine Proxy can't pass requests on to itself." }
        let route = ProxyRoute(listenPort: listenPort, host: host, port: port, network: network)
        routes.append(route)
        save()
        listen(route)
        return nil
    }

    /// Notes where a connection to a proxy came from.
    func heard(_ address: String, listenPort: Int) { peers[listenPort] = (address, Date()) }

    /// Notes a request a proxy passed on for another address than this machine's own.
    func called(from address: String, listenPort: Int, server: String, model: String, at: Date) {
        guard !LocalHost.isThisMac(UnnamedCallers.plain(address)) else { return }
        callers = UnnamedCallers.noted(callers, address: address, listenPort: listenPort, server: server, model: model, at: at)
    }

    /// The callers no agent's reporter names, as findings. Other machines that run Tokenmeter name their own agents.
    func unnamed(now: Date) -> [Insight] {
        let machines = Set(FleetStore.shared.peers.map { UnnamedCallers.plain(FleetStore.hostOnly($0.address)) })
        return UnnamedCallers.findings(callers: callers, agents: ElsewhereStore.shared.agents,
                                       known: { LocalHost.isThisMac($0) || machines.contains($0) }, now: now)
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
        if ServiceLink.isClient {
            ServiceMirror.change("DELETE", "/proxies?id=\(id.uuidString)", refresh: ["proxies"])
            return
        }
        stop(id)
        routes.removeAll { $0.id == id }
        save()
    }

    /// Opens a route's port to the network (every IPv4 address), or back to this machine only, and reopens it.
    func setNetwork(_ id: UUID, _ on: Bool) {
        if ServiceLink.isClient {
            ServiceMirror.change("POST", "/proxies/network", json: ["id": id.uuidString, "network": on], refresh: ["proxies"])
            return
        }
        guard let index = routes.firstIndex(where: { $0.id == id }), routes[index].network != on else { return }
        routes[index].network = on
        save()
        stop(id)
        listen(routes[index])
    }

    /// Moves a route to another listen port, such as the free one its problem offers. Returns what is wrong, or nil.
    func move(_ id: UUID, to listenPort: Int) -> String? {
        if ServiceLink.isClient {
            return ServiceMirror.change("POST", "/proxies/port", json: ["id": id.uuidString, "listenPort": listenPort], refresh: ["proxies"])
        }
        guard let index = routes.firstIndex(where: { $0.id == id }) else { return "That Engine Proxy is gone." }
        guard (1024...65535).contains(listenPort) else { return "The port to listen on must be between 1024 and 65535." }
        guard !routes.contains(where: { $0.listenPort == listenPort && $0.id != id }) else { return "Port \(String(listenPort)) already has an Engine Proxy." }
        stop(id)
        routes[index].listenPort = listenPort
        save()
        listen(routes[index])
        return nil
    }

    /// Notes why a route couldn't listen, naming the program on its port and a free one to use instead.
    private func failed(_ route: ProxyRoute, _ error: Error) {
        let others = Set(routes.map(\.listenPort))
        problems[route.id] = PortCheck.problem(port: route.listenPort, error: error, what: "the Engine Proxy", network: route.network, avoiding: others)
    }

    private func stop(_ id: UUID) {
        #if canImport(Network)
        listeners[id]?.cancel()
        #else
        listeners[id]?.stop()
        #endif
        listeners[id] = nil
        problems[id] = nil
    }

    private func save() {
        if let data = try? JSONEncoder().encode(routes) { Prefs.defaults.set(data, forKey: Self.key) }
        #if os(Linux) || os(Windows)
        Prefs.defaults.synchronize()
        #endif
    }

    #if canImport(Network)
    private func listen(_ route: ProxyRoute) {
        guard let port = NWEndpoint.Port(rawValue: UInt16(route.listenPort)) else { return }
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            // Open to the network, every IPv4 address (as on Linux); otherwise this Mac only.
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(route.network ? .any : .loopback), port: port)
            let listener = try NWListener(using: parameters)
            listener.stateUpdateHandler = { [weak self] state in
                guard case .failed(let error) = state else { return }
                Task { @MainActor in self?.failed(route, error) }
            }
            listener.newConnectionHandler = { [queue] connection in
                if route.network, !Self.allows(connection.endpoint) { return connection.cancel() }
                if let peer = Self.address(connection.endpoint) {
                    Task { @MainActor in ProxyStore.shared.heard(peer, listenPort: route.listenPort) }
                }
                connection.start(queue: queue)
                ProxyExchange(client: connection, route: route, peer: Self.address(connection.endpoint)).readRequest(Data())
            }
            listener.start(queue: queue)
            listeners[route.id] = listener
            problems[route.id] = nil
        } catch {
            failed(route, error)
        }
    }

    /// A connection's far end as an address, "172.17.0.2".
    nonisolated private static func address(_ endpoint: NWEndpoint) -> String? {
        guard case let .hostPort(host, _) = endpoint else { return nil }
        switch host {
        case .ipv4(let address): return "\(address)"
        case .ipv6(let address): return address.asIPv4.map { "\($0)" } ?? "\(address)"
        case .name(let name, _): return name
        @unknown default: return nil
        }
    }

    /// The same for the MCP Proxy's listeners.
    nonisolated static func lets(in endpoint: NWEndpoint) -> Bool { allows(endpoint) }

    /// Whether a connection's far end is one `ProxyRoute.allowsPeer` lets in.
    nonisolated private static func allows(_ endpoint: NWEndpoint) -> Bool {
        guard case let .hostPort(host, _) = endpoint else { return false }
        switch host {
        case .ipv4(let address): return ProxyRoute.letsIn("\(address)")
        case .ipv6(let address): return ProxyRoute.letsIn(address.asIPv4.map { "\($0)" } ?? "\(address)")
        case .name(let name, _): return name == "localhost"
        @unknown default: return false
        }
    }
    #else
    /// On Linux the port is a plain socket (`SocketListener`); the exchange is the same.
    private func listen(_ route: ProxyRoute) {
        let listener = SocketListener()
        do {
            try listener.start(port: route.listenPort, network: route.network) { connection in
                if route.network, !ProxyRoute.letsIn(connection.peer) { return connection.cancel() }
                let peer = connection.peer
                Task { @MainActor in ProxyStore.shared.heard(peer, listenPort: route.listenPort) }
                ProxyExchange(client: connection, route: route, peer: peer).readRequest(Data())
            }
            listeners[route.id] = listener
            problems[route.id] = nil
        } catch {
            failed(route, error)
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
    /// The address the client connected from (Engine Proxy only).
    private let peer: String?
    private let started = Date()
    private var firstByte: Date?
    private var sniffer = ProxySniffer()
    /// The answer's heartbeat (Engine Proxy only), touched on the session's queue alone.
    private lazy var beat = StreamBeatClock(started: started)
    private var streamedType = false
    /// Set from the client's side: it went away, and the longest it took to take our bytes. Under `lock`.
    private let lock = NSLock()
    private var clientGone = false
    private var sendLagMs = 0.0
    private var clientName = DayUsage.unidentified
    /// The fingerprint of the key the client sent, never the key itself.
    private var keyPrint: String?
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var headSent = false
    private var finished = false
    private var path = ""
    private var status = 0
    private var continued = false
    /// Set for an MCP Proxy's exchange: the route, what is read off it, and the session it belongs to.
    private let mcp: MCPRoute?
    private var tools = MCPSniffer()
    private var eventStream = false
    private var mcpSession = ""
    /// This request's number in the waterfall, while Watch live is on (`LiveTap`); touched on the session's queue.
    private var live: Int?

    init(client: any ProxyClient, route: ProxyRoute, peer: String? = nil) {
        self.client = client
        self.route = route
        self.peer = peer
        mcp = nil
    }

    /// An exchange of an MCP Proxy: the same passing on, with the tool calls read off it instead of the tokens.
    init(client: any ProxyClient, mcp route: MCPRoute) {
        self.client = client
        self.route = route.passing
        peer = nil
        mcp = route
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
                return fail(411, "Tokenmeter's Engine Proxy needs a Content-Length on the request.")
            }
            let length = Int(header("content-length") ?? "") ?? 0
            guard length <= Self.bodyLimit else { return fail(413, "The request is larger than Tokenmeter's Engine Proxy passes on.") }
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
        guard let url = URL(string: "\(mcp?.scheme ?? "http")://\(host):\(route.port)\(target)") else { return fail(400, "Bad request.") }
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
        keyPrint = SpendLedger.fingerprint(authorization: named["authorization"], apiKey: named["x-api-key"])
        if mcp != nil {
            mcpSession = named["mcp-session-id"] ?? ""
            if method == "POST" {
                tools.read(request: body)
                announce()
            }
        } else {
            sniffer.read(request: body)
            let generates = ["/chat/completions", "/completions", "/responses", "/messages", "/api/chat", "/api/generate"]
            let route = target.split(separator: "?").first.map(String.init) ?? target
            if generates.contains(where: { route.hasSuffix($0) }) {
                live = LiveTap.shared.begin(server: UsageStore.serverKey(host: self.route.host, port: self.route.port),
                                            model: sniffer.model, client: clientName, listenPort: self.route.listenPort, started: started)
                sniffer.tapping = live != nil
            }
        }

        let configuration = URLSessionConfiguration.ephemeral
        // A model can think for a long time before its first token, and write for longer.
        // An MCP server's stream to the client can stay quiet for as long as the session lasts.
        configuration.timeoutIntervalForRequest = mcp == nil ? 1800 : 86_400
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
            if ended || failed { goneAndCancel() } else { watchClient() }
        }
    }

    /// The client went away or stopped taking bytes: the request to the server ends too.
    private func goneAndCancel() {
        lock.lock(); clientGone = true; lock.unlock()
        task?.cancel()
    }

    /// Sends a piece of the answer on, timing how long the client takes it.
    private func sendTimed(_ data: Data) {
        let handed = Date()
        client.send(data, last: false) { [self] failed in
            if failed { return goneAndCancel() }
            let lag = Date().timeIntervalSince(handed) * 1000
            lock.lock(); sendLagMs = max(sendLagMs, lag); lock.unlock()
        }
    }

    // MARK: The answer

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let response = response as? HTTPURLResponse else { return completionHandler(.cancel) }
        status = response.statusCode
        if mcp == nil {
            beat.headers(at: Date())
            if let live { LiveTap.shared.head(live, at: Date()) }
            let type = (response.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            streamedType = type.contains("text/event-stream") || type.contains("ndjson")
        }
        if mcp != nil {
            eventStream = (response.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased().contains("text/event-stream")
            if mcpSession.isEmpty { mcpSession = response.value(forHTTPHeaderField: "Mcp-Session-Id") ?? "" }
        }
        var head = "HTTP/1.1 \(response.statusCode) \(HTTPURLResponse.localizedString(forStatusCode: response.statusCode).capitalized)\r\n"
        for (name, value) in response.allHeaderFields {
            guard let name = name as? String, let value = value as? String else { continue }
            // URLSession has already undone any compression, and the answer goes on in chunks of its own.
            if Self.hopHeaders.contains(name.lowercased()) || name.lowercased() == "content-encoding" { continue }
            head += "\(name): \(value)\r\n"
        }
        head += "Transfer-Encoding: chunked\r\nConnection: close\r\n\r\n"
        headSent = true
        client.send(Data(head.utf8), last: false) { [self] failed in if failed { goneAndCancel() } }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !data.isEmpty else { return }
        let now = Date()
        if firstByte == nil { firstByte = now }
        if mcp != nil {
            tools.read(response: data, eventStream: eventStream)
            // A stream can carry many answers before it ends: each call is handed on as it finishes.
            if eventStream { passOn() }
        } else {
            let before = (sniffer.thinkingPieces, sniffer.answerPieces, sniffer.toolPieces)
            sniffer.read(response: data)
            beat.content(at: now, thinking: sniffer.thinkingPieces - before.0, answer: sniffer.answerPieces - before.1,
                         tool: sniffer.toolPieces - before.2)
            if let live { LiveTap.shared.pieces(live, sniffer.takeTapped(), at: now) }
        }
        var chunk = Data("\(String(data.count, radix: 16))\r\n".utf8)
        chunk.append(data)
        chunk.append(Data("\r\n".utf8))
        sendTimed(chunk)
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
        if mcp != nil {
            tools.endResponse()
            tools.finish()
            return passOn(ended: true)
        }
        let before = (sniffer.thinkingPieces, sniffer.answerPieces, sniffer.toolPieces)
        sniffer.finish()
        beat.content(at: Date(), thinking: sniffer.thinkingPieces - before.0, answer: sniffer.answerPieces - before.1,
                     tool: sniffer.toolPieces - before.2)
        if let live { LiveTap.shared.pieces(live, sniffer.takeTapped(), at: Date()) }
        note(error: error)
    }

    /// How the request ended, from what the client, the connection and the stream said.
    static func ending(clientGone: Bool, error: Error?, status: Int, streamError: String?, finished: Bool, streamed: Bool) -> String {
        if clientGone { return "cancelled" }
        if let error = error as? URLError {
            switch error.code {
            case .cancelled: return "cancelled"
            case .timedOut: return "timeout"
            default: return "error"
            }
        }
        if error != nil || status != 200 || streamError != nil { return "error" }
        return streamed && !finished ? "cut" : "done"
    }

    /// Tells the MCP Proxy the calls just asked, so they show as running before they end.
    private func announce() {
        guard let mcp else { return }
        let asked = tools.takeAsked()
        guard !asked.isEmpty else { return }
        let named = tools.client, session = mcpSession, fallback = clientName == DayUsage.unidentified ? "" : clientName
        Task { @MainActor in MCPProxyStore.shared.asked(asked, route: mcp.id, client: named, session: session, fallback: fallback) }
    }

    /// Hands the MCP Proxy the calls that finished, and with the exchange's end the client's name from a handshake.
    private func passOn(ended: Bool = false) {
        guard let mcp else { return }
        let calls = tools.take()
        guard ended || !calls.isEmpty else { return }
        let named = tools.client, session = mcpSession, fallback = clientName == DayUsage.unidentified ? "" : clientName
        Task { @MainActor in MCPProxyStore.shared.passed(calls, route: mcp.id, client: named, session: session, fallback: fallback) }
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
    /// A request that was cancelled or failed is noted too, with no tokens if none came: a reply given up on
    /// after a freeze is part of where an agent's time went.
    private func note(error: Error?) {
        let generates = ["/chat/completions", "/completions", "/responses", "/messages", "/api/chat", "/api/generate"]
        let route = path.split(separator: "?").first.map(String.init) ?? path
        guard generates.contains(where: { route.hasSuffix($0) }) else { return }
        lock.lock(); let gone = clientGone; let lag = sendLagMs; lock.unlock()
        let streamed = streamedType || sniffer.pieces > 1
        let end = Self.ending(clientGone: gone, error: error, status: status, streamError: sniffer.streamError,
                              finished: sniffer.finished, streamed: streamed)
        let now = Date()
        let output = sniffer.outputTokens
        if let live {
            LiveTap.shared.end(live, end: end, model: sniffer.model, prompt: sniffer.prompt, cached: min(sniffer.cached, sniffer.prompt), output: sniffer.output, at: now)
        }
        guard sniffer.prompt + output > 0 || end != "done" else { return }
        beat.sent(lagMs: lag)
        let stream = beat.beat(end: end, finish: sniffer.finishReason, streamed: streamed)
        let note = RequestNote(server: UsageStore.serverKey(host: self.route.host, port: self.route.port), model: sniffer.model,
                               client: clientName, prompt: sniffer.prompt, cached: min(sniffer.cached, sniffer.prompt), output: output,
                               ttftMs: Self.firstToken(stream, firstByteMs: firstByte.map { $0.timeIntervalSince(started) * 1000 },
                                                       pieces: sniffer.pieces),
                               durationMs: now.timeIntervalSince(started) * 1000, at: now)
        var timing = OutsideTiming(server: note.server, model: note.model, by: "proxy", session: nil, at: now,
                                   prompt: note.prompt, cached: note.cached, output: sniffer.output, firstTokenMs: note.ttftMs,
                                   totalMs: note.durationMs, prefillMs: sniffer.prefillMs, decodeMs: sniffer.decodeMs,
                                   loadMs: sniffer.loadMs)
        timing.stream = stream
        timing.reasoning = sniffer.reasoning
        timing.cacheWritten = sniffer.cacheWritten
        timing.key = keyPrint
        let port = self.route.listenPort
        let peer = self.peer
        Task { @MainActor in
            if let peer { ProxyStore.shared.called(from: peer, listenPort: port, server: note.server, model: note.model, at: now) }
            if note.tokens > 0 { RequestLedger.shared.note(note) }
            RequestLogStore.shared.addOutside(timing)
            ProxyStore.shared.saw(note.client, listenPort: port, server: note.server, at: now)
        }
    }

    /// The wait for the first token: the first piece with content in a stream (a role or keep-alive piece is not
    /// one). The first byte only for an answer in one piece, or a finished stream nothing in could be read.
    static func firstToken(_ stream: StreamBeat, firstByteMs: Double?, pieces: Int) -> Double? {
        guard stream.streamed else { return stream.completed ? firstByteMs : nil }
        if let first = stream.firstContentMs { return first }
        return stream.completed && pieces == 0 ? firstByteMs : nil
    }
}

extension ProxyStore: MirroredStore {}
