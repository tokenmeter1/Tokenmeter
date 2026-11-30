import Foundation

/// The Performance page's running totals. Counting a month of requests takes a second or more, and the page asks
/// again every few seconds while it is open; but the requests of an hour ago no longer change. So the settled part
/// of each stretch shown (a range, of every server or one, on these machines) is counted once and kept, and each
/// answer adds only the last hour's requests to it. Every ten minutes the kept part takes in what has settled
/// since.
///
/// The kept part is counted afresh each day (the ranges begin with a day), and whenever requests arrive that
/// finished long ago: an engine listing old requests, another machine sending the hours it was out of reach.
@MainActor
enum PerformanceTally {
    /// A request this old is no longer joined to a proxy's or an agent's timing, and has been saved.
    nonisolated static let settle: TimeInterval = 3600
    private static let step: TimeInterval = 600

    private struct Kept {
        var tally = RequestAnalysis.Tally()
        /// Counted from the stretch's start up to (not including) this moment.
        var edge: Double
        var late: Int
        /// Each other machine's requests from before `edge`, as many as there were when they were counted.
        var others: [String: Int]
        var used: Date
    }

    private static var kept: [String: Kept] = [:]

    private static func key(_ range: UsageRange, _ scope: MachineScope, _ server: String?, _ now: Date) -> String {
        "\(scope)|\(server ?? "")|\(range.rawValue)|\(UsageStore.dayFormat.string(from: now))"
    }

    private static func others(_ scope: MachineScope, before edge: Double) -> [String: Int] {
        let fleet = FleetStore.shared
        var counts: [String: Int] = [:]
        switch fleet.resolved(scope) {
        case .here: break
        case .machine(let address): counts[address] = fleet.histories[address]?.rows.lazy.filter { $0.time < edge }.count ?? 0
        case .all: for (address, history) in fleet.histories { counts[address] = history.rows.lazy.filter { $0.time < edge }.count }
        }
        return counts
    }

    private static func holds(_ entry: Kept, _ scope: MachineScope) -> Bool {
        entry.late == RequestLogStore.shared.late && entry.others == others(scope, before: entry.edge)
    }

    /// Whether the next answer for this stretch needs none of the requests from before its settled part: nothing
    /// old has to be read for it.
    static func ready(range: UsageRange, scope: MachineScope, server: String?, now: Date = Date()) -> Bool {
        guard let entry = kept[key(range, scope, server, now)] else { return false }
        return holds(entry, scope)
    }

    /// The requests of `range` counted, with `activity` narrowed to `server`'s where one is asked for.
    static func analysis(range: UsageRange, scope: MachineScope, server: String?, activity: [String: [String: ServerActivity]],
                         now: Date = Date()) -> RequestAnalysis {
        let fleet = FleetStore.shared
        let key = key(range, scope, server, now)
        let since = range.start(now: now)
        // While the saved requests are still being read, what is there is counted and nothing kept of it.
        guard !HistoryMove.pending else {
            let rows = fleet.requests(scope, since: since?.timeIntervalSince1970 ?? 0)
            let picked = server.map { RequestServers.only($0, rows: rows, activity: activity) } ?? (rows: rows, activity: activity)
            return RequestAnalysis(rows: picked.rows, activity: picked.activity, since: since)
        }
        let start = since?.timeIntervalSince1970 ?? 0
        kept = kept.filter { $0.key == key || now.timeIntervalSince($0.value.used) < 900 }
        var entry = kept[key].flatMap { holds($0, scope) ? $0 : nil }
            ?? Kept(edge: start, late: RequestLogStore.shared.late, others: [:], used: now)
        let edge = ((now.timeIntervalSince1970 - settle) / step).rounded(.down) * step
        if edge > entry.edge {
            for row in fleet.requests(scope, since: entry.edge, until: edge)
            where row.time >= entry.edge && row.time < edge && (server == nil || row.server == server) {
                entry.tally.add(row)
            }
            entry.edge = edge
        }
        entry.others = others(scope, before: entry.edge)
        entry.used = now
        kept[key] = entry

        var tally = entry.tally
        for row in fleet.requests(scope, since: entry.edge) where row.time >= entry.edge && (server == nil || row.server == server) {
            tally.add(row)
        }
        var activity = activity
        if let server {
            // As `RequestServers.only`: the busy time of the servers on its port that served its models.
            let port = server.split(separator: ":").last.flatMap { Int($0) }
            activity = activity.compactMapValues { entries in
                let matching = entries.filter { $0.value.port == port && tally.byModel[$0.value.model] != nil }
                return matching.isEmpty ? nil : matching
            }
        }
        return RequestAnalysis(tally: tally, activity: activity, since: since)
    }

    #if TESTING
    static func forgetForTesting() { kept = [:] }
    #endif
}
