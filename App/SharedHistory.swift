#if canImport(Combine)
import Combine
#endif
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What a machine hands another that shows its Usage and Performance next to its own: the tokens counted by
/// day, the request log and how long each server was busy. Unlike the status report this is history, so it is
/// only given once "Share Usage History" is switched on in Settings on the machine it belongs to, and the
/// machine reading it keeps it in memory, apart from its own, never in its files. Gizmo's choices ride along
/// (`GizmoShare`); those the reading machine does merge into its own Gizmo and keep.
///
/// `GET /shared/history?since=<seconds since 1970>` answers with it. `rows` are the logged requests that
/// finished after `since`, the latest `rowLimit` at most; the rest is sent whole each time.
struct SharedHistory: Codable {
    static let path = "/shared/history"
    /// The setting that lets other machines read it. Off unless switched on.
    static let key = "shareUsageHistory"
    static let rowLimit = 30_000
    /// The header a reading machine names itself in.
    static let readerHeader = "X-Tokenmeter-Host"
    /// The machines that read this one's history lately, by the name they gave, with when they last did.
    @MainActor static var readers: [String: Date] = [:]

    var schema = 1
    /// The machine's name for itself.
    var host: String
    /// Every server's use together, keyed "yyyy-MM-dd" in that machine's time zone, and the same per server.
    var days: [String: DayUsage]
    var servers: [String: [String: DayUsage]]
    var activity: [String: [String: ServerActivity]]
    var rows: [LoggedRequest]
    /// Gizmo's choices, seen awards and missions, so connected machines show one Gizmo. Missing from older versions.
    var gizmo: GizmoShare?
    /// The notes of changes made on that machine, for its history chart and comparisons. Missing from older versions.
    var markers: [ChangeMarker]?
    /// What coding agents reported finishing since `since`, for that machine's session X-ray. Missing from older versions.
    var agents: [SavedReply]?
    /// The latest Tuning Lab runs made on that machine. Missing from older versions.
    var lab: [LabRun]?
    /// The MCP server lists that machine's agents sent, which give its sessions' tool calls a server and a
    /// machine. Missing from versions before 0.8.3.
    var tools: [MCPTools.List]?
    /// That machine's proxies, so an agent's reply sent to one of its proxy ports is matched to the server the
    /// proxy passes it on to. Missing from older versions.
    var proxies: [ProxyRoute]?
    /// The coding agents set up in a container, a VM or on another computer that report to that machine, so
    /// every member lists them under Elsewhere. Missing from versions before 0.9.3.
    var elsewhere: [ElsewhereAgent]?

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return decoder
    }()

    @MainActor static var isShared: Bool { Prefs.defaults.bool(forKey: key) }

    /// This machine's history, with the logged requests that finished after `since`.
    @MainActor static func current(since: Double) -> SharedHistory {
        let rows = RequestLogStore.shared.latest(rowLimit, since: since)
        let agents = AgentHistoryStore.shared.latest(rowLimit, since: since)
        return SharedHistory(host: StatusReport.machineName, days: UsageStore.shared.days, servers: UsageStore.shared.servers,
                             activity: ActivityStore.shared.days, rows: rows,
                             gizmo: GizmoStore.shared.share, markers: MarkerStore.shared.markers, agents: agents,
                             lab: TuningLab.shared.shared, tools: ToolServerStore.shared.lists, proxies: ProxyStore.shared.routes,
                             elsewhere: ElsewhereStore.shared.agents)
    }

    /// Adds the route to the status endpoint. It refuses everyone until the setting is on.
    @MainActor static func register() {
        StatusEndpoint.shared.route("GET", path) { request in
            // Members of the mesh share their history with each other; anyone else only while the setting is on.
            guard isShared || MeshStore.shared.member(signing: request) != nil else {
                return .text("This machine doesn't share its usage history. Add it to the mesh, or switch on Share Usage History Outside the Mesh on its Mesh page.\n", code: 403)
            }
            if let reader = request.headers[readerHeader.lowercased()]?.trimmingCharacters(in: .whitespaces), !reader.isEmpty {
                readers[String(reader.prefix(100))] = Date()
            }
            var since = 0.0
            for item in request.query.split(separator: "&") where item.hasPrefix("since=") {
                since = Double(item.dropFirst(6)) ?? 0
            }
            guard let data = try? encoder.encode(current(since: since.isFinite ? since : 0)) else {
                return .text("The history couldn't be written out.\n", code: 500)
            }
            return LocalResponse(body: data)
        }
        // The findings and forecasts, under the same setting: a machine that shares its history shares these.
        StatusEndpoint.shared.route("GET", SharedInsights.path) { request in
            guard isShared || MeshStore.shared.member(signing: request) != nil else {
                return .text("This machine doesn't share its usage history, and so not its findings either.\n", code: 403)
            }
            let report = InsightsReport.local()
            let history = InsightStore.shared.history().events.filter { $0.machine == nil }
            let shared = SharedInsights(host: StatusReport.machineName, open: report.open,
                                        forecasts: report.forecasts?.forecasts ?? [], recent: report.recent, learning: report.learning,
                                        record: report.forecasts?.record, outlook: report.forecasts?.outlook,
                                        notForecast: report.forecasts?.notForecast,
                                        history: Array(history.prefix(SharedInsights.historyLimit)))
            return LocalResponse(body: (try? StatusReport.encode(shared)) ?? Data("{}".utf8))
        }
    }
}

