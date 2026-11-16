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
        var rows = RequestLogStore.shared.rows
        if since > 0 { rows = rows.filter { $0.time > since } }
        if rows.count > rowLimit { rows.removeFirst(rows.count - rowLimit) }
        return SharedHistory(host: StatusReport.machineName, days: UsageStore.shared.days, servers: UsageStore.shared.servers,
                             activity: ActivityStore.shared.days, rows: rows,
                             gizmo: GizmoStore.shared.share)
    }

    /// Adds the route to the status endpoint. It refuses everyone until the setting is on.
    @MainActor static func register() {
        StatusEndpoint.shared.route("GET", path) { request in
            guard isShared else {
                return .text("This machine doesn't share its usage history. Switch on Share Usage History in its Tokenmeter settings.\n", code: 403)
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
        var hosts = [host, host + ".local"]
        if let address = Self.url(for: peer.address)?.host { hosts.insert(address, at: 0) }
        return hosts.map { UsageStore.serverKey(host: $0, port: port) }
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

    /// The tokens counted by day: this machine's, one other machine's, or everyone's with nothing counted twice.
    func usage(_ scope: MachineScope) -> UsageHistory {
        switch resolved(scope) {
        case .here: return UsageStore.shared.history
        case .machine(let address): return UsageHistory(days: histories[address]?.days ?? [:])
        case .all:
            var days = UsageStore.shared.days
            let twice = countedTwice()
            for peer in peers {
                guard let history = histories[peer.address] else { continue }
                for (day, usage) in history.days {
                    var usage = usage
                    for (server, taken) in twice[peer.address] ?? [:] where taken.contains(day) {
                        if let counted = history.servers[server]?[day] { usage = usage.subtracting(counted) }
                    }
                    guard usage.total > 0 else { continue }
                    days[day] = days[day]?.adding(usage) ?? usage
                }
            }
            return UsageHistory(days: days)
        }
    }

    /// The logged requests, the same way. Another machine's rows name their server as this machine knows it
    /// (its own "localhost" becomes its address), so one server reads the same from either machine.
    func requests(_ scope: MachineScope) -> [LoggedRequest] {
        switch resolved(scope) {
        case .here: return RequestLogStore.shared.rows
        case .machine(let address): return renamed(histories[address]?.rows ?? [], from: address)
        case .all:
            var rows = RequestLogStore.shared.rows
            let twice = countedTwice()
            for peer in peers {
                guard let history = histories[peer.address] else { continue }
                guard let taken = twice[peer.address], !taken.isEmpty else {
                    rows += renamed(history.rows, from: peer.address)
                    continue
                }
                rows += renamed(history.rows.filter { row in
                    guard let days = taken[row.server] else { return true }
                    return !days.contains(UsageStore.dayFormat.string(from: row.date))
                }, from: peer.address)
            }
            return rows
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
