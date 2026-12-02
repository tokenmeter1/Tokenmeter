import Foundation

/// A coding agent on the campus: a house on the plot of the machine it runs on, with a window for each of its
/// sessions lately and what each one waits on now. Built from Agents Live (this machine's agents, and while the
/// Machine Room is open the other members' too) by `CampusAgents.sites`; drawn by `CampusScene`.
struct AgentSite: Codable, Equatable, Sendable {
    struct Session: Codable, Equatable, Sendable {
        var id: String
        /// The folder the agent works in, by its last part; "" when it didn't say.
        var project = ""
        /// "model" (waiting on a model's answer), "tool" (in a call to an MCP server), "late" (a tool call past
        /// its usual time), "inside" (working on its own: a local tool, writing, thinking), "you" (waiting for
        /// the user) or "failed" (its last task ended in an error).
        var state: String
        /// The model or the tool, "" for neither.
        var doing = ""
        /// Seconds in that state so far.
        var seconds = 0.0
        /// The building it waits on: a model's (a facility id) or a workshop's ("tools|<plot>"); "" for none,
        /// which is the case for everything the agent does on its own.
        var target = ""
        /// A subagent's work in the session, drawn as an annex rather than a window.
        var subagent = false
        /// The workshops of MCP calls that ended in the last few seconds (`CampusAgents.toolLinger`), whose beams
        /// stay a moment: most calls take a second or less, which a campus built every few seconds would miss.
        var lately: [String] = []
    }

    /// The plot of the machine it runs on.
    var plot: String
    /// The agent's id, "claude-code".
    var agent: String
    /// "" when it runs on the machine itself, else "docker", "container", "vm" or "computer" (another computer
    /// that reports to this one).
    var place: String
    /// The container's, VM's or computer's name; "" when it runs on the machine itself.
    var machine: String
    var sessions: [Session]
    /// When the agent last did anything: a house stays this long after (`CampusAgents.keptFor`).
    var lastSeen: Date
}

enum CampusAgents {
    /// A session whose last task ended this long ago no longer counts as waiting for the user.
    static let waitingFor: TimeInterval = 900
    /// An agent's house stays this long after it last did anything, so the plot doesn't change shape every time
    /// the user pauses.
    static let keptFor: TimeInterval = 6 * 3600
    /// How long the beam of an MCP call that ended stays up.
    static let toolLinger: TimeInterval = 8

    /// Where an item's agent runs on the campus.
    struct Place: Equatable {
        var plot: String
        var place: String
        var machine: String
    }

