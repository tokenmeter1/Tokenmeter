#if canImport(SQLite3)
import SQLite3
#elseif canImport(CSQLite)
import CSQLite
#endif
import Foundation

/// The one file the service keeps its history in: `tokenmeter.db`, a SQLite database in the folder the JSON files
/// were in before 0.9.0. Only the service writes it. (The Mac app, which shows the service's figures, reads the
/// saved rows from it once when it opens, read-only, as it read the files before.)
///
/// Writes go through one connection on a queue of their own (`write`), so the main line never waits for the
/// disk. Reads have two connections of their own, one for the main line and one for everything else, so a long
/// read for a page never holds up a short one, and neither holds up a write (the database is in WAL mode).
///
/// A database written by a later version is never opened: `open` throws `Problem.newer`, the service says so and
/// stops, and nothing is changed. Going back to an earlier version on a machine that has moved its history into
/// the database is not supported.
final class Database: @unchecked Sendable {
    /// The layout this version writes (`PRAGMA user_version`). A later layout adds to `layouts`.
    static let layout: Int32 = 1
    static let fileName = "tokenmeter.db"
    /// Where the files the database has taken are kept, beside it: a safety net, never read again.
    static let backupFolder = "before-sqlite"

    enum Problem: Error, CustomStringConvertible {
        /// The file was written by a later version of Tokenmeter.
        case newer(found: Int, known: Int)
        case failed(String)

        var description: String {
            switch self {
            case .newer(let found, let known):
                return "The history database was written by a later version of Tokenmeter (its layout is \(found); this version knows \(known)). "
                    + "Going back to an earlier version is not supported once the history has moved into the database. Install the later version again; nothing was changed."
            case .failed(let why): return why
            }
        }
    }

    /// The service's database, once `start` opened it; nil in the app showing the service's figures before it
    /// looked, and when the file couldn't be opened (the reason is in `trouble`).
    nonisolated(unsafe) private(set) static var shared: Database?
    /// Why there is no database, for Settings and the log.
    nonisolated(unsafe) private(set) static var trouble: String?
    private static let opening = NSLock()

    /// Opens the database in `folder` (creating it), once. Throws `Problem.newer` for a later version's file.
    @discardableResult
    static func start(in folder: URL = AppPaths.support, readOnly: Bool = false) throws -> Database {
        opening.lock()
        defer { opening.unlock() }
        if let shared { return shared }
        do {
            let database = try Database(folder: folder, readOnly: readOnly)
            shared = database
            trouble = nil
            return database
        } catch {
            trouble = "\(error)"
            throw error
        }
    }

    #if TESTING
    /// A database of its own for a check, in a folder of its own.
    static func forTesting(_ folder: URL) throws -> Database { try Database(folder: folder, readOnly: false) }
    static func replaceForTesting(_ database: Database?) { shared = database }
    #endif

    let folder: URL
    let readOnly: Bool
    var url: URL { folder.appendingPathComponent(Self.fileName) }
    private let writer: Connection
    private let reader: Connection
    private let mainReader: Connection
    /// Writes happen here, one at a time, in the order they were asked for.
    private let queue = DispatchQueue(label: "tokenmeter.database", qos: .utility)
    private static let onQueue = DispatchSpecificKey<Bool>()

