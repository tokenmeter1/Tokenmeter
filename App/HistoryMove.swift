import Foundation

/// The move of the history files into the database (`Database`), on the first start of a version that keeps a
/// file's rows there. Each file goes in whole or not at all (one transaction, with the note that it was taken),
/// and is then moved, not deleted, to the `before-sqlite` folder beside the database: a safety net for a move that
/// went wrong, never read again. A file that can't be read stays where it is, is named in Settings and the log,
/// and is tried again at the next start; the others carry on.
///
/// There is no way back: once a machine's history is in the database, earlier versions are not supported on it.
enum HistoryMove {
    /// One file and how its rows go in: the lines it had, the rows kept of them.
    struct Step {
        let file: String
        let take: (Data, Database.Connection, Date) throws -> (lines: Int, kept: Int)
    }

    static let steps: [Step] = [
        Step(file: "requests.jsonl") { data, connection, now in
            let (rows, lines) = RequestLogStore.decode(data, now: now)
            guard lines == 0 || !rows.isEmpty || unreadable(data) == false else { throw Database.Problem.failed("none of its \(lines) lines could be read") }
            for row in rows { try RequestTable.table.add(row, to: connection) }
            return (lines, rows.count)
        },
        Step(file: "agent-replies.jsonl") { data, connection, now in
            let (replies, lines) = AgentHistoryStore.decode(data, now: now)
            guard lines == 0 || !replies.isEmpty || unreadable(data) == false else { throw Database.Problem.failed("none of its \(lines) lines could be read") }
            for reply in replies { try ReplyTable.table.add(reply, to: connection) }
            return (lines, replies.count)
        },
    ]

    /// Whether a file with lines has not one that is JSON (as against lines that are only too old to keep).
    private static func unreadable(_ data: Data) -> Bool {
        for line in data.split(separator: UInt8(ascii: "\n")).prefix(200) where (try? JSONSerialization.jsonObject(with: Data(line))) != nil {
            return false
        }
        return true
    }

    struct State {
        var begun = false
        /// Files being moved now; empty before and after.
        var moving: [String] = []
        /// Files that couldn't be read, and why.
        var problems: [String: String] = [:]
    }

    private static let state = Locked(State())

    /// True while old files are being read into the database: the pages say "Reading history" meanwhile.
    static var reading: Bool { state.with { !$0.moving.isEmpty } }
    /// True until the history is there to be shown: the old files moved in, and the saved rows read.
    @MainActor static var pending: Bool { reading || !RequestLogStore.shared.loaded || !AgentHistoryStore.shared.loaded }
    /// The files that couldn't be moved at this start, and why, for Settings.
    static var problems: [String: String] { state.with { $0.problems } }

    /// Whether a file still waits to be taken: it is there, and the database doesn't have it yet.
    static func waiting(_ file: String, in database: Database) -> Bool {
        guard FileManager.default.fileExists(atPath: database.folder.appendingPathComponent(file).path) else { return false }
        return database.read { $0.number("SELECT COUNT(*) FROM files_taken WHERE name = ?") { $0.bind(1, file) } } == 0
    }

    /// Starts the move, once, behind whatever the database is writing. Returns at once.
    static func begin() {
        guard let database = Database.shared, !database.readOnly else { return }
        let first = state.with { state -> Bool in
            defer { state.begun = true }
            return !state.begun
        }
        guard first else { return }
        let due = steps.filter { waiting($0.file, in: database) }
        guard !due.isEmpty else { return }
        state.with { $0.moving = due.map(\.file) }
        for step in due {
            database.write { connection in
                move(step, in: database, connection)
                state.with { $0.moving.removeAll { $0 == step.file } }
            }
        }
    }

    /// Moves one file now (on the database's writing line). Returns whether it went in.
    @discardableResult
    static func move(_ step: Step, in database: Database, _ connection: Database.Connection, now: Date = Date()) -> Bool {
        let url = database.folder.appendingPathComponent(step.file)
        let started = Date()
        do {
            let data = try Data(contentsOf: url)
            var counted = (lines: 0, kept: 0)
            try connection.transaction {
                counted = try step.take(data, connection, now)
                try connection.run("INSERT INTO files_taken (name, taken, lines, kept) VALUES (?, ?, ?, ?)") {
                    $0.bind(1, step.file)
                    $0.bind(2, now.timeIntervalSince1970)
                    $0.bind(3, counted.lines)
                    $0.bind(4, counted.kept)
                }
            }
            // In the database now; the file is set aside. If that fails it stays, and is never read again.
            let folder = database.folder.appendingPathComponent(Database.backupFolder)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let aside = folder.appendingPathComponent(step.file)
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: url, to: aside)
            let took = String(format: "%.1f", Date().timeIntervalSince(started))
            print("History: \(step.file) is in the database now (\(counted.kept) of its \(counted.lines) lines kept, \(took) s); the file is in \(Database.backupFolder)/.")
            return true
        } catch {
            let why = "\(error)"
            state.with { $0.problems[step.file] = why }
            print("History: \(step.file) couldn't be moved into the database and stays where it is (\(why)). It is tried again at the next start.")
            return false
        }
    }

    /// The set-aside files and their size in bytes, for Settings.
    static func aside(in database: Database) -> (files: [String], bytes: Int) {
        let folder = database.folder.appendingPathComponent(Database.backupFolder)
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        let bytes = names.reduce(0) { total, name in
            total + (((try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(name).path))?[.size] as? NSNumber)?.intValue ?? 0)
        }
        return (names, bytes)
    }

    /// Removes the set-aside files, once you are satisfied the move went well.
    static func removeAside(in database: Database) {
        try? FileManager.default.removeItem(at: database.folder.appendingPathComponent(Database.backupFolder))
    }

    #if TESTING
    static func resetForTesting() { state.with { $0 = State() } }
    #endif
}
