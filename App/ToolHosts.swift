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

    /// How a call's time splits when two MCP Proxies timed the same server: one on the agent's machine (`own`)
    /// and one on the server's (`there`). Both count since their own service started, so the averages are
    /// compared, not the sums. Nil until both saw a call. What is said when no call of either side's history was
    /// matched call by call (`PairSplit`).
    static func split(own: (calls: Int, seconds: Double), there: (calls: Int, seconds: Double), machine: String) -> String? {
        guard own.calls > 0, there.calls > 0, own.seconds > 0 else { return nil }
        let whole = own.seconds / Double(own.calls)
        let inside = min(whole, there.seconds / Double(there.calls))
        return "A call takes \(short(whole)) on average since each service started: \(short(inside)) in the server on \(machine), \(short(whole - inside)) on the way there and back."
    }

    static func short(_ seconds: Double) -> String {
        seconds < 1 ? String(format: "%.0f ms", seconds * 1000) : seconds < 10 ? String(format: "%.1f s", seconds) : String(format: "%.0f s", seconds)
    }

    /// One call both MCP Proxies timed, matched call by call (`ToolCalls`): its time at the proxy on the agent's
    /// side, its time at the one on the server's machine, and when it ended, in seconds since 1970 on this
    /// machine's clock.
    struct PairedCall: Equatable, Sendable {
        var whole: Double
        var inside: Double
        var end: Double
        var onTheWay: Double { max(0, whole - inside) }
    }

    /// The calls of one server that two MCP Proxies timed lately: the middle call (by its whole time) and the
    /// slowest, each split into the server and the way there and back.
    struct PairSplit: Codable, Equatable, Sendable {
        struct Call: Codable, Equatable, Sendable {
            var seconds: Double
            var inServer: Double
            var onTheWay: Double
            var end: Date
        }
        var calls: Int
        /// The hours looked back over.
        var hours: Double
        var middle: Call
        var slowest: Call

        init?(_ paired: [PairedCall], hours: Double) {
            let sorted = paired.filter { $0.whole > 0 }.sorted { $0.whole != $1.whole ? $0.whole < $1.whole : $0.end < $1.end }
            guard let last = sorted.last else { return nil }
            func call(_ paired: PairedCall) -> Call {
                let inside = min(paired.whole, paired.inside)
                return Call(seconds: paired.whole, inServer: inside, onTheWay: paired.whole - inside, end: Date(timeIntervalSince1970: paired.end))
            }
            calls = sorted.count
            self.hours = hours
            middle = call(sorted[(sorted.count - 1) / 2])
            slowest = call(last)
        }

        /// "Over the last day, 24 calls timed by both MCP Proxies: the middle one took 4.2 s, 1.8 s in the server
        /// on studio and 2.4 s on the way there and back. The slowest took 12 s, at 14:05, 9.1 s of it on the way."
        func line(machine: String) -> String {
            let span = hours >= 24 ? "the last day" : hours == 1 ? "the last hour" : "the last \(Int(hours)) hours"
            var text = calls == 1
                ? "Over \(span), 1 call timed by both MCP Proxies: it took \(MCPTools.short(middle.seconds)), "
                : "Over \(span), \(calls) calls timed by both MCP Proxies: the middle one took \(MCPTools.short(middle.seconds)), "
            text += "\(MCPTools.short(middle.inServer)) in the server on \(machine) and \(MCPTools.short(middle.onTheWay)) on the way there and back."
            if calls > 1, slowest.seconds > middle.seconds {
                let clock = DateFormatter()
                clock.dateFormat = "HH:mm"
                text += " The slowest took \(MCPTools.short(slowest.seconds)), at \(clock.string(from: slowest.end)), \(MCPTools.short(slowest.onTheWay)) of it on the way."
            }
            return text
        }
    }

    /// The calls two MCP Proxies timed, by the folded name of the server as the proxy on the agent's side calls
    /// it: those whose near side is this machine's and whose far side came from another machine's history.
    static func paired(_ calls: [ToolCalls.Call]) -> [String: [PairedCall]] {
        var found: [String: [PairedCall]] = [:]
        for call in calls {
            guard let near = call.near, near.seenOn.isEmpty, let whole = near.seconds, let end = near.end,
                  let inside = call.far?.seconds, let server = split(tool: near.tool, servers: [])?.server else { continue }
            found[fold(server), default: []].append(PairedCall(whole: whole, inside: inside, end: end))
        }
        return found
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

/// Time agents spent waiting on one MCP server lately, for the Doctor: how much of their working time it took,
/// and what the machine it runs on was doing during those calls.
struct ToolWait: Equatable, Sendable {
    var server: String
    var place: MCPTools.Place
    /// The agents that called it, by name.
    var agents: [String]
    var runs: Int
    var failed: Int
    /// Seconds its calls took, and the seconds the same sessions spent working in the same time (model requests
    /// and every tool), so the share is of working time, not of time waiting for you. Where MCP Proxies timed a
    /// call, `seconds` is only what the server can be blamed for: the time before the call reached the proxy is
    /// `before`, the time between two proxies there and back `way`.
    var seconds: Double
    var working: Double
    /// The host's processor use (0 to 100) and memory pressure (1 normal, 2 elevated, 4 critical) averaged over
    /// the minutes of the calls; nil when that machine's history isn't here.
    var hostCPU: Double?
    var hostPressure: Double?
    var before = 0.0
    var way = 0.0
    /// The server's own time and the calls of agents seen only through an MCP Proxy, not in `seconds` or `runs`.
    var unreported = 0.0
    var unreportedRuns = 0

    var share: Double { working > 0 ? min(1, seconds / working) : 0 }
    /// Everything the agents waited on its calls.
    var whole: Double { seconds + unreported + before + way }
}

extension MCPTools {
    /// What a session did lately, as the waits are counted from it.
    struct Work {
        var agent: String
        /// Each model request's start and end.
        var calls: [(start: Date, end: Date)]
        var tools: [XRay.ToolRun]
        /// False for an agent seen only through an MCP Proxy: its working time isn't known, so its calls count on
        /// the way to a server and as `unreported`, but not in a share of working time.
        var reported = true
    }

    /// The waits on each MCP server in the hour before `now`. `samples` gives a machine's one-a-minute history by
    /// place, when it is here.
    static func waits(_ sessions: [Work], now: Date, window: TimeInterval = 3600, samples: (Place) -> [MachineSample]?) -> [ToolWait] {
        let from = now.addingTimeInterval(-window)
        func inside(_ start: Date, _ end: Date) -> Double { max(0, min(end, now).timeIntervalSince(max(start, from))) }
        struct Key: Hashable { var server: String; var kind: String; var machine: String }
        var found: [Key: ToolWait] = [:]
        var spans: [Key: [(Date, Date)]] = [:]
        for session in sessions {
            let working = session.calls.map { inside($0.start, $0.end) }.reduce(0, +) + session.tools.map { inside($0.start, $0.end) }.reduce(0, +)
            var touched: Set<Key> = []
            for run in session.tools {
                guard let server = run.server, let place = run.place else { continue }
                let seconds = inside(run.start, run.end)
                guard seconds > 0 else { continue }
                let key = Key(server: server, kind: place.kind, machine: place.machine)
                var wait = found[key] ?? ToolWait(server: server, place: place, agents: [], runs: 0, failed: 0, seconds: 0, working: 0)
                if !run.ok { wait.failed += 1 }
                // A call's time before it reached the proxy, and on the way between two proxies, is no fault of
                // the server's: split off in proportion to the part of the call inside the hour.
                let length = run.seconds
                let before = length > 0 ? min(1, max(0, run.beforeServer ?? 0) / length) : 0
                let way = length > 0 ? min(1 - before, max(0, run.onTheWay ?? 0) / length) : 0
                wait.before += seconds * before
                wait.way += seconds * way
                spans[key, default: []].append((max(run.start, from), min(run.end, now)))
                guard session.reported else {
                    wait.unreported += seconds * (1 - before - way)
                    wait.unreportedRuns += 1
                    found[key] = wait
                    continue
                }
                wait.runs += 1
                wait.seconds += seconds * (1 - before - way)
                if !wait.agents.contains(session.agent) { wait.agents.append(session.agent) }
                found[key] = wait
                touched.insert(key)
            }
            for key in touched { found[key]?.working += working }
        }
        return found.map { key, wait in
            var wait = wait
            if let history = samples(wait.place), !history.isEmpty {
                // A minute's sample counts when a call ran in that minute.
                let during = history.filter { sample in
                    (spans[key] ?? []).contains { sample.time >= $0.0.addingTimeInterval(-60) && sample.time <= $0.1.addingTimeInterval(60) }
                }
                let cpu = during.compactMap(\.cpu), pressure = during.compactMap(\.pressure)
                if !cpu.isEmpty { wait.hostCPU = cpu.reduce(0, +) / Double(cpu.count) }
                if !pressure.isEmpty { wait.hostPressure = pressure.reduce(0, +) / Double(pressure.count) }
            }
            return wait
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
    /// The Machine Room's workshops as last worked out, for the plots they were worked out for.
    var sitesHeld: (plots: [String], at: Date, sites: [MCPTools.Site])?

    private init() {
        lists = (Prefs.defaults.data(forKey: Self.key)).flatMap { try? JSONDecoder().decode([MCPTools.List].self, from: $0) } ?? []
    }

    /// Takes in a `mcp_servers` report. The same list again only moves its time, at most once an hour.
    func note(agent: String, machine: String, servers: [MCPTools.Server], at time: Date) {
        let stamp = time.timeIntervalSince1970
        // An agent set up to go through an MCP Proxy here names the proxy: the server is where the proxy passes on to.
        let servers = servers.map { server -> MCPTools.Server in
            guard !server.local, let upstream = MCPProxyStore.shared.upstream(host: server.host, port: server.port) else { return server }
            var server = server
            server.host = upstream.host
            server.port = upstream.port
            return server
        }
        if let held = lists.first(where: { $0.agent == agent && $0.machine == machine }), held.servers == servers, stamp - held.time < 3600 { return }
        lists = MCPTools.noting(MCPTools.List(agent: agent, machine: machine, servers: servers, time: stamp), in: lists, now: Date().timeIntervalSince1970)
        sitesHeld = nil
        if let data = try? JSONEncoder().encode(lists) { Prefs.defaults.set(data, forKey: Self.key) }
    }

    /// Notes a server the MCP Proxy or `tokenmeter mcp-wrap` saw an agent call, where the agent's own list (if
    /// it sent one) doesn't have it.
    func noteSeen(agent: String, machine: String, server: MCPTools.Server) {
        let held = lists.first { $0.agent == agent && $0.machine == machine }
        var servers = held?.servers ?? []
        guard !servers.contains(where: { MCPTools.fold($0.name) == MCPTools.fold(server.name) }) else { return }
        servers.append(server)
        note(agent: agent, machine: machine, servers: servers, at: Date())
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

    /// What this machine's agents waited on over the last hour, for the Doctor: the waits on each MCP server, and
    /// the slowest task that ended in that hour. An agent with no reporter counts through its MCP Proxy's calls,
    /// placed by the proxy's route; the far side of a call that went through a second MCP Proxy comes from that
    /// machine's shared history.
    func lately(now: Date = Date()) -> (waits: [ToolWait], slowest: Doctor.SlowTask?) {
        // Long enough before the hour that a task ending in it is whole.
        let since = now.addingTimeInterval(-3 * 3600)
        let after = since.timeIntervalSince1970
        // The replies are kept oldest first: only the last three hours are looked at.
        let every = AgentHistoryStore.shared.replies
        var first = every.count
        while first > 0, every[first - 1].time >= after { first -= 1 }
        var replies = Array(every[first...])
        guard !replies.isEmpty else { return ([], nil) }
        let fleet = FleetStore.shared
        for peer in fleet.peers {
            guard let history = fleet.histories[peer.address] else { continue }
            let host = peer.report?.host ?? history.host
            for var reply in history.agents ?? [] where reply.via != nil && reply.time >= after {
                reply.seenOn = host
                if let session = reply.session { reply.session = MCPReports.sessionKey(session) }
                replies.append(reply)
            }
        }
        replies.sort { $0.time < $1.time }
        var sessions: [MCPTools.Work] = []
        var slowest: Doctor.SlowTask?
        for group in XRay.groups(replies: replies, rows: [], since: since) where group.source == "agent" || group.source == "mcp" {
            // Another machine's proxy calls that met none of this machine's are that machine's to tell.
            if group.source == "mcp", !group.tools.contains(where: { $0.clock.isEmpty }) { continue }
            let agentMachine = group.events.compactMap(\.machine).last ?? ""
            let story = XRay.story(group, places: places(agent: group.name, agentMachine: agentMachine))
            if story.tools.contains(where: { $0.server != nil }) {
                sessions.append(MCPTools.Work(agent: group.name, calls: story.calls.map { ($0.start, $0.end) }, tools: story.tools, reported: group.source == "agent"))
            }
            if let task = Doctor.SlowTask.slowest(story, source: group.source, key: group.key, now: now),
               task.breakdown.seconds > slowest?.breakdown.seconds ?? 0 {
                slowest = task
            }
        }
        let waits = MCPTools.waits(sessions, now: now) { place in
            switch place.kind {
            case "here": return MachineMonitor.shared.history.samples("hour")
            case "member":
                guard let key = MeshStore.shared.state.keys[place.member] else { return nil }
                return fleet.machineHistories[key]?.samples("hour")
            default: return nil
            }
        }
        return (waits, slowest)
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
        var servers = list?.servers ?? []
        // An agent's calls through an MCP Proxy here are named after its route, and placed where the route goes,
        // whether or not the agent sent its list.
        if address == nil {
            let here = FleetStore.ownHostName()
            for route in MCPProxyStore.shared.routes where !servers.contains(where: { MCPTools.fold($0.name) == MCPTools.fold(route.name) }) {
                // The route's loopback is this machine's, wherever the agent runs.
                servers.append(MCPTools.Server(name: route.name, host: MCPTools.loopback(route.host) ? here : route.host, port: route.port))
            }
        }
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

// MARK: - The Machine Room

extension MCPTools {
    /// The MCP servers on one machine of the campus, for the Machine Room: a workshop on that machine's plot.
    struct Site: Codable, Equatable, Sendable {
        struct Server: Codable, Equatable, Sendable {
            var name: String
            /// "port 18931", or the program the agent starts.
            var detail = ""
            /// The agents set up with it.
            var agents: [String] = []
            /// Its calls in the last hour, as the agents reporting to this machine timed them.
            var runs = 0
            var failed = 0
            var seconds = 0.0
            /// Calls an agent is waiting on now, and the plots of the machines those agents are on.
            var running = 0
            var from: [String] = []
            /// Its calls an MCP Proxy saw end in the last `wireWindow`, newest last, at most `wireMost`: what the
            /// campus's Wire view carries as parcels. Missing when there were none.
            var wire: [WireCall]? = nil
        }
        /// The plot of the machine the servers run on.
        var plot: String
        var servers: [Server]

        var running: Int { servers.map(\.running).reduce(0, +) }
    }

    /// One call an MCP Proxy (or `mcp-wrap`) saw go by, as the Wire view shows it: its size and, where the proxy
    /// noted when the answer began, where its time went (`WireSplit`).
    struct WireCall: Codable, Equatable, Sendable {
        var tool: String
        /// The plot of the agent's machine, "" when it isn't on the campus.
        var from: String
        /// When it ended, seconds since 1970, and how long it took.
        var end: Double
        var seconds: Double
        var ok: Bool
        var bytesIn: Int?
        var bytesOut: Int?
        /// Seconds in the server, coming back and on the way; nil when the proxy didn't note when the answer began.
        var server: Double?
        var transfer: Double?
        var way: Double?
        /// Whether the round trip was known, so the way is apart from the server.
        var tripKnown: Bool?
        /// `WireSplit.Verdict`'s raw value, or nil without a split.
        var verdict: String?
        /// "mcp-proxy" or "mcp-wrap".
        var via: String
    }

    /// How long a call stays on the Wire view after it ended, and how many of one server's are kept.
    static let wireWindow: TimeInterval = 120
    static let wireMost = 6

    /// One call of an MCP server's tool, placed on the campus.
    struct Call: Equatable {
        var server: String
        /// The plot the server is on, and the plot of the agent's machine ("" when it isn't on the campus).
        var plot: String
        var from: String
        /// Seconds since 1970; no end while the agent still waits.
        var start: Double
        var end: Double?
        var ok = true
        /// The tool, and whether only the MCP Proxy or `tokenmeter mcp-wrap` saw the call, not the agent's reporter.
        var tool = ""
        var seenPassing = false
        /// What the proxy nearest the agent saw of it, when one did.
        var passing: ToolCalls.Sighting? = nil
    }

    /// A call with no end after this long is taken as lost (the agent stopped), not as still running.
    static let lostAfter: TimeInterval = 900

    /// The calls among `events` (tool events of the agents' reporters, the MCP Proxy and `mcp-wrap`) that
    /// `locate` puts on the campus, each call once however many saw it (`ToolCalls`). `locate` is handed the
    /// call's start as an event: its agent, its agent's machine and its tool.
    static func calls(_ events: [SavedReply], locate: (SavedReply) -> (server: String, plot: String, from: String)?) -> [Call] {
        var found: [Call] = []
        for call in ToolCalls.join(ToolCalls.sightings(events)) {
            var event = SavedReply.event("tool_start", at: call.start, agent: call.agent, session: call.session, tool: call.tool)
            event.machine = call.machine.isEmpty ? nil : call.machine
            guard let place = locate(event) else { continue }
            let tool = MCPTools.split(tool: call.tool, servers: [place.server])?.tool ?? ""
            found.append(Call(server: place.server, plot: place.plot, from: place.from, start: call.start, end: call.end, ok: call.ok,
                              tool: tool, seenPassing: !call.reporterConfirmed, passing: call.near ?? call.far))
        }
        return found
    }

    /// A call as the Wire view keeps it.
    static func wireCall(_ call: Call, _ seen: ToolCalls.Sighting, end: Double) -> WireCall {
        var found = WireCall(tool: call.tool, from: call.from, end: end, seconds: max(0, end - call.start), ok: call.ok,
                             bytesIn: seen.bytesIn, bytesOut: seen.bytesOut, via: seen.witness == .wrap ? "mcp-wrap" : "mcp-proxy")
        if let split = WireSplit.of(seen) {
            found.server = split.server
            found.transfer = split.transfer
            found.way = split.way
            found.tripKnown = split.tripKnown
            found.verdict = WireSplit.verdict(split, bytes: seen.bytesOut).rawValue
        }
        return found
    }

    /// The workshops of the campus: every server placed on one of its machines, with its calls of the last hour
    /// and those running now. Servers keep the order they were listed in; plots the campus's.
    static func sites(_ placed: [(server: Server, agent: String, plot: String)], calls: [Call], plots: [String],
                      now: Date, window: TimeInterval = 3600) -> [Site] {
        let now = now.timeIntervalSince1970, since = now - window
        var sites: [Site] = []
        for entry in placed where plots.contains(entry.plot) {
            let index = sites.firstIndex { $0.plot == entry.plot } ?? {
                sites.append(Site(plot: entry.plot, servers: []))
                return sites.count - 1
            }()
            if let held = sites[index].servers.firstIndex(where: { $0.name == entry.server.name }) {
                if !sites[index].servers[held].agents.contains(entry.agent) { sites[index].servers[held].agents.append(entry.agent) }
                continue
            }
            let server = entry.server
            let detail = server.local ? (server.command.isEmpty ? "a program the agent starts" : "\(server.command), started by the agent")
                : server.port > 0 ? "port \(server.port)" : ""
            sites[index].servers.append(Site.Server(name: server.name, detail: detail, agents: [entry.agent]))
        }
        for call in calls {
            guard let site = sites.firstIndex(where: { $0.plot == call.plot }),
                  let server = sites[site].servers.firstIndex(where: { $0.name == call.server }) else { continue }
            if let end = call.end {
                let seconds = min(end, now) - max(call.start, since)
                guard seconds > 0 || (end >= since && end <= now) else { continue }
                sites[site].servers[server].runs += 1
                sites[site].servers[server].seconds += max(0, seconds)
                if !call.ok { sites[site].servers[server].failed += 1 }
                if let seen = call.passing, end >= now - wireWindow, end <= now + 1 {
                    var list = sites[site].servers[server].wire ?? []
                    list.append(wireCall(call, seen, end: end))
                    list.sort { $0.end < $1.end }
                    if list.count > wireMost { list.removeFirst(list.count - wireMost) }
                    sites[site].servers[server].wire = list
                }
            } else if now - call.start <= lostAfter, call.start <= now {
                sites[site].servers[server].running += 1
                if !call.from.isEmpty, !sites[site].servers[server].from.contains(call.from) { sites[site].servers[server].from.append(call.from) }
            }
        }
        return sites.sorted { (plots.firstIndex(of: $0.plot) ?? 0) < (plots.firstIndex(of: $1.plot) ?? 0) }
    }
}

extension ToolServerStore {
    /// The plot of the campus a place is: this machine's, or a member's by the address it is connected under,
    /// or else by its name.
    func plot(of place: MCPTools.Place, in plots: [PlotState]) -> String? {
        switch place.kind {
        case "here": return plots.first?.id
        case "member":
            if let address = MeshStore.shared.state.keys[place.member], plots.contains(where: { $0.id == address }) { return address }
            return CampusScene.helperPlot(place.machine, besides: plots.first?.id ?? "", in: plots)?.id
        default: return nil
        }
    }

    /// The workshops for the Machine Room. Worked out at most every five seconds, and not at all while no agent
    /// has sent its servers.
    func sites(plots: [PlotState], now: Date = Date()) -> [MCPTools.Site] {
        let lists = all()
        guard !lists.isEmpty, !plots.isEmpty else { return [] }
        let ids = plots.map(\.id)
        if let held = sitesHeld, held.plots == ids, abs(now.timeIntervalSince(held.at)) < 5 { return held.sites }
        let (this, members) = machines
        var placed: [(server: MCPTools.Server, agent: String, plot: String)] = []
        for list in lists {
            for server in list.servers {
                let place = MCPTools.place(server, agentMachine: list.machine, home: list.home ?? "", this: this, members: members)
                if let plot = plot(of: place, in: plots) { placed.append((server, list.agent, plot)) }
            }
        }
        var found: [MCPTools.Site] = []
        if !placed.isEmpty {
            // This machine's agents' calls, from the newest back to an hour and a lost call's time ago.
            let since = now.timeIntervalSince1970 - 3600 - MCPTools.lostAfter
            let replies = AgentHistoryStore.shared.replies
            var first = replies.count
            while first > 0, replies[first - 1].time >= since { first -= 1 }
            let events = replies[first...].filter { ["tool_start", "tool_end", "tool_call"].contains($0.kind ?? "") }
            var known: [String: XRay.ToolPlaces] = [:]
            let calls = MCPTools.calls(events) { event in
                let machine = event.machine ?? ""
                let key = "\(event.agent)|\(machine)"
                let places = known[key] ?? self.places(agent: event.agent, agentMachine: machine)
                known[key] = places
                guard let tool = event.tool, let located = places.locate(tool), let plot = self.plot(of: located.place, in: plots) else { return nil }
                return (located.server, plot, self.plot(of: places.agent, in: plots) ?? "")
            }
            found = MCPTools.sites(placed, calls: calls, plots: ids, now: now)
        }
        sitesHeld = (ids, now, found)
        return found
    }
}
