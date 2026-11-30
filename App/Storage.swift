import Foundation

/// How many days of logged requests and of the agents' reports are kept. Set on Settings' Storage card; 90 and 30
/// days unless changed. What is older goes within the hour after a shorter time is set, and is not got back by
/// setting a longer one.
enum HistoryLength: String, CaseIterable {
    case requests, replies

    var key: String { self == .requests ? "requestHistoryDays" : "replyHistoryDays" }
    var standard: Int { self == .requests ? 90 : 30 }
    var range: ClosedRange<Int> { self == .requests ? 7...365 : 7...90 }

    var days: Int {
        let saved = Prefs.defaults.integer(forKey: key)
        return saved == 0 ? standard : min(max(saved, range.lowerBound), range.upperBound)
    }

    func set(_ days: Int) {
        Prefs.defaults.set(min(max(days, range.lowerBound), range.upperBound), forKey: key)
        Prefs.defaults.synchronize()
    }
}

/// What Tokenmeter keeps on disk, kind by kind, for Settings' Storage card (`GET /storage`): how much each takes
/// and for how long it is kept.
enum Storage {
    struct Kind: Encodable, Equatable {
        let id: String
        let title: String
        /// What it holds, in words: "134,858 requests".
        let holds: String
        /// On disk; nil where it can't be told apart from the rest of the database.
        let bytes: Int?
        /// Days kept; nil for what is kept without end.
        let days: Int?
        /// The days that can be set, where they can; `setting` is the name `POST /storage` (or `/settings`) takes.
        let least: Int?
        let most: Int?
        let setting: String?
    }

    private static func size(_ url: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0
    }

    /// The files of the data folder that are history (not the database's own, a lock, a key, a cache, or what
    /// other machines sent): what a copy for another machine takes along.
    static func isHistoryFile(_ name: String) -> Bool {
        guard [".json", ".jsonl", ".journal", ".txt"].contains(where: name.hasSuffix) else { return false }
        return !["cloud-prices.json", "room-borrowed.json", "room-borrowed.jsonl", "requests.jsonl", "agent-replies.jsonl"].contains(name)
    }

    static func historyFiles(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { name in
            var isFolder: ObjCBool = false
            return isHistoryFile(name) && FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path, isDirectory: &isFolder)
                && !isFolder.boolValue
        }.sorted()
    }

    /// Everything in the data folder, in bytes: the database, the history files, what was set aside, and the
    /// service's own copy and packages where they are kept there.
    static func folderBytes(_ folder: URL) -> Int {
        var total = 0
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return 0 }
        for case let url as URL in walk {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            total += values.fileSize ?? 0
        }
        return total
    }

    private static let counted = Locked<(at: Date, tables: [String: Int])?>(nil)

    /// Bytes each table takes with its indexes, where this SQLite can say (its `dbstat` table). Reads every page of
    /// the file, so it is asked once a minute at most.
    private static func tableBytes(_ database: Database, now: Date) -> [String: Int] {
        if let kept = counted.with({ $0 }), abs(now.timeIntervalSince(kept.at)) < 60 { return kept.tables }
        var tables: [String: Int] = [:]
        database.read { connection in
            connection.each("SELECT name, SUM(pgsize) FROM dbstat GROUP BY name") { row in
                let name = row.text(0)
                let table = ["requests", "replies", "session"].first { name.hasPrefix($0) } ?? "other"
                tables[table, default: 0] += Int(row.int(1))
            }
        }
        counted.with { $0 = (now, tables) }
        return tables
    }

    private static func counted(_ count: Int, _ one: String, _ many: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US")
        return "\(formatter.string(from: NSNumber(value: count)) ?? "\(count)") \(count == 1 ? one : many)"
    }

    /// Every kind, the database's first.
    static func kinds(in folder: URL = AppPaths.support, database: Database? = Database.shared, now: Date = Date()) -> [Kind] {
        var kinds: [Kind] = []
        if let database {
            let rows = database.read { connection in
                ["requests", "replies", "sessions"].map { Int(connection.number("SELECT COUNT(*) FROM \($0)")) }
            }
            let bytes = tableBytes(database, now: now)
            let requests = HistoryLength.requests, replies = HistoryLength.replies
            kinds.append(Kind(id: "requests", title: "Requests", holds: counted(rows[0], "request", "requests"), bytes: bytes["requests"],
                              days: requests.days, least: requests.range.lowerBound, most: requests.range.upperBound, setting: "requests"))
            kinds.append(Kind(id: "replies", title: "Agent Reports", holds: counted(rows[1], "line", "lines"), bytes: bytes["replies"],
                              days: replies.days, least: replies.range.lowerBound, most: replies.range.upperBound, setting: "replies"))
            kinds.append(Kind(id: "sessions", title: "Sessions Told", holds: counted(rows[2], "session", "sessions"), bytes: bytes["session"],
                              days: replies.days, least: nil, most: nil, setting: nil))
        }
        func files(_ names: [String]) -> Int { names.reduce(0) { $0 + size(folder.appendingPathComponent($1)) } }
        let machine = ["machine-history.json"], room = ["room-history.jsonl", "room-borrowed.json", "room-borrowed.jsonl"]
        let usage = ["history.json", "usage.json", "usage.journal", "usage-servers.json", "activity.json", "energy-ticks.txt"]
        kinds.append(Kind(id: "machine", title: "Machine History", holds: "a point a minute", bytes: files(machine), days: MachineHistoryLength.days,
                          least: MachineHistoryLength.range.lowerBound, most: MachineHistoryLength.range.upperBound, setting: "machineHistoryDays"))
        kinds.append(Kind(id: "room", title: "Machine Room Recording", holds: "the replay", bytes: files(room), days: RoomRecorder.keepDays,
                          least: nil, most: nil, setting: nil))
        kinds.append(Kind(id: "usage", title: "Usage by Day", holds: "tokens, time and energy a day", bytes: files(usage), days: nil,
                          least: nil, most: nil, setting: nil))
        let named = Set(machine + room + usage)
        let rest = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { name in
            !named.contains(name) && (name.hasSuffix(".json") || name.hasSuffix(".jsonl")) && !["requests.jsonl", "agent-replies.jsonl"].contains(name)
        }
        kinds.append(Kind(id: "other", title: "Everything Else", holds: "alerts, Lab runs, Gizmo, insights", bytes: files(rest), days: nil,
                          least: nil, most: nil, setting: nil))
        return kinds
    }
}

