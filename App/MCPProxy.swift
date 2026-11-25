import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Network)
import Network
#endif

/// One MCP Proxy: an agent that reaches its MCP server at `http://127.0.0.1:<listenPort><path>` has every request
/// passed on, unchanged, to the same path on the server at `scheme://host:port`.
struct MCPRoute: Codable, Identifiable, Equatable {
    var id = UUID()
    /// The server's name, as the agents' settings call it: tool calls are reported as `mcp__<name>__<tool>`.
    var name: String
    var listenPort: Int
    /// "http" or "https", and the server's own address.
    var scheme: String
    var host: String
    var port: Int
    /// The path of the server's MCP endpoint ("/mcp"), without any query, kept only to show the agent's new address.
    var path: String
    /// Whether the port is open to Docker, VMs and the local network, as for an Engine Proxy.
    var network = false

    /// The server's address as it was given.
    var target: String {
        let usual = scheme == "https" ? 443 : 80
        let shown = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        return "\(scheme)://\(shown)\(port == usual ? "" : ":\(port)")\(path)"
    }
    /// What an agent on this machine uses instead.
    var clientURL: String { "http://127.0.0.1:\(listenPort)\(path)" }
    func networkURLs(_ addresses: [String]) -> [String] {
        guard network else { return [] }
        return addresses.map { "http://\($0.contains(":") && !$0.hasPrefix("[") ? "[\($0)]" : $0):\(listenPort)\(path)" }
    }
    /// The same place as an Engine Proxy's route, for the exchange that passes requests on.
    var passing: ProxyRoute { ProxyRoute(id: id, listenPort: listenPort, host: host, port: port, network: network) }

    /// A route from what a person typed: a name, a port and the server's URL. Returns what is wrong instead.
    static func parse(name: String, listenPort: Int, url text: String, network: Bool = false) -> (route: MCPRoute?, problem: String?) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 80, !name.contains("__"), name.allSatisfy({ $0.isLetter || $0.isNumber || "-_. ".contains($0) }) else {
            return (nil, "Give the server the name your agent's settings use for it (letters, digits, dashes).")
        }
        guard (1024...65535).contains(listenPort) else { return (nil, "The port to listen on must be between 1024 and 65535.") }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: text.contains("://") ? text : "http://" + text),
              let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = parts.host?.lowercased(), !host.isEmpty, parts.user == nil, parts.password == nil else {
            return (nil, "The server is written as its URL, such as http://127.0.0.1:8931/mcp or https://mcp.example.com/mcp.")
        }
        let port = parts.port ?? (scheme == "https" ? 443 : 80)
        // The query stays in the agent's own settings: it can hold a key, and the proxy passes it on unseen.
        let path = parts.percentEncodedPath
        return (MCPRoute(name: name, listenPort: listenPort, scheme: scheme, host: host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")),
                         port: port, path: path, network: network), nil)
    }
}

/// The MCP Proxy: what the Engine Proxy does for model requests, for an agent's tool calls. Tokenmeter listens on a
/// port of this machine and passes everything on to an MCP server unchanged, streams included, noting of each
/// `tools/call` the tool, how long it took, how many bytes went each way and whether it failed, and of the
/// handshake the client's name. Arguments and results are not kept. The calls become ordinary tool reports, so
/// an agent with no reporter still has its tool time on the Agents page and in the Machine Room.
@MainActor
final class MCPProxyStore: ObservableObject {
    static let shared = MCPProxyStore()
    private static let key = "mcpProxyRoutes"

    @Published private(set) var routes: [MCPRoute] = []
    @Published private(set) var problems: [UUID: PortProblem] = [:]
    /// Each route's calls since Tokenmeter started, and its latest client.
    @Published private(set) var seen: [UUID: Seen] = [:]
    /// The client's name by MCP session, from the handshake that opened it.
    private var clients: [String: String] = [:]
    #if canImport(Network)
    private var listeners: [UUID: NWListener] = [:]
    private let queue = DispatchQueue(label: "tokenmeter.mcp-proxy")
    #else
    private var listeners: [UUID: SocketListener] = [:]
    #endif

    struct Seen: Codable, Equatable {
        var calls = 0
        var failed = 0
        var seconds = 0.0
        var client = ""
        var last: Date?
    }

    private init() {
        if let data = Prefs.defaults.data(forKey: Self.key), let saved = try? JSONDecoder().decode([MCPRoute].self, from: data) {
            routes = saved
        }
    }

    func start() { for route in routes { listen(route) } }