/// Whose history a page shows: every machine's together, this machine's alone, or one other machine's.
enum MachineScope: Hashable {
    case all, here
    /// By the address the machine was added under.
    case machine(String)

    /// "all", "here", or a machine's address; nothing means all.
    init(_ text: String?) {
        switch text ?? "" {
        case "", "all": self = .all
        case "here": self = .here
        default: self = .machine(text ?? "")
        }
    }

    var text: String {
        switch self {
        case .all: return "all"
        case .here: return "here"
        case .machine(let address): return address
        }
    }
}

extension DayUsage {
    /// A day's use made up from logged requests, the way `UsageStore.record` counts them.
    init(rows: [LoggedRequest], calendar: Calendar = .current) {
        self.init()
        for row in rows {
            let prompt = max(0, row.prompt), output = max(0, row.output), cached = min(max(0, row.cached), prompt)
            let tokens = prompt + output
            guard tokens > 0 else { continue }
            requests += max(1, row.requests)
            self.prompt += prompt
            self.cached += cached
            self.output += output
            if !row.model.isEmpty {
                models[row.model, default: 0] += tokens
                modelTokens[row.model, default: TokenSplit()] += TokenSplit(prompt: prompt, cached: cached, output: output)
            }
            let named = row.client ?? ""
            let client = named.isEmpty || named == "—" ? DayUsage.unidentified : named
            clients[client, default: 0] += tokens
            add(tokens, hour: calendar.component(.hour, from: row.date))
        }
    }

    /// This day's use without another's, for taking out what was counted twice. Nothing goes below zero.
    func subtracting(_ other: DayUsage) -> DayUsage {
        var rest = self
        rest.requests = max(0, requests - other.requests)
        rest.prompt = max(0, prompt - other.prompt)
        rest.output = max(0, output - other.output)
        rest.cached = min(rest.prompt, max(0, cached - other.cached))
        for (name, tokens) in other.models {
            let left = (rest.models[name] ?? 0) - tokens
            rest.models[name] = left > 0 ? left : nil
        }
        for (name, split) in other.modelTokens {
            guard let had = rest.modelTokens[name] else { continue }
            let left = TokenSplit(prompt: max(0, had.prompt - split.prompt), cached: max(0, had.cached - split.cached),
                                  output: max(0, had.output - split.output))
            rest.modelTokens[name] = left.total > 0 ? left : nil
        }
        for (name, tokens) in other.clients {
            let left = (rest.clients[name] ?? 0) - tokens
            rest.clients[name] = left > 0 ? left : nil
        }
        if rest.hours.count == 24, other.hours.count == 24 {
            for hour in 0..<24 { rest.hours[hour] = max(0, rest.hours[hour] - other.hours[hour]) }
        }
        return rest
    }
}