/// Requests or agent reports written out as a file, and the whole history copied for another machine. Asked with
/// `POST /storage`; the work is done on the history line and `GET /storage` says how it went.
enum StorageExport {
    struct State: Encodable, Equatable {
        var kind: String
        var format: String
        var path: String
        var rows = 0
        var bytes = 0
        var done = false
        var problem: String?
    }

    static let kinds = ["requests", "replies", "everything"]
    static let formats = ["csv", "json"]
    private static let last = Locked<State?>(nil)
    /// The last export asked for since the service started, finished or not.
    static var state: State? { last.with { $0 } }

    /// Where exports go: the Downloads folder where there is one, else the home folder.
    static var folder: URL {
        // HOME first: on Linux NSHomeDirectory answers from the password file, whatever the service was started with.
        let home = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory())
        let downloads = home.appendingPathComponent("Downloads")
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: downloads.path, isDirectory: &isFolder) && isFolder.boolValue ? downloads : home
    }

    private static func day(_ now: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        return format.string(from: now)
    }

    /// Starts an export and answers what it will write; nil for a kind or format there isn't, or with no database.
    static func start(kind: String, format: String, into folder: URL = StorageExport.folder, now: Date = Date()) -> State? {
        guard kinds.contains(kind), kind == "everything" || formats.contains(format), let database = Database.shared else { return nil }
        if let running = state, !running.done { return running }
        let name = kind == "everything" ? "Tokenmeter-history-\(day(now))"
            : "Tokenmeter-\(kind == "requests" ? "requests" : "agent-reports")-\(day(now)).\(format == "csv" ? "csv" : "jsonl")"
        let url = folder.appendingPathComponent(name)
        let begun = State(kind: kind, format: kind == "everything" ? "folder" : format, path: url.path)
        last.with { $0 = begun }
        HistoryWork.queue.async {
            var state = begun
            do {
                if kind == "everything" {
                    (state.rows, state.bytes) = try copy(database, to: url, now: now)
                } else {
                    (state.rows, state.bytes) = try write(table: kind, from: database, to: url, csv: format == "csv")
                }
            } catch Database.Problem.failed(let why) {
                state.problem = why
            } catch {
                state.problem = error.localizedDescription
            }
            state.done = true
            last.with { $0 = state }
            HistoryWork.tidy()
        }
        return begun
    }

    /// One CSV field: quoted when it holds a comma, a quote or a line break.
    static func field(_ text: String) -> String {
        guard text.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// Writes every row of `table`, oldest first: as CSV with a first column `time` (ISO 8601) and then the
    /// database's columns under their names, or as JSON, a line a row with the short keys the history files had
    /// before 0.9.0 (no key for what a row doesn't have). Answers the rows written and the file's size.
    @discardableResult
    static func write(table: String, from database: Database, to url: URL, csv: Bool) throws -> (rows: Int, bytes: Int) {
        guard ["requests", "replies"].contains(table) else { throw Database.Problem.failed("There is no \(table) to export.") }
        FileManager.default.createFile(atPath: url.path, contents: nil)
        guard let file = FileHandle(forWritingAtPath: url.path) else { throw Database.Problem.failed("\(url.path) can't be written.") }
        defer { try? file.close() }
        let stamp = ISO8601DateFormatter()
        var rows = 0, bytes = 0
        var chunk = Data()
        func flush() {
            bytes += chunk.count
            file.write(chunk)
            chunk.removeAll(keepingCapacity: true)
        }
        database.read { connection in
            connection.each("SELECT * FROM \(table) ORDER BY t, id") { row in
                let count = row.columns
                if rows == 0, csv {
                    chunk.append(Data((["time"] + (1..<count).map { row.name($0) }).joined(separator: ",").utf8))
                    chunk.append(0x0A)
                }
                rows += 1
                if csv {
                    var fields: [String] = []
                    for column in 1..<count {
                        if row.name(column) == "t" { fields.insert(stamp.string(from: Date(timeIntervalSince1970: row.double(column))), at: 0) }
                        fields.append(row.isNull(column) ? "" : field(row.text(column)))
                    }
                    chunk.append(Data(fields.joined(separator: ",").utf8))
                } else {
                    var object: [String: Any] = [:]
                    for column in 1..<count where !row.isNull(column) {
                        switch row.kind(column) {
                        case .whole: object[row.name(column)] = Int(row.int(column))
                        case .real: object[row.name(column)] = row.double(column)
                        case .text: object[row.name(column)] = row.text(column)
                        }
                    }
                    chunk.append((try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8))
                }
                chunk.append(0x0A)
                if chunk.count > 1 << 20 { flush() }
            }
        }
        flush()
        return (rows, bytes)
    }

    struct Manifest: Codable, Equatable {
        var name = "tokenmeter-history"
        var version: String
        var layout: Int
        var made: Double
        var host: String
        var files: [String]
    }

    static let manifestName = "manifest.json"

    /// A copy of the whole history in a folder, to take to another machine (`tokenmeter storage take`): the
    /// database as it is at this moment, and the history files beside it. No settings, keys or mesh membership.
    @discardableResult
    static func copy(_ database: Database, to folder: URL, now: Date = Date()) throws -> (files: Int, bytes: Int) {
        let files = FileManager.default
        try? files.removeItem(at: folder)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(Database.fileName).path
        var failed: Error?
        database.writeNow { connection in
            do { try connection.exec("VACUUM INTO '\(target.replacingOccurrences(of: "'", with: "''"))'") } catch { failed = error }
        }
        if let failed { throw failed }
        var copied = [Database.fileName]
        for name in Storage.historyFiles(in: database.folder) {
            try files.copyItem(at: database.folder.appendingPathComponent(name), to: folder.appendingPathComponent(name))
            copied.append(name)
        }
        let manifest = Manifest(version: StatusReport.appVersion, layout: Int(Database.layout), made: now.timeIntervalSince1970,
                                host: ProcessInfo.processInfo.hostName, files: copied)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: folder.appendingPathComponent(manifestName))
        let bytes = copied.reduce(0) { total, name in
            total + (((try? files.attributesOfItem(atPath: folder.appendingPathComponent(name).path))?[.size] as? NSNumber)?.intValue ?? 0)
        }
        return (copied.count, bytes)
    }

    static let takenAside = "before-take"

    /// Puts a copied history (`copy`) in place of this machine's, with the service stopped. What was here moves to
    /// `before-take` in the data folder. Answers what was done, or throws why it can't be.
    static func take(from source: URL, into folder: URL = AppPaths.support) throws -> String {
        let files = FileManager.default
        guard let data = try? Data(contentsOf: source.appendingPathComponent(manifestName)),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data), manifest.name == "tokenmeter-history" else {
            throw Database.Problem.failed("\(source.path) isn't a history copied by Tokenmeter (it has no \(manifestName)).")
        }
        guard manifest.layout <= Int(Database.layout) else {
            throw Database.Problem.failed("That history was copied by Tokenmeter \(manifest.version), which is later than this \(StatusReport.appVersion). Update this machine first.")
        }
        guard manifest.files.contains(Database.fileName), manifest.files.allSatisfy({ files.fileExists(atPath: source.appendingPathComponent($0).path) }),
              manifest.files.allSatisfy({ $0 == Database.fileName || Storage.isHistoryFile($0) }) else {
            throw Database.Problem.failed("The copy in \(source.path) is not whole: a file its \(manifestName) names is missing or isn't a history file.")
        }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let aside = folder.appendingPathComponent(takenAside)
        try? files.removeItem(at: aside)
        let present = [Database.fileName, Database.fileName + "-wal", Database.fileName + "-shm"] + Storage.historyFiles(in: folder)
        var moved = 0
        for name in present where files.fileExists(atPath: folder.appendingPathComponent(name).path) {
            try files.createDirectory(at: aside, withIntermediateDirectories: true)
            try files.moveItem(at: folder.appendingPathComponent(name), to: aside.appendingPathComponent(name))
            moved += 1
        }
        for name in manifest.files { try files.copyItem(at: source.appendingPathComponent(name), to: folder.appendingPathComponent(name)) }
        let was = moved == 0 ? "This machine had no history of its own." : "What was here before is in \(aside.path)."
        return "The history \(manifest.host) copied with Tokenmeter \(manifest.version) is in place (\(manifest.files.count) files). \(was)"
    }
}
