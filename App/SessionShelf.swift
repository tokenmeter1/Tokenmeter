import Foundation

/// Sessions told once. Telling a session (its tasks, their receipts, traces and tool calls) is the costly part of
/// the Sessions page, the tool figures and the task comparison, and a session that ended hours ago tells the same
/// every time. So once a session has been quiet for `sealAge`, what those pages need of it (`XRaySource.Digest`)
/// is told one last time and kept in the database, each page's part where that page alone reads it; from then on only the last hours' sessions are read and told,
/// and the rest is added up from here.
///
/// There is a shelf for this machine's own sessions ("here") and one for the sessions of every machine that shares
/// its history together ("all"), which are not the same sessions: together, an agent on one machine is matched to
/// the engine on another. One other machine's sessions alone are not kept (they are all in memory anyway).
///
/// A shelf is told up to a moment, `told(to:)`: every session last busy before it is on the shelf. For "all" that
/// moment waits for the machines that share their history, a day at most, so what a machine sends a little late
/// is still told with the session. What a machine sends more than a day late is not added to sessions kept here.
enum SessionShelf {
    /// A session quiet this long has ended: longer than a sitting's break, after which it would be a new session.
    static let sealAge: TimeInterval = 4 * 3600
    /// How much is told in one go.
    static let chunk: TimeInterval = 2 * 86_400
    /// Not worth telling up to a later moment for less than this.
    static let step: TimeInterval = 1800
    /// A machine not heard from for this long is no longer waited for.
    static let patience: TimeInterval = 86_400

    /// The shelf for `scope`, or nil where sessions aren't kept: no database (the app showing the service's
    /// figures), or one other machine's sessions.
    @MainActor static func name(_ scope: MachineScope) -> String? {
        guard let database = Database.shared, !database.readOnly else { return nil }
        let fleet = FleetStore.shared
        switch fleet.resolved(scope) {
        case .machine: return nil
        case .here: return "here"
        // With no other machine's history, every machine's sessions are this machine's.
        case .all: return fleet.histories.isEmpty ? "here" : "all"
        }
    }

    /// The moment a shelf may be told up to now.
    @MainActor static func target(_ shelf: String, now: Date = Date()) -> Double {
        var target = now.timeIntervalSince1970 - sealAge
        guard shelf == "all" else { return target }
        let fleet = FleetStore.shared
        for (address, at) in fleet.historyAt where fleet.histories[address] != nil && now.timeIntervalSince(at) < patience {
            // What that machine had sent by then, less a little for a request still under way.
            target = min(target, at.timeIntervalSince1970 - 600)
        }
        return target
    }

    private static func note(_ shelf: String) -> String { "sessions told to|" + shelf }

    /// The moment the shelf is told up to; nil for one never told.
    static func told(to shelf: String) -> Double? {
        Database.shared?.note(note(shelf)).flatMap(Double.init)
    }

    /// Puts sessions on the shelf and moves its moment on, together or not at all.
    static func keep(_ digests: [XRaySource.Digest], on shelf: String, through: Double) {
        guard let database = Database.shared else { return }
        let encoder = JSONEncoder()
        database.writeNow { connection in
            try? connection.transaction {
                for digest in digests {
                    guard let body = try? encoder.encode(digest.session) else { continue }
                    let summaries = digest.summaries.isEmpty ? nil : try? encoder.encode(digest.summaries)
                    try connection.run("INSERT INTO sessions (shelf, id, last, source, body, summaries) VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT (shelf, id) DO UPDATE SET last = excluded.last, source = excluded.source, body = excluded.body, summaries = excluded.summaries") {
                        $0.bind(1, shelf)
                        $0.bind(2, digest.session.id)
                        $0.bind(3, digest.session.end.timeIntervalSince1970)
                        $0.bind(4, digest.session.source)
                        $0.bind(5, body)
                        $0.bind(6, summaries)
                    }
                    try connection.run("DELETE FROM session_tools WHERE shelf = ? AND ss = ?") {
                        $0.bind(1, shelf)
                        $0.bind(2, digest.session.id)
                    }
                    guard let tools = digest.tools else { continue }
                    // (Filed under the session's own last moment, as its row above is.)
                    for var row in ToolCallTable.rows(tools, shelf: shelf, id: digest.session.id) {
                        row.end = digest.session.end.timeIntervalSince1970
                        try ToolCallTable.table.add(row, to: connection)
                    }
                }
                try connection.run("INSERT INTO notes (name, value) VALUES (?, ?) ON CONFLICT (name) DO UPDATE SET value = excluded.value") {
                    $0.bind(1, note(shelf))
                    $0.bind(2, String(through))
                }
            }
        }
    }

    /// The shelf's sessions last busy from `since` on, oldest first, as the Sessions list shows them.
    static func sessions(on shelf: String, since: Double, agentsOnly: Bool) -> [XRay.Session] {
        guard let database = Database.shared else { return [] }
        let decoder = JSONDecoder()
        let bodies = database.read {
            $0.all("SELECT body FROM sessions WHERE shelf = ? AND last >= ?\(agentsOnly ? " AND source = 'agent'" : "") ORDER BY last", {
                $0.bind(1, shelf)
                $0.bind(2, since)
            }) { $0.data(0) }
        }
        return bodies.compactMap { try? decoder.decode(XRay.Session.self, from: $0) }
    }

    /// Their tasks as the task comparison needs them, by session.
    static func summaries(on shelf: String, since: Double) -> [(id: String, summaries: [TaskCompare.Summary])] {
        guard let database = Database.shared else { return [] }
        let decoder = JSONDecoder()
        let bodies = database.read {
            $0.all("SELECT id, summaries FROM sessions WHERE shelf = ? AND last >= ? AND summaries IS NOT NULL ORDER BY last", {
                $0.bind(1, shelf)
                $0.bind(2, since)
            }) { ($0.text(0), $0.data(1)) }
        }
        return bodies.compactMap { id, body in (try? decoder.decode([TaskCompare.Summary].self, from: body)).map { (id, $0) } }
    }

    /// Their tool calls, by session.
    static func tools(on shelf: String, since: Double) -> [(id: String, tools: ToolStats.SessionTools)] {
        guard let database = Database.shared else { return [] }
        let rows = database.read {
            ToolCallTable.table.rows($0, "WHERE shelf = ? AND se >= ? ORDER BY se, ss, id") {
                $0.bind(1, shelf)
                $0.bind(2, since)
            }
        }
        return ToolCallTable.sessions(rows)
    }

    /// Drops what is older than the replies it was told from are kept.
    static func prune(now: Date = Date()) {
        let earliest = now.timeIntervalSince1970 - Double(AgentHistoryStore.keepDays) * 86_400
        Database.shared?.write {
            try? $0.run("DELETE FROM sessions WHERE last < ?") { $0.bind(1, earliest) }
            try? $0.run("DELETE FROM session_tools WHERE se < ?") { $0.bind(1, earliest) }
        }
    }
}