// MARK: - Every machine together

extension FleetStore {
    /// A machine that shares its history.
    struct Sharer: Identifiable, Equatable {
        let address: String
        let name: String
        var id: String { address }
    }

    /// The machines whose history is here to show, in the order they were added.
    var sharers: [Sharer] {
        peers.compactMap { peer in
            histories[peer.address].map { Sharer(address: peer.address, name: peer.report?.host ?? $0.host) }
        }
    }

    /// `scope` as it can be shown now: a machine that no longer shares its history reads as all of them.
    func resolved(_ scope: MachineScope) -> MachineScope {
        if case .machine(let address) = scope, histories[address] == nil { return .all }
        return scope
    }

    /// The names this machine would file a server under that another machine files under `key` ("host:port").
    /// That machine's own servers are "localhost" there and go by the machine's name or address here.
    private func names(for key: String, on peer: Peer, called host: String) -> [String] {
        guard let colon = key.lastIndex(of: ":"), let port = Int(key[key.index(after: colon)...]) else { return [key] }
        let server = String(key[..<colon])
        guard server == "localhost" else { return [UsageStore.serverKey(host: server, port: port)] }
        let mesh = MeshStore.shared.member(at: peer.address)?.addresses ?? []
        return Self.hostNames(address: peer.address, name: host, mesh: mesh).map { UsageStore.serverKey(host: $0, port: port) }
    }

    /// Every name and address a connected machine goes by, lowercased, the one it was added under first: an
    /// agent elsewhere may reach its server by any of them ("studio.local", "mac-studio.local", an address of
    /// another of its networks). `mesh` is its addresses in the mesh's member list, "host:port".
    nonisolated static func hostNames(address: String, name: String, mesh: [String]) -> [String] {
        var hosts: [String] = []
        func add(_ host: String?) {
            guard var host = host?.trimmingCharacters(in: .whitespaces).lowercased(), !host.isEmpty else { return }
            if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
            if !hosts.contains(host) { hosts.append(host) }
        }
        add(url(for: address)?.host)
        add(name)
        if !name.isEmpty, !name.lowercased().hasSuffix(".local") { add(name + ".local") }
        for other in mesh { add(url(for: other)?.host) }
        return hosts
    }

    /// The server a request to `key` reached when `key` is one of the machine's proxy ports ("localhost:9099"):
    /// the proxy's target, "localhost" when the target is on that machine. Any other key is returned as it is.
    /// The keys are as the machine with the proxies files them.
    nonisolated static func throughProxy(_ key: String, routes: [ProxyRoute]) -> String {
        guard key.hasPrefix("localhost:"), let port = Int(key.dropFirst("localhost:".count)),
              let route = routes.first(where: { $0.listenPort == port }) else { return key }
        var host = route.host.trimmingCharacters(in: .whitespaces).lowercased()
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        return "\(OMLX.isLoopback(host) || host == "localhost" ? "localhost" : host):\(route.port)"
    }

    /// The name this machine shows a server under, for a key as this machine files it. A key that names a
    /// connected machine by any of its names or addresses becomes the one name that machine's own rows go by
    /// here (see `renamed`), so an agent here that called "studio.local:8000" and the Studio's own log of
    /// "localhost:8000" name one server. Made once per use, it remembers what it worked out.
    func serverNamer() -> (String) -> String {
        let known = UsageStore.shared.servers
        let machines = peers.map { peer -> (Peer, String) in (peer, peer.report?.host ?? histories[peer.address]?.host ?? peer.address) }
        var cache: [String: String] = [:]
        return { key in
            if let found = cache[key] { return found }
            var result = key
            if !key.hasPrefix("localhost:"), let colon = key.lastIndex(of: ":"), let port = Int(key[key.index(after: colon)...]) {
                for (peer, host) in machines {
                    let choices = self.names(for: "localhost:\(port)", on: peer, called: host)
                    guard choices.contains(key) else { continue }
                    result = choices.first { known[$0] != nil } ?? choices.first ?? key
                    break
                }
            }
            cache[key] = result
            return result
        }
    }