    private init(folder: URL, readOnly: Bool) throws {
        self.folder = folder
        self.readOnly = readOnly
        let path = folder.appendingPathComponent(Self.fileName).path
        if readOnly {
            guard FileManager.default.fileExists(atPath: path) else { throw Problem.failed("There is no history database yet.") }
        } else {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let writer = try Connection(path: path, readOnly: readOnly)
        self.writer = writer
        let found = Int(writer.number("PRAGMA user_version"))
        guard found <= Int(Self.layout) else { throw Problem.newer(found: found, known: Int(Self.layout)) }
        if !readOnly {
            // WAL: readers and the writer don't wait for each other. NORMAL: a power cut can lose the last
            // moments' rows, never the file.
            try writer.exec("PRAGMA journal_mode = WAL")
            try writer.exec("PRAGMA synchronous = NORMAL")
            try writer.transaction {
                for step in Int(found)..<Int(Self.layout) { for sql in Self.layouts[step] { try writer.exec(sql) } }
                try writer.exec("PRAGMA user_version = \(Self.layout)")
                // The version that laid the file out as it is: no earlier one can read it (`holdsBack`).
                if found < Int(Self.layout) {
                    try writer.run("INSERT INTO notes (name, value) VALUES ('laid out by', ?) ON CONFLICT (name) DO UPDATE SET value = excluded.value") {
                        $0.bind(1, StatusReport.appVersion)
                    }
                }
            }
        }
        reader = try Connection(path: path, readOnly: true)
        mainReader = try Connection(path: path, readOnly: true)
        queue.setSpecific(key: Self.onQueue, value: true)
    }

    /// What each layout adds to the one before it, in order: `layouts[0]` makes layout 1 from an empty file.
    private static let layouts: [[String]] = [
        [
            // The JSON files taken so far (see `HistoryMove`), so none is read in twice.
            "CREATE TABLE files_taken (name TEXT PRIMARY KEY, taken REAL NOT NULL, lines INTEGER NOT NULL, kept INTEGER NOT NULL)",
            // Small things kept by name: the time the sessions are told up to, and the like.
            "CREATE TABLE notes (name TEXT PRIMARY KEY, value TEXT NOT NULL)",
            RequestTable.table.create,
            "CREATE INDEX requests_t ON requests (t)",
            "CREATE INDEX requests_ss ON requests (ss, t) WHERE ss IS NOT NULL",
            ReplyTable.table.create,
            "CREATE INDEX replies_t ON replies (t)",
            "CREATE INDEX replies_ss ON replies (ss, t) WHERE ss IS NOT NULL",
            // Sessions told once they ended (`SessionShelf`): the session as the Sessions list shows it and its tasks
            // as the task comparison needs them, each as JSON, read only by the page that asks for it.
            "CREATE TABLE sessions (shelf TEXT NOT NULL, id TEXT NOT NULL, last REAL NOT NULL, source TEXT NOT NULL, body BLOB NOT NULL, summaries BLOB, PRIMARY KEY (shelf, id))",
            "CREATE INDEX sessions_last ON sessions (shelf, last)",
            // And their tool calls, a row each, which the tool figures add up.
            ToolCallTable.table.create,
            "CREATE INDEX session_tools_last ON session_tools (shelf, se)",
            "CREATE INDEX session_tools_id ON session_tools (shelf, ss)",
        ],
    ]

    // MARK: Reading and writing

    /// A write, in its turn, without waiting for it.
    func write(_ work: @escaping (Connection) -> Void) {
        guard !readOnly else { return }
        queue.async { [writer] in work(writer) }
    }

    /// A write, waited for (a migration step, the last rows before the service stops). The answer is `work`'s.
    @discardableResult
    func writeNow<T>(_ work: (Connection) throws -> T) rethrows -> T {
        if DispatchQueue.getSpecific(key: Self.onQueue) == true { return try work(writer) }
        return try queue.sync { try work(writer) }
    }

    /// Runs after every write asked for so far.
    func afterWrites(_ work: @escaping () -> Void) { queue.async(execute: work) }

    /// A read, on the caller's line: the main line has a connection of its own.
    func read<T>(_ work: (Connection) throws -> T) rethrows -> T {
        if DispatchQueue.getSpecific(key: Self.onQueue) == true { return try work(writer) }
        // (`Thread.isMainThread` can't be asked: on Linux it is false inside the main actor's own work.)
        let connection = HistoryWork.here ? reader : mainReader
        connection.lock.lock()
        defer { connection.lock.unlock() }
        return try work(connection)
    }

    /// A note kept by name.
    func note(_ name: String) -> String? {
        read { $0.first("SELECT value FROM notes WHERE name = ?", { $0.bind(1, name) }) { $0.text(0) } }
    }

    /// Whether the history can't be read by `version`, an earlier version someone would go back to: the file was
    /// laid out by a later one. (Before 0.9.0 there was no database, and the history files it was made from are
    /// set aside and no longer written.)
    static func holdsBack(_ version: String) -> Bool {
        guard let since = shared?.note("laid out by") else { return false }
        return MacService.newer(since, than: version)
    }

    func setNote(_ name: String, _ value: String) {
        write { try? $0.run("INSERT INTO notes (name, value) VALUES (?, ?) ON CONFLICT (name) DO UPDATE SET value = excluded.value") {
            $0.bind(1, name)
            $0.bind(2, value)
        } }
    }

    /// The file's size on disk with its write-ahead log, in bytes.
    var bytes: Int {
        [url.path, url.path + "-wal"].reduce(0) { total, path in
            total + (((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.intValue ?? 0)
        }
    }

    // MARK: A connection

    /// One open handle on the file, with its statements kept ready. Used by one line at a time (`lock`, or the
    /// writer's queue).
    final class Connection {
        fileprivate let lock = NSLock()
        private var handle: OpaquePointer?
        private var ready: [String: OpaquePointer] = [:]

        fileprivate init(path: String, readOnly: Bool) throws {
            let flags = (readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE) | SQLITE_OPEN_FULLMUTEX
            guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK else {
                let why = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "out of memory"
                sqlite3_close(handle)
                throw Problem.failed("The history database couldn't be opened (\(path)): \(why)")
            }
            // Another process (the app reading while the service writes) is waited for, a few seconds at most.
            sqlite3_busy_timeout(handle, 5000)
        }

        deinit {
            for statement in ready.values { sqlite3_finalize(statement) }
            sqlite3_close(handle)
        }

        private var message: String { handle.map { String(cString: sqlite3_errmsg($0)) } ?? "closed" }

        func exec(_ sql: String) throws {
            guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw Problem.failed("\(message) (\(sql.prefix(80)))") }
        }

        private func statement(_ sql: String) throws -> Statement {
            if let kept = ready[sql] {
                sqlite3_reset(kept)
                sqlite3_clear_bindings(kept)
                return Statement(kept)
            }
            var made: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &made, nil) == SQLITE_OK, let made else {
                throw Problem.failed("\(message) (\(sql.prefix(80)))")
            }
            if ready.count > 64 {
                for statement in ready.values { sqlite3_finalize(statement) }
                ready = [:]
            }
            ready[sql] = made
            return Statement(made)
        }

        /// A statement that answers no rows.
        func run(_ sql: String, _ bind: (Statement) -> Void = { _ in }) throws {
            let statement = try statement(sql)
            bind(statement)
            let code = sqlite3_step(statement.pointer)
            sqlite3_reset(statement.pointer)
            guard code == SQLITE_DONE || code == SQLITE_ROW else { throw Problem.failed("\(message) (\(sql.prefix(80)))") }
        }

        /// Every row a query answers, in order. A query that can't be made answers none.
        func each(_ sql: String, _ bind: (Statement) -> Void = { _ in }, _ row: (Statement) -> Void) {
            guard let statement = try? statement(sql) else { return }
            bind(statement)
            while sqlite3_step(statement.pointer) == SQLITE_ROW { row(statement) }
            sqlite3_reset(statement.pointer)
        }

        func all<T>(_ sql: String, _ bind: (Statement) -> Void = { _ in }, _ row: (Statement) -> T) -> [T] {
            var found: [T] = []
            each(sql, bind) { found.append(row($0)) }
            return found
        }

        func first<T>(_ sql: String, _ bind: (Statement) -> Void = { _ in }, _ row: (Statement) -> T?) -> T? {
            guard let statement = try? statement(sql) else { return nil }
            bind(statement)
            defer { sqlite3_reset(statement.pointer) }
            return sqlite3_step(statement.pointer) == SQLITE_ROW ? row(statement) : nil
        }

        /// The one number a query answers (a count, a pragma); 0 when it answers nothing.
        func number(_ sql: String, _ bind: (Statement) -> Void = { _ in }) -> Int64 {
            first(sql, bind) { $0.int(0) } ?? 0
        }

        /// All of `work` or none of it.
        func transaction(_ work: () throws -> Void) throws {
            try exec("BEGIN IMMEDIATE")
            do {
                try work()
                try exec("COMMIT")
            } catch {
                try? exec("ROLLBACK")
                throw error
            }
        }

        /// Rows changed by the last statement.
        var changed: Int { Int(sqlite3_changes(handle)) }
    }

    /// A statement being filled in or read. Places count from 1 when binding and from 0 when reading, as SQLite's do.
    struct Statement {
        let pointer: OpaquePointer
        fileprivate init(_ pointer: OpaquePointer) { self.pointer = pointer }

        private static let copied = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

        func bind(_ place: Int32, _ value: Int) { sqlite3_bind_int64(pointer, place, Int64(value)) }
        func bind(_ place: Int32, _ value: Double) { sqlite3_bind_double(pointer, place, value) }
        func bind(_ place: Int32, _ value: String) { sqlite3_bind_text(pointer, place, value, -1, Self.copied) }
        func bind(_ place: Int32, _ value: Bool) { sqlite3_bind_int64(pointer, place, value ? 1 : 0) }
        func bind(_ place: Int32, _ value: Data) {
            value.withUnsafeBytes { _ = sqlite3_bind_blob(pointer, place, $0.baseAddress, Int32($0.count), Self.copied) }
        }
        func bind(_ place: Int32, _ value: Int?) { if let value { bind(place, value) } else { sqlite3_bind_null(pointer, place) } }
        func bind(_ place: Int32, _ value: Double?) { if let value { bind(place, value) } else { sqlite3_bind_null(pointer, place) } }
        func bind(_ place: Int32, _ value: String?) { if let value { bind(place, value) } else { sqlite3_bind_null(pointer, place) } }
        func bind(_ place: Int32, _ value: Data?) { if let value { bind(place, value) } else { sqlite3_bind_null(pointer, place) } }
        func bind(_ place: Int32, _ value: Bool?) { if let value { bind(place, value) } else { sqlite3_bind_null(pointer, place) } }

        func isNull(_ column: Int32) -> Bool { sqlite3_column_type(pointer, column) == SQLITE_NULL }
        func int(_ column: Int32) -> Int64 { sqlite3_column_int64(pointer, column) }
        func double(_ column: Int32) -> Double { sqlite3_column_double(pointer, column) }
        /// How many columns a row has, a column's name, and what kind of value this row holds there.
        var columns: Int32 { sqlite3_column_count(pointer) }
        func name(_ column: Int32) -> String { sqlite3_column_name(pointer, column).map { String(cString: $0) } ?? "" }
        enum Kind { case whole, real, text }
        func kind(_ column: Int32) -> Kind {
            switch sqlite3_column_type(pointer, column) {
            case SQLITE_INTEGER: return .whole
            case SQLITE_FLOAT: return .real
            default: return .text
            }
        }
        func text(_ column: Int32) -> String { sqlite3_column_text(pointer, column).map { String(cString: $0) } ?? "" }
        func data(_ column: Int32) -> Data {
            guard let bytes = sqlite3_column_blob(pointer, column) else { return Data() }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(pointer, column)))
        }
    }
}

