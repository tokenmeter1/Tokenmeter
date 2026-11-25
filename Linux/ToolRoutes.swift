import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// MCP servers and the machines they run on, for the service: `GET /tools` lists every server the agents named,
/// where each runs and, for one on this machine or on a member of the mesh, the process that listens on its
/// port. `GET /mesh/tools/process` is what a member asks the machine a server runs on, which then knows that it
/// hosts tools. What is worked out without the network is in `MCPTools`.
@MainActor
final class ToolHosts {
    static let shared = ToolHosts()
    static let hostedKey = "mcpHosted"

    /// The process behind a server's port.
    struct Process: Codable, Equatable, Sendable {
        /// Whether something listens on the port at all.
        var listening: Bool
        /// The process, when it can be told: one of this service's user.
        var name: String = ""
        var pid: Int = 0
        /// Its share of one core, in percent, and its memory in GiB.
        var cpu: Double?
        var memoryGB: Double?
        /// When the port is an MCP Proxy of that machine: the tool calls that went through it since its
        /// service started, and the seconds they took there.
        var passedCalls: Int?
        var passedSeconds: Double?
    }

    /// A server another machine's agents use on this one, as that machine asked about it.
    struct Hosted: Codable, Equatable, Sendable {
        var name: String
        var port: Int
        /// The member that asked, by its name, and when, in seconds since 1970.
        var by: String
        var at: Double
    }

    struct Answer: Codable {
        struct Row: Codable {
            let name: String
            /// The agents set up with it, "claude-code" or "claude-code on dev-box".
            let agents: [String]
            let host: String
            let port: Int
            let command: String
            /// "here", "member", "elsewhere" or "outside" (see `MCPTools.Place`), and the machine.
            let kind: String
            let machine: String
            let process: Process?
            /// One line for a person: where it runs and what its process is doing.
            let detail: String
            /// When an MCP Proxy here and one on the server's machine both timed its calls: how a call's
            /// time splits between the server and the way there and back. Empty otherwise.
            let split: String
            /// The calls of the last day both proxies timed, matched call by call: the middle and the slowest.
            /// Nil when none were (the other machine doesn't share its history), and `split` gives averages.
            var pairs: MCPTools.PairSplit? = nil
        }
        struct HostedRow: Codable {
            let name: String
            let port: Int
            let by: String
            let process: Process
            let detail: String
        }
        let servers: [Row]
        /// Servers the other machines' agents use on this one.
        let hosted: [HostedRow]
        /// The members that host tools, by id, with the servers on each.
        let hosts: [String: [String]]
    }

    private var hosted: [Hosted]
    /// What members last said about a port of theirs, by member id and port.
    private var asked: [String: (process: Process?, at: Date)] = [:]
    private var asking = false
    /// The calls two MCP Proxies timed lately, by server (`MCPTools.paired`), worked out at most every ten seconds.
    private var pairedHeld: (at: Date, calls: [String: [MCPTools.PairedCall]])?
    static let pairedHours = 24.0

    private init() {
        hosted = (Prefs.defaults.data(forKey: Self.hostedKey)).flatMap { try? JSONDecoder().decode([Hosted].self, from: $0) } ?? []
    }

    // MARK: This machine

    /// The process listening on `port` here.
    nonisolated static func process(port: Int) -> Process {
        let pid = SystemProcess.listener(port)
        if pid > 0 {
            let stats = SystemProcess.stats(pid)
            return Process(listening: true, name: SystemProcess.name(of: pid), pid: Int(pid), cpu: stats?.cpu, memoryGB: stats?.memoryGB)
        }
        // Listening, but held by another user's process (root, a container): its figures can't be read.
        if let ports = SystemProcess.listeningPorts() { return Process(listening: ports.contains(port)) }
        return Process(listening: false)
    }

    /// What `process` says in a few words.
    nonisolated static func detail(_ process: Process?, port: Int) -> String {
        guard let process else { return "" }
        guard process.listening else { return "nothing listens on port \(port)" }
        guard process.pid > 0 else { return "listening on port \(port), by a process of another user" }
        var parts = [process.name.isEmpty ? "process \(process.pid)" : process.name]
        if let cpu = process.cpu { parts.append(String(format: "%.0f%% CPU", cpu)) }
        if let memory = process.memoryGB { parts.append(memory >= 1 ? String(format: "%.1f GB", memory) : String(format: "%.0f MB", memory * 1024)) }
        return parts.joined(separator: " · ")
    }