    /// The connected machine whose own server `server` (a key as this machine shows it) is, if any.
    func peer(serving server: String) -> Peer? {
        guard let colon = server.lastIndex(of: ":"), let port = Int(server[server.index(after: colon)...]) else { return nil }
        let host = String(server[..<colon])
        return peers.first { peer in
            peer.report?.host.lowercased() == host
                || names(for: "localhost:\(port)", on: peer, called: peer.report?.host ?? histories[peer.address]?.host ?? peer.address).contains(server)
        }
    }

    /// The days of each sharing machine's servers that are already counted, by this machine or by a machine
    /// earlier in the list: two machines watching one server each count its requests, and together they are
    /// counted once. By machine address, then by the server's key there.
    private func countedTwice() -> [String: [String: Set<String>]] {
        var claimed: [String: Set<String>] = [:]
        for (server, days) in UsageStore.shared.servers {
            claimed[server] = Set(days.filter { $0.value.total > 0 }.keys)
        }
        var twice: [String: [String: Set<String>]] = [:]
        for peer in peers {
            guard let history = histories[peer.address] else { continue }
            var claims: [String: Set<String>] = [:]
            for (server, days) in history.servers {
                let names = names(for: server, on: peer, called: peer.report?.host ?? history.host)
                let used = Set(days.filter { $0.value.total > 0 }.keys)
                var taken: Set<String> = []
                for name in names { taken.formUnion(used.intersection(claimed[name] ?? [])) }
                if !taken.isEmpty { twice[peer.address, default: [:]][server] = taken }
                for name in names { claims[name, default: []].formUnion(used) }
            }
            // Claimed once the machine's own servers are all looked at, so it doesn't rule out itself.
            for (name, days) in claims { claimed[name, default: []].formUnion(days) }
        }
        return twice
    }

    /// Another machine's history, with its server days this machine or an earlier one counts too (see
    /// `countedTwice`) and the names this machine would file each of its servers under.
    struct Shared {
        let history: SharedHistory
        let twice: [String: Set<String>]
        let names: (String) -> [String]
        /// Of those server days, what that machine counted while this one's Tokenmeter wasn't running (its
        /// logged requests then), by server and day: this machine missed it, so it adds to this machine's count.
        var missed: [String: [String: DayUsage]] = [:]
    }

    /// Every machine's days together. A server day two machines both count is counted once, and the fuller count
    /// stands: a Linux machine watching a Mac's server over the network only counts while it runs and can see,
    /// while the Mac running the server counts all of it.
    static func combined(own: [String: DayUsage], ownServers: [String: [String: DayUsage]], others: [Shared]) -> [String: DayUsage] {
        var days = own
        // This machine's server days that gave way to another machine's fuller count.
        var givenWay: Set<String> = []
        for other in others {
            for (day, usage) in other.history.days {
                var usage = usage
                for (server, taken) in other.twice where taken.contains(day) {
                    guard let counted = other.history.servers[server]?[day] else { continue }
                    let mine = other.names(server).first { ownServers[$0]?[day] != nil }
                    let missed = other.missed[server]?[day]
                    if let mine, let count = ownServers[mine]?[day], counted.total > count.total + (missed?.total ?? 0) {
                        if givenWay.insert(mine + "|" + day).inserted { days[day] = days[day]?.subtracting(count) }
                    } else {
                        usage = usage.subtracting(counted)
                        // What only that machine saw, while this one wasn't running, still counts.
                        if let missed { usage = usage.adding(missed) }
                    }
                }
                guard usage.total > 0 else { continue }
                days[day] = days[day]?.adding(usage) ?? usage
            }
        }
        return days
    }