// MARK: - Tables of rows

/// A table that holds one kind of row, a column for each of its figures, so a stretch of them is read without
/// parsing JSON (many times quicker, which is what makes asking the database for a month affordable).
struct RowTable<Row> {
    struct Column {
        let name: String
        let type: String
        let bind: (Row, Database.Statement, Int32) -> Void
        let read: (inout Row, Database.Statement, Int32, inout [String: String]) -> Void
    }

    let name: String
    let columns: [Column]
    let empty: () -> Row

    var create: String {
        "CREATE TABLE \(name) (id INTEGER PRIMARY KEY, " + columns.map { "\($0.name) \($0.type)" }.joined(separator: ", ") + ")"
    }
    var names: String { columns.map(\.name).joined(separator: ", ") }
    var insert: String {
        "INSERT INTO \(name) (\(names)) VALUES (" + columns.map { _ in "?" }.joined(separator: ", ") + ")"
    }

    func add(_ row: Row, to connection: Database.Connection) throws {
        try connection.run(insert) { statement in
            for (index, column) in columns.enumerated() { column.bind(row, statement, Int32(index + 1)) }
        }
    }

    /// The rows a `WHERE … ORDER BY …` picks. Names said over and over (a server, a model, an agent) are one
    /// string in memory, however many rows say them.
    func rows(_ connection: Database.Connection, _ tail: String, _ bind: (Database.Statement) -> Void = { _ in }) -> [Row] {
        var found: [Row] = []
        var names: [String: String] = [:]
        connection.each("SELECT \(self.names) FROM \(name) \(tail)", bind) { statement in
            var row = empty()
            for (index, column) in columns.enumerated() { column.read(&row, statement, Int32(index), &names) }
            found.append(row)
        }
        return found
    }
}