    private func remember(name: String, port: Int, by: String) {
        let now = Date().timeIntervalSince1970
        let before = hosted
        hosted.removeAll { ($0.port == port && $0.by == by) || now - $0.at > 7 * 86_400 }
        hosted.append(Hosted(name: name, port: port, by: by, at: now))
        hosted.sort { ($0.name, $0.port, $0.by) < ($1.name, $1.port, $1.by) }
        // Only what changed besides the time is written at once; the time at most once an hour.
        let same = before.map { [$0.name, "\($0.port)", $0.by] } == hosted.map { [$0.name, "\($0.port)", $0.by] }
        if !same || now - (before.map(\.at).max() ?? 0) > 3600, let data = try? JSONEncoder().encode(hosted) {
            Prefs.defaults.set(data, forKey: Self.hostedKey)
        }
    }

    // MARK: The other machines

    /// Asks each member about the servers on it, at most every ten seconds, and only while someone looks.
    private func refresh(_ wanted: [(member: String, name: String, port: Int)]) {
        guard !asking else { return }
        let due = wanted.filter { asked["\($0.member):\($0.port)"].map { Date().timeIntervalSince($0.at) > 10 } ?? true }
        guard !due.isEmpty else { return }
        asking = true
        Task { @MainActor in
            for ask in due {
                asked["\(ask.member):\(ask.port)"] = (await Self.ask(member: ask.member, name: ask.name, port: ask.port), Date())
            }
            asking = false
        }
    }

    private static func ask(member id: String, name: String, port: Int) async -> Process? {
        guard let key = MeshStore.shared.state.keys[id], let place = FleetStore.url(for: key),
              var parts = URLComponents(url: place, resolvingAgainstBaseURL: false) else { return nil }
        parts.path = "/mesh/tools/process"
        parts.queryItems = [URLQueryItem(name: "port", value: String(port)), URLQueryItem(name: "name", value: name)]
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 4
        let asked = request
        guard let (data, response) = try? await MeshFetch.data(for: asked, peer: key), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(Process.self, from: data)
    }

    /// The MCP Proxy lines of the last day, this machine's and those other machines share, joined call by call.
    private func paired(now: Date = Date()) -> [String: [MCPTools.PairedCall]] {
        if let held = pairedHeld, abs(now.timeIntervalSince(held.at)) < 10 { return held.calls }
        let after = now.timeIntervalSince1970 - Self.pairedHours * 3600
        let every = AgentHistoryStore.shared.replies
        var first = every.count
        while first > 0, every[first - 1].time >= after { first -= 1 }
        var lines = every[first...].filter { $0.via != nil }
        let fleet = FleetStore.shared
        for peer in fleet.peers {
            guard let history = fleet.histories[peer.address] else { continue }
            let host = peer.report?.host ?? history.host
            for var reply in history.agents ?? [] where reply.via != nil && reply.time >= after {
                reply.seenOn = host
                if let session = reply.session { reply.session = MCPReports.sessionKey(session) }
                lines.append(reply)
            }
        }
        lines.sort { $0.time < $1.time }
        let calls = MCPTools.paired(ToolCalls.join(ToolCalls.sightings(lines)))
        pairedHeld = (now, calls)
        return calls
    }

    // MARK: Answers