    // MARK: Shown from the background service

    struct Mirror: Codable {
        var routes: [MCPRoute]
        var problems: [String: PortProblem]
        var seen: [String: Seen]
    }

    func mirror(since: Double?) -> Mirror {
        Mirror(routes: routes, problems: Dictionary(uniqueKeysWithValues: problems.map { ($0.key.uuidString, $0.value) }),
               seen: Dictionary(uniqueKeysWithValues: seen.map { ($0.key.uuidString, $0.value) }))
    }

    func adopt(_ mirror: Mirror) -> Double? {
        if routes != mirror.routes { routes = mirror.routes }
        let problems = Dictionary(uniqueKeysWithValues: mirror.problems.compactMap { key, value in UUID(uuidString: key).map { ($0, value) } })
        if self.problems != problems { self.problems = problems }
        let seen = Dictionary(uniqueKeysWithValues: mirror.seen.compactMap { key, value in UUID(uuidString: key).map { ($0, value) } })
        if self.seen != seen { self.seen = seen }
        return nil
    }

    // MARK: Routes

    /// Adds an MCP Proxy in front of the server at `url`. Returns what is wrong, or nil.
    func add(name: String, listenPort: Int, url: String, network: Bool = false) -> String? {
        if ServiceLink.isClient {
            return ServiceMirror.change("POST", "/mcp-proxies", json: ["name": name, "listenPort": listenPort, "url": url, "network": network], refresh: ["mcp-proxies"])
        }
        let parsed = MCPRoute.parse(name: name, listenPort: listenPort, url: url, network: network)
        guard let route = parsed.route else { return parsed.problem }
        guard !routes.contains(where: { $0.listenPort == listenPort }), !ProxyStore.shared.routes.contains(where: { $0.listenPort == listenPort }) else {
            return "Port \(listenPort) already has a proxy."
        }
        guard !routes.contains(where: { $0.name.lowercased() == route.name.lowercased() }) else { return "\(route.name) already has an MCP Proxy." }
        guard !(LocalHost.isThisMac(route.host) && route.port == listenPort) else { return "An MCP Proxy can't pass requests on to itself." }
        routes.append(route)
        save()
        listen(route)
        return nil
    }

    func remove(_ id: UUID) {
        if ServiceLink.isClient {
            ServiceMirror.change("DELETE", "/mcp-proxies?id=\(id.uuidString)", refresh: ["mcp-proxies"])
            return
        }
        stop(id)
        routes.removeAll { $0.id == id }
        seen[id] = nil
        save()
    }

    func setNetwork(_ id: UUID, _ on: Bool) {
        if ServiceLink.isClient {
            ServiceMirror.change("POST", "/mcp-proxies/network", json: ["id": id.uuidString, "network": on], refresh: ["mcp-proxies"])
            return
        }
        guard let index = routes.firstIndex(where: { $0.id == id }), routes[index].network != on else { return }
        routes[index].network = on
        save()
        stop(id)
        listen(routes[index])
    }

    func move(_ id: UUID, to listenPort: Int) -> String? {
        if ServiceLink.isClient {
            return ServiceMirror.change("POST", "/mcp-proxies/port", json: ["id": id.uuidString, "listenPort": listenPort], refresh: ["mcp-proxies"])
        }
        guard let index = routes.firstIndex(where: { $0.id == id }) else { return "That MCP Proxy is gone." }
        guard (1024...65535).contains(listenPort) else { return "The port to listen on must be between 1024 and 65535." }
        guard !routes.contains(where: { $0.listenPort == listenPort && $0.id != id }),
              !ProxyStore.shared.routes.contains(where: { $0.listenPort == listenPort }) else { return "Port \(String(listenPort)) already has a proxy." }
        stop(id)
        routes[index].listenPort = listenPort
        save()
        listen(routes[index])
        return nil
    }

    /// A free port for a new MCP Proxy, from 9100 up.
    func freePort() -> Int? {
        let taken = Set(routes.map(\.listenPort) + ProxyStore.shared.routes.map(\.listenPort))
        return (9100...9199).first { !taken.contains($0) && PortCheck.isFree($0, network: false) }
    }

    /// The server an agent's settings mean when they name this machine and an MCP Proxy's port: the server the
    /// proxy passes on to. nil for any other address.
    func upstream(host: String, port: Int) -> (host: String, port: Int)? {
        guard MCPTools.loopback(host) || LocalHost.isThisMac(host) else { return nil }
        return routes.first { $0.listenPort == port }.map { ($0.host, $0.port) }
    }