    /// The tokens counted by day: this machine's, one other machine's, or everyone's with nothing counted twice.
    func usage(_ scope: MachineScope) -> UsageHistory {
        switch resolved(scope) {
        case .here: return UsageStore.shared.history
        case .machine(let address): return UsageHistory(days: histories[address]?.days ?? [:])
        case .all:
            let twice = countedTwice()
            let down = RoomRecorder.shared.downtime()
            let others = peers.compactMap { peer -> Shared? in
                guard let history = histories[peer.address] else { return nil }
                let host = peer.report?.host ?? history.host
                let taken = twice[peer.address] ?? [:]
                return Shared(history: history, twice: taken, names: { self.names(for: $0, on: peer, called: host) },
                              missed: Self.missed(history.rows, twice: taken, down: down))
            }
            return UsageHistory(days: Self.combined(own: UsageStore.shared.days, ownServers: UsageStore.shared.servers, others: others))
        }
    }

    /// Another machine's logged requests on the server days both machines count, made while this machine's
    /// Tokenmeter wasn't running (`RoomRecorder.downtime`), added up by server and day.
    static func missed(_ rows: [LoggedRequest], twice: [String: Set<String>], down: [DateInterval]) -> [String: [String: DayUsage]] {
        guard !twice.isEmpty, !down.isEmpty else { return [:] }
        var found: [String: [String: [LoggedRequest]]] = [:]
        for row in rows where RoomBackfill.covers(down, row.time) {
            let day = UsageStore.dayFormat.string(from: row.date)
            guard twice[row.server]?.contains(day) == true else { continue }
            found[row.server, default: [:]][day, default: []].append(row)
        }
        return found.mapValues { $0.mapValues { DayUsage(rows: $0) } }
    }

    /// The logged requests, the same way. Another machine's rows name their server as this machine knows it
    /// (its own "localhost" becomes its address), so one server reads the same from either machine. On a
    /// server day both count, this machine's rows stand, with the other's from while this one wasn't running.
    ///
    /// Only the requests that finished from `since` on (seconds since 1970; 0 for all that are kept): this
    /// machine's older ones are read from the database for the asking, so ask for no more than is shown.
    /// With `sessions`, the earlier rows of those sessions come too (see `XRaySource.span`).
    func requests(_ scope: MachineScope, since: Double, until: Double = .infinity, sessions: Set<String> = []) -> [LoggedRequest] {
        func late(_ rows: [LoggedRequest]) -> [LoggedRequest] {
            guard since > 0 || until < .infinity, let first = rows.first, let last = rows.last, first.time < since || last.time > until else { return rows }
            return rows.filter { ($0.time >= since && $0.time <= until) || ($0.time < since && $0.session.map(sessions.contains) == true) }
        }
        func mine() -> [LoggedRequest] {
            RequestLogStore.earlier(sessions: sessions, before: since) + RequestLogStore.shared.rows(since: since, until: until)
        }
        switch resolved(scope) {
        case .here: return mine()
        case .machine(let address): return renamed(late(histories[address]?.rows ?? []), from: address)
        case .all:
            var rows = mine()
            let twice = countedTwice()
            let down = RoomRecorder.shared.downtime()
            for peer in peers {
                guard let history = histories[peer.address] else { continue }
                guard let taken = twice[peer.address], !taken.isEmpty else {
                    rows += renamed(late(history.rows), from: peer.address)
                    continue
                }
                rows += renamed(late(history.rows).filter { row in
                    guard let days = taken[row.server] else { return true }
                    return !days.contains(UsageStore.dayFormat.string(from: row.date)) || RoomBackfill.covers(down, row.time)
                }, from: peer.address)
            }
            return rows
        }
    }

    /// Every server the machines in `scope` logged requests for, with its share of the log, over everything kept.
    func requestServers(_ scope: MachineScope) -> [String: RequestLogStore.ServerCount] {
        switch resolved(scope) {
        case .here: return RequestLogStore.shared.servers()
        case .machine(let address):
            var counts: [String: RequestLogStore.ServerCount] = [:]
            RequestServers.count(renamed(histories[address]?.rows ?? [], from: address), into: &counts)
            return counts
        case .all:
            var counts = RequestLogStore.shared.servers()
            for peer in peers { RequestServers.count(renamed(histories[peer.address]?.rows ?? [], from: peer.address), into: &counts) }
            return counts
        }
    }

