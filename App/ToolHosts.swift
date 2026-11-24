import Foundation

/// MCP tools and where they run. A coding agent's reporter sends the list of MCP servers the agent is set up
/// with (the `mcp_servers` report: each server's name and either its host and port or the program it starts,
/// never arguments, headers, environment or tokens). With that list a tool call's name is split into its server
/// and its tool, and the server is placed on a machine: the agent's own for a program it starts, a member of the
/// mesh, or somewhere outside it. What is worked out here needs no network; `ToolServerStore` keeps the lists
/// and `ToolRoutes` (in the service) answers for them.
enum MCPTools {
    /// One MCP server as an agent is set up with it.
    struct Server: Codable, Equatable, Sendable {
        var name: String
        /// Where it listens, for a server reached over the network; "" for a program the agent starts.
        var host: String = ""
        var port: Int = 0
        /// The program the agent starts, by its name only ("npx", "uvx", "github-mcp-server"); "" for a server
        /// reached over the network.
        var command: String = ""

        var local: Bool { host.isEmpty }
    }

    /// The servers of a report's `servers` field. Whatever else a reporter put there is dropped: a URL keeps its
    /// host and port only, a command its program's name only.
    static func servers(_ value: Any?) -> [Server] {
        guard let rows = value as? [[String: Any]] else { return [] }
        var found: [Server] = []
        for row in rows.prefix(64) {
            guard let name = (row["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty, name.count <= 80 else { continue }
            var server = Server(name: name)
            if let url = row["url"] as? String, let place = place(ofURL: url) {
                server.host = place.host
                server.port = place.port
            } else if let host = (row["host"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !host.isEmpty, host.count <= 120,
                      !host.contains("/"), !host.contains("@"), !host.contains(" ") {
                server.host = host.lowercased()
                server.port = min(65_535, max(0, JSONValue.int(row["port"]) ?? 0))
            } else if let command = row["command"] as? String {
                server.command = program(command)
            }
            if !found.contains(where: { $0.name == server.name }) { found.append(server) }
        }
        return found
    }

    /// The host and port of an MCP server's URL, with the scheme's usual port when it names none.
    static func place(ofURL text: String) -> (host: String, port: Int)? {
        guard let parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), let host = parts.host, !host.isEmpty else { return nil }
        let usual = ["https": 443, "wss": 443, "http": 80, "ws": 80][parts.scheme?.lowercased() ?? ""] ?? 0
        return (host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")), parts.port ?? usual)
    }

    /// A command's program, by its name only: "/usr/local/bin/npx -y @x/server --token abc" is "npx".
    static func program(_ command: String) -> String {
        let first = command.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init) ?? ""
        let name = first.split(separator: "/").last.map(String.init) ?? ""
        return String(name.split(separator: "\\").last.map(String.init)?.prefix(60) ?? "")
    }

    // MARK: Names

    /// A tool call's name split into its MCP server and its tool, or nil for a tool of the agent's own.
    ///
    /// Agents that mark MCP tools do it as `mcp__<server>__<tool>` (Claude Code, Codex, Pi, DeepSeek Harness, one
    /// reading of Hermes), `mcp__<server>_<tool>` in lower case (oh-my-pi) or `mcp_<server>_<tool>` (the other
    /// reading of Hermes). Mistral Vibe and OpenCode name them `<server>_<tool>`, which is only told from a
    /// built-in tool with the agent's server list. `servers` are the names in that list; the longest one that
    /// fits wins, so "github_enterprise" isn't taken for "github".
    static func split(tool: String, servers: [String]) -> (server: String, tool: String)? {
        let lower = tool.lowercased()
        func known(_ rest: Substring, separators: [String]) -> (server: String, tool: String)? {
            let text = rest.lowercased()
            var best: (server: String, tool: String)?
            for name in servers {
                let folded = fold(name)
                for separator in separators where text.hasPrefix(folded + separator) && text.count > folded.count + separator.count {
                    if best == nil || name.count > best!.server.count {
                        best = (name, String(rest.dropFirst(folded.count + separator.count)))
                    }
                }
            }
            return best
        }
        if lower.hasPrefix("mcp__") {
            let rest = tool.dropFirst(5)
            if let match = known(rest, separators: ["__", "_"]) { return match }
            if let cut = rest.range(of: "__"), cut.lowerBound > rest.startIndex, cut.upperBound < rest.endIndex {
                return (String(rest[..<cut.lowerBound]), String(rest[cut.upperBound...]))
            }
            // oh-my-pi without its list: the server's name ends at the first underscore, as far as can be told.
            if let cut = rest.firstIndex(of: "_"), cut > rest.startIndex, rest.index(after: cut) < rest.endIndex {
                return (String(rest[..<cut]), String(rest[rest.index(after: cut)...]))
            }
            return rest.isEmpty ? nil : (String(rest), "")
        }
        if lower.hasPrefix("mcp_"), let match = known(tool.dropFirst(4), separators: ["_"]) { return match }
        return known(Substring(tool), separators: ["__", "_"])
    }

    /// A server's name as agents put it into a tool's name: lower case, with what isn't a letter or a digit
    /// turned into an underscore.
    static func fold(_ name: String) -> String {
        String(name.lowercased().map { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" ? $0 : "_" })
    }

    // MARK: Places

    /// Where a server runs.
    struct Place: Codable, Equatable, Sendable {
        /// "here" (this machine), "member" (another machine of the mesh), "elsewhere" (the agent's own machine,
        /// which is in no mesh: a container, a VM), "outside" (a host that is no member, a cloud server) or
        /// "unknown" (the agent sent no list that names it).
        var kind: String
        /// The machine's name, or the host for one outside the mesh; "" when unknown.
        var machine: String
        /// The member's id, for "member".
        var member: String = ""
    }

    /// A machine a host can be matched to: a member of the mesh, with the names and addresses it goes by.
    struct Machine: Equatable, Sendable {
        var id: String
        var name: String
        var hosts: [String]
    }

    static func loopback(_ host: String) -> Bool {
        let host = host.lowercased()
        return host.isEmpty || host == "localhost" || host == "::1" || host == "0.0.0.0" || host.hasPrefix("127.") || host == "host.docker.internal"
    }

    /// A host as machines are compared: lower case, without a trailing dot or ".local".
    static func bare(_ host: String) -> String {
        var host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        for ending in [".local", ".lan", ".home"] where host.hasSuffix(ending) && host.count > ending.count { host.removeLast(ending.count) }
        return host
    }

    /// Where `server` runs. `agentMachine` is the machine the agent said it runs on ("" for the machine that took
    /// its reports, which is `home`: "" for this machine, else a member's name); `this` is this machine,
    /// `members` the other machines of the mesh.
    static func place(_ server: Server?, agentMachine: String, home: String = "", this: Machine, members: [Machine]) -> Place {
        guard let server else { return Place(kind: "unknown", machine: "") }
        func machine(named name: String) -> Place? {
            let wanted = bare(name)
            if wanted.isEmpty { return nil }
            if bare(this.name) == wanted || this.hosts.contains(where: { bare($0) == wanted }) { return Place(kind: "here", machine: this.name) }
            if let member = members.first(where: { bare($0.name) == wanted || $0.hosts.contains { bare($0) == wanted } }) {
                return Place(kind: "member", machine: member.name, member: member.id)
            }
            return nil
        }
        // A program the agent starts, or a server on the agent's own loopback: the agent's machine.
        if server.local || loopback(server.host) {
            let runsOn = agentMachine.isEmpty ? home : agentMachine
            if runsOn.isEmpty { return Place(kind: "here", machine: this.name) }
            return machine(named: runsOn) ?? Place(kind: "elsewhere", machine: runsOn)
        }
        return machine(named: server.host) ?? Place(kind: "outside", machine: server.host)
    }

    /// The host of an address of the machines list ("studio.local:7733", "[fe80::1]:7733", "10.0.0.2").
    static func host(ofAddress address: String) -> String {
        var text = address
        if let scheme = text.range(of: "://") { text = String(text[scheme.upperBound...]) }
        if text.hasPrefix("["), let close = text.firstIndex(of: "]") { return String(text[text.index(after: text.startIndex)..<close]).lowercased() }
        if text.filter({ $0 == ":" }).count == 1, let colon = text.firstIndex(of: ":") { text = String(text[..<colon]) }
        return text.lowercased()
    }

    // MARK: Lists

    /// The servers one agent on one machine is set up with, as it last said.
    struct List: Codable, Equatable, Sendable {
        var agent: String
        /// The machine the agent runs on, as it named it; "" for this one.
        var machine: String
        var servers: [Server]
        /// When it was last sent, in seconds since 1970.
        var time: Double
        /// The member of the mesh that took the list in, by its name; nil for this machine.
        var home: String?
    }

    /// The lists with `agent`'s latest put in. A list not sent again in thirty days is forgotten.
    static func noting(_ list: List, in lists: [List], now: Double) -> [List] {
        var kept = lists.filter { !($0.agent == list.agent && $0.machine == list.machine) && now - $0.time < 30 * 86_400 }
        kept.append(list)
        return kept.sorted { ($0.agent, $0.machine) < ($1.agent, $1.machine) }
    }

    /// The list `agent` on `machine` sent; with none from that machine, the agent's latest from any. `lists` are
    /// in the order they are preferred: this machine's first, or the machine's whose sessions are looked at.
    static func list(for agent: String, machine: String, in lists: [List]) -> List? {
        let own = lists.filter { $0.agent == agent }
        return own.first { $0.machine == machine } ?? own.first
    }

    // MARK: A session's tool time

    /// A tool run's server and where it ran; nil for a tool of the agent's own.
    struct Located: Equatable, Sendable {
        var server: String
        var tool: String
        var place: Place
    }

    /// Tool time added up by server.
    struct ServerTotal: Codable, Equatable, Sendable {
        /// The MCP server's name; "" for the agent's own tools.
        var server: String
        var place: Place
        var runs: Int
        var seconds: Double
        var failed: Int
        /// Its tools, the longest first, by their own names.
        var tools: [String]
    }

    /// One row per MCP server, the longest first, and one for the agent's own tools when both kinds ran.
    static func totals(_ runs: [(name: String, seconds: Double, ok: Bool, located: Located?)], agentPlace: Place) -> [ServerTotal] {
        var rows: [String: ServerTotal] = [:]
        var toolSeconds: [String: [String: Double]] = [:]
        for run in runs {
            let key = run.located?.server ?? ""
            var row = rows[key] ?? ServerTotal(server: key, place: run.located?.place ?? agentPlace, runs: 0, seconds: 0, failed: 0, tools: [])
            row.runs += 1
            row.seconds += run.seconds
            if !run.ok { row.failed += 1 }
            rows[key] = row
            let tool = run.located.map { $0.tool.isEmpty ? run.name : $0.tool } ?? run.name
            toolSeconds[key, default: [:]][tool, default: 0] += run.seconds
        }
        guard rows.keys.contains(where: { !$0.isEmpty }) else { return [] }
        return rows.values.map { row in
            var row = row
            row.tools = (toolSeconds[row.server] ?? [:]).sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(6).map(\.key)
            return row
        }.sorted { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.server < $1.server }
    }
}

/// The MCP server lists the agents sent, kept with the settings. The lists the other machines took in come with
/// their shared history (`SharedHistory.tools`).
@MainActor
final class ToolServerStore {
    static let shared = ToolServerStore()
    static let key = "mcpServerLists"

    private(set) var lists: [MCPTools.List]

    private init() {
        lists = (Prefs.defaults.data(forKey: Self.key)).flatMap { try? JSONDecoder().decode([MCPTools.List].self, from: $0) } ?? []
    }

    /// Takes in a `mcp_servers` report. The same list again only moves its time, at most once an hour.
    func note(agent: String, machine: String, servers: [MCPTools.Server], at time: Date) {
        let stamp = time.timeIntervalSince1970
        if let held = lists.first(where: { $0.agent == agent && $0.machine == machine }), held.servers == servers, stamp - held.time < 3600 { return }
        lists = MCPTools.noting(MCPTools.List(agent: agent, machine: machine, servers: servers, time: stamp), in: lists, now: Date().timeIntervalSince1970)
        if let data = try? JSONEncoder().encode(lists) { Prefs.defaults.set(data, forKey: Self.key) }
    }

    /// This machine and the others of the mesh, with the names and addresses they go by.
    var machines: (this: MCPTools.Machine, members: [MCPTools.Machine]) {
        let mesh = MeshStore.shared
        var own = FleetStore.ownAddresses()
        own.append(FleetStore.ownHostName())
        let me = mesh.member(mesh.state.machineID)
        let this = MCPTools.Machine(id: mesh.state.machineID, name: me?.name ?? FleetStore.ownHostName(),
                                    hosts: own + (me?.addresses ?? []).map(MCPTools.host(ofAddress:)))
        let members = mesh.others.map { MCPTools.Machine(id: $0.id, name: $0.name, hosts: $0.addresses.map(MCPTools.host(ofAddress:))) }
        return (this, members)
    }

    /// Every list known, this machine's first; with `first`, the lists of the machine at that address before the
    /// rest.
    func all(first address: String? = nil) -> [MCPTools.List] {
        let fleet = FleetStore.shared
        func taken(at address: String) -> [MCPTools.List] {
            guard let history = fleet.histories[address] else { return [] }
            let name = fleet.peers.first { $0.address == address }?.report?.host ?? history.host
            return (history.tools ?? []).map { list in
                var list = list
                list.home = name
                return list
            }
        }
        let others = fleet.histories.keys.sorted().filter { $0 != address }.flatMap(taken)
        if let address { return taken(at: address) + lists + others }
        return lists + others
    }

    /// What tells a tool run of `agent` on `agentMachine` its server and place. `address` is the machine whose
    /// sessions are looked at, when it is another one of the mesh.
    func places(agent: String, agentMachine: String, address: String? = nil) -> XRay.ToolPlaces {
        let list = MCPTools.list(for: agent, machine: agentMachine, in: all(first: address))
        let servers = list?.servers ?? []
        let home = list?.home ?? address.flatMap { place in FleetStore.shared.peers.first { $0.address == place }?.report?.host } ?? ""
        let names = servers.map(\.name)
        let (this, members) = machines
        let locate: (String) -> MCPTools.Located? = { tool in
            guard let split = MCPTools.split(tool: tool, servers: names) else { return nil }
            let server = servers.first { $0.name == split.server } ?? servers.first { MCPTools.fold($0.name) == MCPTools.fold(split.server) }
            return MCPTools.Located(server: server?.name ?? split.server, tool: split.tool,
                                    place: MCPTools.place(server, agentMachine: agentMachine, home: home, this: this, members: members))
        }
        return XRay.ToolPlaces(locate: locate, agent: MCPTools.place(MCPTools.Server(name: ""), agentMachine: agentMachine, home: home, this: this, members: members))
    }
}