extension RowTable.Column {
    static func int(_ name: String, _ path: WritableKeyPath<Row, Int>) -> Self {
        .init(name: name, type: "INTEGER NOT NULL", bind: { $1.bind($2, $0[keyPath: path]) }, read: { row, s, i, _ in row[keyPath: path] = Int(s.int(i)) })
    }
    static func int(_ name: String, _ path: WritableKeyPath<Row, Int?>) -> Self {
        .init(name: name, type: "INTEGER", bind: { $1.bind($2, $0[keyPath: path]) }, read: { row, s, i, _ in row[keyPath: path] = s.isNull(i) ? nil : Int(s.int(i)) })
    }
    static func real(_ name: String, _ path: WritableKeyPath<Row, Double>) -> Self {
        .init(name: name, type: "REAL NOT NULL", bind: { $1.bind($2, $0[keyPath: path].isFinite ? $0[keyPath: path] : 0) }, read: { row, s, i, _ in row[keyPath: path] = s.double(i) })
    }
    static func real(_ name: String, _ path: WritableKeyPath<Row, Double?>) -> Self {
        .init(name: name, type: "REAL", bind: { row, s, i in
            // SQLite keeps a NaN as NULL anyway; an infinite figure is no figure either.
            let value = row[keyPath: path].flatMap { $0.isFinite ? $0 : nil }
            s.bind(i, value)
        }, read: { row, s, i, _ in row[keyPath: path] = s.isNull(i) ? nil : s.double(i) })
    }
    static func flag(_ name: String, _ path: WritableKeyPath<Row, Bool>) -> Self {
        .init(name: name, type: "INTEGER NOT NULL", bind: { $1.bind($2, $0[keyPath: path]) }, read: { row, s, i, _ in row[keyPath: path] = s.int(i) != 0 })
    }
    static func flag(_ name: String, _ path: WritableKeyPath<Row, Bool?>) -> Self {
        .init(name: name, type: "INTEGER", bind: { $1.bind($2, $0[keyPath: path]) }, read: { row, s, i, _ in row[keyPath: path] = s.isNull(i) ? nil : s.int(i) != 0 })
    }
    /// Text read as it is (a session, a call's id: mostly different from row to row).
    static func text(_ name: String, _ path: WritableKeyPath<Row, String>) -> Self {
        .init(name: name, type: "TEXT NOT NULL", bind: { $1.bind($2, $0[keyPath: path]) }, read: { row, s, i, _ in row[keyPath: path] = s.text(i) })
    }
    static func text(_ name: String, _ path: WritableKeyPath<Row, String?>) -> Self {
        .init(name: name, type: "TEXT", bind: { $1.bind($2, $0[keyPath: path]) }, read: { row, s, i, _ in row[keyPath: path] = s.isNull(i) ? nil : s.text(i) })
    }
    /// Text that many rows share (a server, a model, an agent): read as one string for all of them.
    static func name(_ name: String, _ path: WritableKeyPath<Row, String>) -> Self {
        .init(name: name, type: "TEXT NOT NULL", bind: { $1.bind($2, $0[keyPath: path]) }, read: { row, s, i, names in
            let text = s.text(i)
            if let known = names[text] { row[keyPath: path] = known } else { names[text] = text; row[keyPath: path] = text }
        })
    }
    static func name(_ name: String, _ path: WritableKeyPath<Row, String?>) -> Self {
        .init(name: name, type: "TEXT", bind: { $1.bind($2, $0[keyPath: path]) }, read: { row, s, i, names in
            guard !s.isNull(i) else { return row[keyPath: path] = nil }
            let text = s.text(i)
            if let known = names[text] { row[keyPath: path] = known } else { names[text] = text; row[keyPath: path] = text }
        })
    }
    /// Something small kept as text its own way (a list of ids, the longest gaps of a stream).
    static func packed<Value>(_ name: String, _ path: WritableKeyPath<Row, Value?>, pack: @escaping (Value) -> String,
                              unpack: @escaping (String) -> Value?) -> Self {
        .init(name: name, type: "TEXT", bind: { $1.bind($2, $0[keyPath: path].map(pack)) },
              read: { row, s, i, _ in row[keyPath: path] = s.isNull(i) ? nil : unpack(s.text(i)) })
    }
}