    /// Another machine's rows with each server named the way this machine knows it: the name this machine
    /// counts the server under if it watches it too, else the machine's address with the server's port.
    private func renamed(_ rows: [LoggedRequest], from address: String) -> [LoggedRequest] {
        guard let peer = peers.first(where: { $0.address == address }) else { return rows }
        let host = peer.report?.host ?? histories[address]?.host ?? address
        let known = UsageStore.shared.servers
        var names: [String: String] = [:]
        return rows.map { row in
            var row = row
            if let name = names[row.server] {
                row.server = name
            } else {
                let choices = self.names(for: row.server, on: peer, called: host)
                let name = choices.first { known[$0] != nil } ?? choices.first ?? row.server
                names[row.server] = name
                row.server = name
            }
            return row
        }
    }

    /// What coding agents reported finishing, for the machines in `scope`: this machine's own and those of the
    /// machines that share their history, servers named as this machine knows them. A reply sent to a proxy
    /// port names the server behind the proxy, and one sent to a connected machine by any of its names names it
    /// the way that machine's own rows go by here, so the X-ray finds the engine's row for each agent call
    /// whichever machine the agent and the engine run on.
    ///
    /// Only what they reported from `since` on (0 for all that is kept), as with `requests`.
    /// With `whole`, everything the sessions seen in that stretch sent before it comes too, so a session that has
    /// run for days is not cut where the stretch begins.
    func agentReplies(_ scope: MachineScope, since: Double, until: Double = .infinity, whole: Bool = false) -> [SavedReply] {
        let resolved = resolved(scope)
        let shown = serverNamer()
        var found: [SavedReply] = []
        if resolved == .here || resolved == .all {
            let routes = ProxyStore.shared.routes
            var names: [String: String] = [:]
            var mine = AgentHistoryStore.shared.replies(since: since, until: until)
            if whole { mine = AgentHistoryStore.earlier(sessions: Set(mine.compactMap(\.session)), before: since) + mine }
            found = mine.map { reply in
                var reply = reply
                if let name = names[reply.server] {
                    reply.server = name
                } else {
                    var key = Self.throughProxy(reply.server, routes: routes)
                    if key != reply.server, let colon = key.lastIndex(of: ":"), let port = Int(key[key.index(after: colon)...]) {
                        key = UsageStore.serverKey(host: String(key[..<colon]), port: port)
                    }
                    let name = shown(key)
                    names[reply.server] = name
                    reply.server = name
                }
                return reply
            }
        }
        let addresses: [String]
        switch resolved {
        case .here: addresses = []
        case .machine(let address): addresses = [address]
        case .all: addresses = peers.map(\.address)
        }
        for address in addresses {
            guard let history = histories[address], let peer = peers.first(where: { $0.address == address }) else { continue }
            let host = peer.report?.host ?? history.host
            let known = UsageStore.shared.servers
            let routes = history.proxies ?? []
            var names: [String: String] = [:]
            let all = history.agents ?? []
            let wholeOnes = whole ? Set(all.filter { $0.time >= since && $0.time <= until }.compactMap(\.session)) : []
            for var reply in all where (reply.time >= since && reply.time <= until)
                || (reply.time < since && reply.session.map(wholeOnes.contains) == true) {
                if let name = names[reply.server] {
                    reply.server = name
                } else {
                    let choices = self.names(for: Self.throughProxy(reply.server, routes: routes), on: peer, called: host)
                    let name = shown(choices.first { known[$0] != nil } ?? choices.first ?? reply.server)
                    names[reply.server] = name
                    reply.server = name
                }
                // On that machine's clock; a proxy's session hashed as here, whatever version sent it.
                reply.seenOn = host
                if reply.via != nil, let session = reply.session { reply.session = MCPReports.sessionKey(session) }
                found.append(reply)
            }
        }
        return found.sorted { $0.time < $1.time }
    }