    // MARK: What went by

    /// The client's name for an exchange: from its own handshake, else the session's, else the route's latest,
    /// else what its headers say.
    private func client(_ named: String, session: String, route: UUID, fallback: String) -> String {
        if !named.isEmpty {
            if !session.isEmpty {
                clients[session] = named
                if clients.count > 400, let first = clients.keys.first { clients[first] = nil }
            }
            return named
        }
        if let known = clients[session], !session.isEmpty { return known }
        if let last = seen[route]?.client, !last.isEmpty { return last }
        return fallback
    }

    /// Calls just asked through a route: running on the Agents Live card until they end.
    func asked(_ calls: [MCPSniffer.Asked], route id: UUID, client named: String, session: String, fallback: String) {
        guard let route = routes.first(where: { $0.id == id }) else { return }
        let agent = MCPReports.agent(client(named, session: session, route: id, fallback: fallback))
        for call in calls {
            AgentLiveStore.shared.started(AgentLive.Item(kind: "tool", agent: agent.isEmpty ? "unknown" : agent, session: MCPReports.sessionKey(session),
                                                          name: call.tool, server: route.name, start: call.start, via: "mcp-proxy",
                                                          key: "proxy|\(route.name)|\(call.rpc)"))
        }
    }

    /// Notes the client of a handshake, and the calls an exchange saw finish.
    func passed(_ calls: [MCPSniffer.Call], route id: UUID, client named: String, session: String, fallback: String) {
        guard let route = routes.first(where: { $0.id == id }) else { return }
        let name = client(named, session: session, route: id, fallback: fallback)
        var entry = seen[id] ?? Seen()
        if !name.isEmpty { entry.client = name }
        guard !calls.isEmpty else {
            if seen[id] != entry { seen[id] = entry }
            return
        }
        var lines = Data()
        // The round trip to the server's machine, from calls Tokenmeter already made there (0 on this machine).
        let trip = MCPTools.loopback(route.host) || LocalHost.isThisMac(route.host) ? 0 : NetworkTimings.shared.roundTripMs(to: route.host)
        for call in calls {
            entry.calls += 1
            if !call.ok { entry.failed += 1 }
            entry.seconds += call.end.timeIntervalSince(call.start)
            entry.last = call.end
            lines.append(MCPReports.lines(call, server: route.name, client: name, session: session, via: "mcp-proxy", roundTripMs: trip))
        }
        seen[id] = entry
        // The server's place is known from the route, whether or not the agent sent its list.
        ToolServerStore.shared.noteSeen(agent: MCPReports.agent(name), machine: "",
                                        server: MCPTools.Server(name: route.name, host: route.host, port: route.port))
        AgentReportStore.shared.ingest(lines)
    }

    // MARK: Listening

    private func failed(_ route: MCPRoute, _ error: Error) {
        let others = Set(routes.map(\.listenPort) + ProxyStore.shared.routes.map(\.listenPort))
        problems[route.id] = PortCheck.problem(port: route.listenPort, error: error, what: "the MCP Proxy", network: route.network, avoiding: others)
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
    private func listen(_ route: MCPRoute) {
        guard let port = NWEndpoint.Port(rawValue: UInt16(route.listenPort)) else { return }
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(route.network ? .any : .loopback), port: port)
            let listener = try NWListener(using: parameters)
            listener.stateUpdateHandler = { [weak self] state in
                guard case .failed(let error) = state else { return }
                Task { @MainActor in self?.failed(route, error) }
            }
            listener.newConnectionHandler = { [queue] connection in
                if route.network, !ProxyStore.lets(in: connection.endpoint) { return connection.cancel() }
                connection.start(queue: queue)
                ProxyExchange(client: connection, mcp: route).readRequest(Data())
            }
            listener.start(queue: queue)
            listeners[route.id] = listener
            problems[route.id] = nil
        } catch {
            failed(route, error)
        }
    }
    #else
    private func listen(_ route: MCPRoute) {
        let listener = SocketListener()
        do {
            try listener.start(port: route.listenPort, network: route.network) { connection in
                if route.network, !ProxyRoute.letsIn(connection.peer) { return connection.cancel() }
                ProxyExchange(client: connection, mcp: route).readRequest(Data())
            }
            listeners[route.id] = listener
            problems[route.id] = nil
        } catch {
            failed(route, error)
        }
    }
    #endif
}

extension MCPProxyStore: MirroredStore {}