    /// The agents to draw: every agent with an item running or ended lately, by where it runs, with a session
    /// each; and every one in `known` seen within `keptFor`, its sessions gone. `locate` places an item's agent
    /// (nil leaves it off the campus) and `target` names the building an item waits on.
    static func sites(running: [AgentLive.Item], recent: [AgentLive.Item], now: Date, known: [AgentSite] = [],
                      locate: (AgentLive.Item) -> Place?, target: (AgentLive.Item, Place) -> String) -> [AgentSite] {
        struct Key: Hashable { var plot: String; var agent: String; var machine: String }
        var sites: [Key: AgentSite] = [:]
        var order: [Key] = []
        // Per house, per session (and per subagent of it): what runs and what ended.
        var runs: [Key: [String: [AgentLive.Item]]] = [:]
        var ended: [Key: [String: [AgentLive.Item]]] = [:]
        var sessionOrder: [Key: [String]] = [:]
        func note(_ item: AgentLive.Item, running: Bool) {
            guard let place = locate(item) else { return }
            let key = Key(plot: place.plot, agent: item.agent, machine: place.machine)
            // An MCP Proxy's call alone doesn't say where the agent runs (the proxy may be on the tool's machine):
            // it lights a house the agent's own reports built, and builds none.
            if sites[key] == nil, !item.via.contains("reporter") { return }
            if sites[key] == nil {
                sites[key] = AgentSite(plot: place.plot, agent: item.agent, place: place.place, machine: place.machine, sessions: [],
                                       lastSeen: item.end ?? item.start)
                order.append(key)
            }
            sites[key]!.lastSeen = max(sites[key]!.lastSeen, running ? now : item.end ?? item.start)
            let session = (item.subagent == true ? "sub|" : "") + item.session
            if !(sessionOrder[key] ?? []).contains(session) { sessionOrder[key, default: []].append(session) }
            if running { runs[key, default: [:]][session, default: []].append(item) } else { ended[key, default: [:]][session, default: []].append(item) }
        }
        let kept = recent.filter { now.timeIntervalSince($0.end ?? $0.start) < keptFor }
        // The agents' own reports first, so a proxy's call finds the house they built.
        for item in running where item.via.contains("reporter") { note(item, running: true) }
        for item in kept where item.via.contains("reporter") { note(item, running: false) }
        for item in running where !item.via.contains("reporter") { note(item, running: true) }
        for item in kept where !item.via.contains("reporter") { note(item, running: false) }

        for key in order {
            guard var site = sites[key] else { continue }
            let place = Place(plot: site.plot, place: site.place, machine: site.machine)
            for session in (sessionOrder[key] ?? []).sorted() {
                let live = runs[key]?[session] ?? [], done = ended[key]?[session] ?? []
                let sub = session.hasPrefix("sub|")
                let id = sub ? String(session.dropFirst(4)) : session
                let project = (live + done).compactMap(\.project).first ?? ""
                // The MCP calls that just ended, newest first, each workshop once.
                var lately: [String] = []
                for call in done.filter({ $0.kind == "tool" && $0.server != nil && now.timeIntervalSince($0.end ?? $0.start) < toolLinger })
                    .sorted(by: { ($0.end ?? $0.start) > ($1.end ?? $1.start) }) {
                    let workshop = target(call, place)
                    if !workshop.isEmpty, !lately.contains(workshop) { lately.append(workshop) }
                }
                let before = site.sessions.count
                // What it does now: the call it started last, a model's or a tool's, else its task if one runs.
                if let call = live.filter({ $0.kind != "task" }).max(by: { $0.start < $1.start }) {
                    var found = AgentSite.Session(id: id, project: project, state: "inside", doing: call.name,
                                                  seconds: max(0, now.timeIntervalSince(call.start)), subagent: sub)
                    if call.kind == "step" {
                        found.state = "model"
                        found.target = target(call, place)
                    } else if call.server != nil {
                        found.state = call.late == true ? "late" : "tool"
                        found.target = target(call, place)
                        found.doing = (call.server.map { $0 + "." } ?? "") + call.name
                    } else if call.late == true {
                        found.state = "late"
                    }
                    site.sessions.append(found)
                } else if let task = live.first(where: { $0.kind == "task" }) {
                    site.sessions.append(AgentSite.Session(id: id, project: project, state: "inside",
                                                           seconds: max(0, now.timeIntervalSince(task.start)), subagent: sub))
                } else if !sub, let last = done.max(by: { ($0.end ?? $0.start) < ($1.end ?? $1.start) }),
                          now.timeIntervalSince(last.end ?? last.start) < waitingFor {
                    // Nothing runs: it has handed back to the user, or its last task failed.
                    let lastTask = done.filter { $0.kind == "task" }.max { ($0.end ?? $0.start) < ($1.end ?? $1.start) }
                    site.sessions.append(AgentSite.Session(id: id, project: project, state: lastTask?.ok == false ? "failed" : "you",
                                                           seconds: max(0, now.timeIntervalSince(last.end ?? last.start))))
                }
                if site.sessions.count > before {
                    site.sessions[site.sessions.count - 1].lately = lately.filter { $0 != site.sessions[site.sessions.count - 1].target }
                }
            }
            sites[key] = site
        }
        var found = order.compactMap { sites[$0] }
        // Agents seen earlier keep their house for a while, with no sessions lit.
        for old in known where now.timeIntervalSince(old.lastSeen) < keptFor
            && !found.contains(where: { $0.plot == old.plot && $0.agent == old.agent && $0.machine == old.machine }) {
            var kept = old
            kept.sessions = []
            found.append(kept)
        }
        // Each plot's agents in a steady order: on the machine itself first, then by name.
        return found.sorted { ($0.plot, $0.machine.isEmpty ? 0 : 1, $0.agent, $0.machine) < ($1.plot, $1.machine.isEmpty ? 0 : 1, $1.agent, $1.machine) }
    }

    /// A model request's building: on the plot its server's host is, the facility serving that port, the one
    /// with the model asked for when one server holds several. `host` is already resolved to a plot.
    static func facility(plot: String, port: Int, model: String, in facilities: [FacilityState]) -> String {
        let serving = facilities.filter { $0.machineID == plot && $0.endpoint.hasSuffix(":\(port)") }
        let wanted = fold(model)
        let match = serving.first { facility in facility.modules.contains { fold($0.model) == wanted } }
            ?? serving.first { facility in facility.modules.contains { !wanted.isEmpty && (fold($0.model).contains(wanted) || wanted.contains(fold($0.model))) } }
        return (match ?? serving.first)?.id ?? ""
    }

    /// A tool call's workshop: the plot holding a server of that name, the agent's own plot first.
    static func workshop(server: String, from plot: String, in sites: [MCPTools.Site]) -> String {
        let name = MCPTools.fold(server)
        let holding = sites.filter { site in site.servers.contains { MCPTools.fold($0.name) == name } }
        guard let site = holding.first(where: { $0.plot == plot }) ?? holding.first else { return "" }
        return CampusScene.toolID(site.plot)
    }

    /// The host and port of a server key, "studio.local:8000" or "[::1]:8080".
    static func hostPort(_ key: String) -> (host: String, port: Int)? {
        guard let colon = key.lastIndex(of: ":"), let port = Int(key[key.index(after: colon)...]) else { return nil }
        var host = String(key[..<colon]).lowercased()
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        if host.hasPrefix("http://") { host = String(host.dropFirst(7)) }
        if host.hasPrefix("https://") { host = String(host.dropFirst(8)) }
        return (host, port)
    }