    /// The change notes of the machines in `scope` that share their history (this machine's own come from
    /// `MarkerStore`), with their servers named as this machine knows them and the machine's name on each.
    func markers(_ scope: MachineScope) -> [ChangeMarker] {
        let addresses: [String]
        switch resolved(scope) {
        case .here: return []
        case .machine(let address): addresses = [address]
        case .all: addresses = peers.map(\.address)
        }
        var found: [ChangeMarker] = []
        for address in addresses {
            guard let history = histories[address], let peer = peers.first(where: { $0.address == address }) else { continue }
            let host = peer.report?.host ?? history.host
            let known = UsageStore.shared.servers
            for var marker in history.markers ?? [] {
                if let server = marker.server {
                    let choices = names(for: server, on: peer, called: host)
                    marker.server = choices.first { known[$0] != nil } ?? choices.first ?? server
                }
                marker.machine = host
                found.append(marker)
            }
        }
        return found
    }

    /// The Tuning Lab runs of the machines in `scope` that share their history (this machine's own come from
    /// `TuningLab`), with their servers named as this machine knows them and the machine's name on each.
    func labRuns(_ scope: MachineScope) -> [LabRun] {
        let addresses: [String]
        switch resolved(scope) {
        case .here: return []
        case .machine(let address): addresses = [address]
        case .all: addresses = peers.map(\.address)
        }
        var found: [LabRun] = []
        for address in addresses {
            guard let history = histories[address], let peer = peers.first(where: { $0.address == address }) else { continue }
            let host = peer.report?.host ?? history.host
            let known = UsageStore.shared.servers
            for var run in history.lab ?? [] {
                let choices = names(for: run.server, on: peer, called: host)
                run.server = choices.first { known[$0] != nil } ?? choices.first ?? run.server
                run.machine = host
                found.append(run)
            }
        }
        return found
    }

    /// How long each server was busy, the same way. Another machine's servers are filed under its address and
    /// say whose they are.
    func activity(_ scope: MachineScope) -> [String: [String: ServerActivity]] {
        func marked(_ history: SharedHistory, _ address: String, into days: inout [String: [String: ServerActivity]]) {
            let name = peers.first { $0.address == address }?.report?.host ?? history.host
            for (day, entries) in history.activity {
                for (key, entry) in entries {
                    var entry = entry
                    entry.engine += " on \(name)"
                    days[day, default: [:]][address + "/" + key] = entry
                }
            }
        }
        switch resolved(scope) {
        case .here: return ActivityStore.shared.days
        case .machine(let address):
            var days: [String: [String: ServerActivity]] = [:]
            if let history = histories[address] { marked(history, address, into: &days) }
            return days
        case .all:
            var days = ActivityStore.shared.days
            for peer in peers {
                if let history = histories[peer.address] { marked(history, peer.address, into: &days) }
            }
            return days
        }
    }

    /// A server another machine reports, for a card on this machine's Monitor.
    struct RemoteCard: Identifiable, Equatable {
        let machine: String
        let machineName: String
        let server: StatusReport.Server
        var id: String { machine + "/" + server.id }
    }

    /// The servers of the machines that are answering, for the Monitor, leaving out any this machine watches
    /// itself, which already have a card.
    var remoteCards: [RemoteCard] {
        let own = Set(EngineMonitor.shared.servers.map { UsageStore.serverKey(host: $0.host, port: $0.port) })
        var seen = own
        var cards: [RemoteCard] = []
        for peer in peers where peer.isOnline {
            guard let report = peer.report else { continue }
            for server in report.servers {
                let key = "\(OMLX.isLoopback(server.host) ? "localhost" : server.host.lowercased()):\(server.port)"
                let names = names(for: key, on: peer, called: report.host)
                guard !names.contains(where: seen.contains) else { continue }
                cards.append(RemoteCard(machine: peer.address, machineName: report.host, server: server))
            }
            // A server two other machines both watch shows once, under the first.
            for server in report.servers {
                let key = "\(OMLX.isLoopback(server.host) ? "localhost" : server.host.lowercased()):\(server.port)"
                seen.formUnion(names(for: key, on: peer, called: report.host))
            }
        }
        return cards
    }
}