    func answer() -> Answer {
        let store = ToolServerStore.shared
        let (this, members) = store.machines
        struct Key: Hashable {
            let name: String, host: String, port: Int, command: String, kind: String, machine: String
        }
        var agents: [Key: [String]] = [:]
        var order: [Key] = []
        var memberOf: [Key: String] = [:]
        for list in store.all() {
            let home = list.home ?? ""
            for server in list.servers {
                let place = MCPTools.place(server, agentMachine: list.machine, home: home, this: this, members: members)
                let key = Key(name: server.name, host: server.host, port: server.port, command: server.command, kind: place.kind, machine: place.machine)
                if agents[key] == nil { order.append(key) }
                let onMachine = list.machine.isEmpty ? home : list.machine
                let agent = onMachine.isEmpty ? list.agent : "\(list.agent) on \(onMachine)"
                if !(agents[key] ?? []).contains(agent) { agents[key, default: []].append(agent) }
                if place.kind == "member" { memberOf[key] = place.member }
            }
        }
        var wanted: [(member: String, name: String, port: Int)] = []
        var hosts: [String: [String]] = [:]
        var rows: [Answer.Row] = []
        let paired = order.contains { $0.kind == "member" && !$0.host.isEmpty } ? paired() : [:]
        for key in order.sorted(by: { ($0.name.lowercased(), $0.machine) < ($1.name.lowercased(), $1.machine) }) {
            var process: Process?
            var detail: String
            var split = ""
            var pairs: MCPTools.PairSplit?
            let program = key.command.isEmpty ? "a program" : key.command
            switch key.kind {
            case "here":
                if key.host.isEmpty {
                    detail = "\(program) the agent starts on this machine"
                } else {
                    process = Self.process(port: key.port)
                    detail = "on this machine · " + Self.detail(process, port: key.port)
                }
                hosts[this.id, default: []].append(key.name)
            case "member":
                let member = memberOf[key] ?? ""
                if key.host.isEmpty {
                    detail = "\(program) the agent starts on \(key.machine)"
                } else {
                    wanted.append((member, key.name, key.port))
                    let proxies = MCPProxyStore.shared
                    let route = proxies.routes.first { $0.host.lowercased() == key.host.lowercased() && $0.port == key.port }
                    // Call by call where both sides' lines are here: the proxy here names the calls after its route.
                    let names = Set([key.name, route?.name ?? ""].filter { !$0.isEmpty }.map(MCPTools.fold))
                    pairs = MCPTools.PairSplit(names.flatMap { paired[$0] ?? [] }, hours: Self.pairedHours)
                    if let pairs { split = pairs.line(machine: key.machine) }
                    if let known = asked["\(member):\(key.port)"] {
                        process = known.process
                        detail = "on \(key.machine) · " + (known.process.map { Self.detail($0, port: key.port) } ?? "\(key.machine) didn't answer")
                        if pairs == nil, let there = known.process, let calls = there.passedCalls, let seconds = there.passedSeconds,
                           let route, let own = proxies.seen[route.id] {
                            split = MCPTools.split(own: (own.calls, own.seconds), there: (calls, seconds), machine: key.machine) ?? ""
                        }
                    } else {
                        detail = "on \(key.machine)"
                    }
                }
                hosts[member, default: []].append(key.name)
            case "elsewhere":
                detail = key.host.isEmpty ? "\(program) the agent starts on \(key.machine)" : "on \(key.machine), which is in no mesh"
            default:
                detail = "\(key.host)\(key.port > 0 ? ":\(key.port)" : "") · outside the mesh"
            }
            rows.append(Answer.Row(name: key.name, agents: agents[key] ?? [], host: key.host, port: key.port, command: key.command,
                                   kind: key.kind, machine: key.machine, process: process, detail: detail, split: split, pairs: pairs))
        }
        refresh(wanted)
        let now = Date().timeIntervalSince1970
        let own = hosted.filter { now - $0.at < 86_400 }
        for entry in own where !(hosts[this.id] ?? []).contains(entry.name) { hosts[this.id, default: []].append(entry.name) }
        return Answer(servers: rows, hosted: own.map { entry in
            let process = Self.process(port: entry.port)
            return Answer.HostedRow(name: entry.name, port: entry.port, by: entry.by, process: process, detail: Self.detail(process, port: entry.port))
        }, hosts: hosts.mapValues { Array(Set($0)).sorted() })
    }

    /// The servers on each member, by member id, for the Mesh page's rows.
    func hostedNames() -> [String: [String]] { answer().hosts }

    static func start() {
        let endpoint = StatusEndpoint.shared
        endpoint.route("GET", "/tools") { _ in TokenmeterService.json(shared.answer()) }
        endpoint.route("GET", "/mesh/tools/process") { request in
            guard let member = MeshStore.shared.member(signing: request) else { return .text("Members of this mesh only.\n", code: 403) }
            guard let port = request.value("port").flatMap({ Int($0) }), (1...65_535).contains(port) else { return .text("Which port?\n", code: 400) }
            let name = String((request.value("name") ?? "").prefix(80))
            shared.remember(name: name.isEmpty ? "port \(port)" : name, port: port, by: member.name)
            var answer = process(port: port)
            let proxies = MCPProxyStore.shared
            if let route = proxies.routes.first(where: { $0.listenPort == port }), let seen = proxies.seen[route.id], seen.calls > 0 {
                answer.passedCalls = seen.calls
                answer.passedSeconds = seen.seconds
            }
            return TokenmeterService.json(answer)
        }
    }
}