    /// Whether a host is the machine the agent's container or VM runs on, as seen from inside it.
    static func isLoopback(_ host: String) -> Bool {
        ["localhost", "127.0.0.1", "::1", "0.0.0.0", "host.docker.internal", "host.containers.internal", "gateway.docker.internal",
         "host.lima.internal", "host.orb.internal"].contains(host) || host.hasPrefix("127.")
    }

    private static func fold(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Each agent's name and the short mark on its house's sign.
    static func title(_ agent: String) -> String {
        names[agent]?.title ?? agent
    }

    static func mark(_ agent: String) -> String {
        if let mark = names[agent]?.mark { return mark }
        let letters = agent.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        if letters.count >= 2 { return letters.prefix(2).compactMap(\.first).map { String($0) }.joined().uppercased() }
        return String(agent.prefix(2)).uppercased()
    }

    private static let names: [String: (title: String, mark: String)] = [
        "claude-code": ("Claude Code", "CC"), "codex": ("Codex", "CX"), "copilot-cli": ("Copilot CLI", "GH"),
        "mistral-vibe": ("Mistral Vibe", "MV"), "oh-my-pi": ("oh-my-pi", "π"), "pi": ("Pi", "PI"), "opencode": ("OpenCode", "OC"),
        "openclaw": ("OpenClaw", "CL"), "hermes": ("Hermes Agent", "HA"), "deepseek-harness": ("DeepSeek Harness", "DS"),
    ]
}

/// The agents for the campus from the live stores. Only this machine's agents unless the Machine Room was
/// opened lately: the other members' are asked for (`AgentLiveMesh`) only while someone looks.
@MainActor
enum CampusAgentSource {
    /// When a page last asked for the campus (`CampusStore.current`).
    static var watched = Date.distantPast
    /// The houses of the last build, so an agent keeps its house between its sessions.
    private static var known: [AgentSite] = []

    static func sites(plots: [PlotState], facilities: [FacilityState], tools: [MCPTools.Site], now: Date = Date()) -> [AgentSite] {
        guard let home = plots.first?.id else { return [] }
        let answer = AgentLiveSource.answer(now: now, everywhere: now.timeIntervalSince(watched) < 15)
        let fleet = FleetStore.shared
        let elsewhere = ElsewhereStore.everywhere()
        let ownAddresses = FleetStore.ownAddresses(), ownName = FleetStore.ownHostName()
        let peerNames = Dictionary(fleet.peers.map { ($0.address, $0.report?.host ?? $0.hostOnly) }, uniquingKeysWith: { first, _ in first })
        let ids = Set(plots.map(\.id))
        // Each connected machine by every name and address it goes by, to find a server's plot by its host.
        let peerHosts: [(plot: String, hosts: [String])] = fleet.peers.filter { ids.contains($0.address) }.map { peer in
            (peer.address, FleetStore.hostNames(address: peer.address, name: peer.report?.host ?? fleet.histories[peer.address]?.host ?? "",
                                                mesh: MeshStore.shared.member(at: peer.address)?.addresses ?? []))
        }
        func thisMachine(_ host: String) -> Bool { FleetStore.isThisMachine(host, addresses: ownAddresses, hostName: ownName) }

        let locate: (AgentLive.Item) -> CampusAgents.Place? = { item in
            let plot = item.member ?? home
            guard ids.contains(plot) else { return nil }
            let machine = item.machine ?? ""
            // Reports from the machine itself carry no machine name, or the machine's own.
            let own = machine.isEmpty || (item.member == nil ? thisMachine(machine) : machine.lowercased() == peerNames[plot]?.lowercased())
            if own { return CampusAgents.Place(plot: plot, place: "", machine: "") }
            let setUp = elsewhere.first { $0.agent == item.agent && $0.machine == machine }
            return CampusAgents.Place(plot: plot, place: setUp?.place ?? "computer", machine: machine)
        }
        let target: (AgentLive.Item, CampusAgents.Place) -> String = { item, place in
            if item.kind == "tool" { return item.server.map { CampusAgents.workshop(server: $0, from: place.plot, in: tools) } ?? "" }
            guard var key = item.server, !key.isEmpty else { return "" }
            // A request through one of this machine's Engine Proxies reached the proxy's target.
            if place.plot == home { key = FleetStore.throughProxy(key.lowercased().replacingOccurrences(of: "127.0.0.1:", with: "localhost:"), routes: ProxyStore.shared.routes) }
            guard let (host, port) = CampusAgents.hostPort(key) else { return "" }
            let plot: String?
            if CampusAgents.isLoopback(host) {
                // The machine the agent (or its container or VM) runs on.
                plot = place.plot
            } else if thisMachine(host) {
                plot = home
            } else {
                plot = peerHosts.first { $0.hosts.contains(host) }?.plot
            }
            guard let plot else { return "" }
            return CampusAgents.facility(plot: plot, port: port, model: item.name, in: facilities)
        }
        let found = CampusAgents.sites(running: answer.running, recent: answer.recent, now: now, known: known, locate: locate, target: target)
        known = found
        return found
    }
}
