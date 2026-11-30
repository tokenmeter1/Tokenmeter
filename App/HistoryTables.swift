import Foundation

/// How the logged requests and the agents' replies lie in the database (`Database`): a column for each figure,
/// named by the short key the row had in the JSON files, so `sqlite3 tokenmeter.db` reads the way those did.

/// A figure that fills one column.
protocol ColumnValue {
    static var columnType: String { get }
    func bind(to statement: Database.Statement, at place: Int32)
    static func read(_ statement: Database.Statement, _ column: Int32) -> Self
}

extension Int: ColumnValue {
    static var columnType: String { "INTEGER" }
    func bind(to statement: Database.Statement, at place: Int32) { statement.bind(place, self) }
    static func read(_ statement: Database.Statement, _ column: Int32) -> Int { Int(statement.int(column)) }
}

extension Double: ColumnValue {
    static var columnType: String { "REAL" }
    func bind(to statement: Database.Statement, at place: Int32) { statement.bind(place, isFinite ? self : nil) }
    static func read(_ statement: Database.Statement, _ column: Int32) -> Double { statement.double(column) }
}

extension String: ColumnValue {
    static var columnType: String { "TEXT" }
    func bind(to statement: Database.Statement, at place: Int32) { statement.bind(place, self) }
    static func read(_ statement: Database.Statement, _ column: Int32) -> String { statement.text(column) }
}

extension Bool: ColumnValue {
    static var columnType: String { "INTEGER" }
    func bind(to statement: Database.Statement, at place: Int32) { statement.bind(place, self) }
    static func read(_ statement: Database.Statement, _ column: Int32) -> Bool { statement.int(column) != 0 }
}

// MARK: Logged requests

enum RequestTable {
    typealias Column = RowTable<LoggedRequest>.Column

    static let table = RowTable<LoggedRequest>(
        name: "requests",
        columns: [
            .real("t", \.time), .name("s", \.server), .name("e", \.engine), .name("m", \.model), .name("c", \.client),
            .int("n", \.requests), .int("p", \.prompt), .int("k", \.cached), .int("o", \.output),
            .real("pf", \.prefillMs), .real("dc", \.decodeMs), .real("ft", \.firstTokenMs), .real("tps", \.tokensPerSecond),
            .name("f", \.finish), .real("a", \.acceptance), .int("tc", \.toolCalls), .flag("pr", \.perRequest),
            .real("tt", \.totalMs), .real("q", \.queueMs), .real("ld", \.loadMs), .text("ss", \.session),
            .name("ob", \.outsideBy), .real("oft", \.outsideFirstTokenMs), .real("ot", \.outsideTotalMs),
            .int("rs", \.reasoning), .int("cw", \.cacheWritten), .name("ky", \.key), .real("sp", \.spent),
        ] + stream,
        empty: { LoggedRequest(server: "", engine: "", model: "", requests: 1, prompt: 0, cached: 0, output: 0, at: Date(timeIntervalSince1970: 0)) })

    /// The answer's heartbeat, its figures in columns of their own (`sb_…`). The first says whether there is one.
    private static let stream: [Column] = [
        Column(name: "sb_e", type: "TEXT", bind: { $1.bind($2, $0.stream?.end) }, read: { row, statement, column, _ in
            row.stream = statement.isNull(column) ? nil
                : StreamBeat(end: statement.text(column), streamed: false, chunks: 0, stalls: 0, stalledMs: 0, top: [])
        }),
        beat("sb_f", \.finish), beat("sb_s", \.streamed), beat("sb_h", \.headMs), beat("sb_fc", \.firstContentMs),
        beat("sb_fa", \.firstAnswerMs), beat("sb_lc", \.lastContentMs), beat("sb_n", \.chunks), beat("sb_g", \.longestGapMs),
        beat("sb_ga", \.gapAtMs), beat("sb_gp", \.gapPhase), beat("sb_st", \.stalls), beat("sb_sm", \.stalledMs),
        Column(name: "sb_t", type: "TEXT", bind: { row, statement, place in
            statement.bind(place, row.stream.map { pack($0.top) })
        }, read: { row, statement, column, _ in
            if row.stream != nil, !statement.isNull(column) { row.stream?.top = unpack(statement.text(column)) }
        }),
        beat("sb_md", \.medianGapMs), beat("sb_sl", \.sendLagMs), beat("sb_nt", \.thinkingChunks), beat("sb_nx", \.toolChunks),
    ]

    private static func beat<Value: ColumnValue>(_ name: String, _ path: WritableKeyPath<StreamBeat, Value>) -> Column {
        Column(name: name, type: Value.columnType, bind: { row, statement, place in
            if let beat = row.stream { beat[keyPath: path].bind(to: statement, at: place) } else { statement.bind(place, nil as Int?) }
        }, read: { row, statement, column, _ in
            if row.stream != nil, !statement.isNull(column) { row.stream?[keyPath: path] = Value.read(statement, column) }
        })
    }

    private static func beat<Value: ColumnValue>(_ name: String, _ path: WritableKeyPath<StreamBeat, Value?>) -> Column {
        Column(name: name, type: Value.columnType, bind: { row, statement, place in
            if let value = row.stream?[keyPath: path] { value.bind(to: statement, at: place) } else { statement.bind(place, nil as Int?) }
        }, read: { row, statement, column, _ in
            if row.stream != nil { row.stream?[keyPath: path] = statement.isNull(column) ? nil : Value.read(statement, column) }
        })
    }

    /// The longest quiet stretches, "start:length" each, as milliseconds.
    static func pack(_ top: [[Double]]) -> String {
        top.map { $0.map { number($0) }.joined(separator: ":") }.joined(separator: ";")
    }

    static func unpack(_ text: String) -> [[Double]] {
        text.split(separator: ";").map { $0.split(separator: ":").map { Double($0) ?? 0 } }
    }

    /// A figure as text that reads back as the same figure.
    private static func number(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        return value == value.rounded() && abs(value) < 1e15 ? String(Int64(value)) : "\(value)"
    }
}

// MARK: Agents' replies

enum ReplyTable {
    /// Between the ids of a reply's tool calls: a character no id holds.
    private static let between = "\u{1F}"

    static let table = RowTable<SavedReply>(
        name: "replies",
        columns: [
            .real("t", \.time), .name("a", \.agent), .text("ss", \.session), .name("pj", \.project), .name("s", \.server),
            .name("m", \.model), .int("p", \.prompt), .int("k", \.cached), .int("o", \.output), .real("d", \.durationMs),
            .real("ft", \.ttftMs), .real("lg", \.longestGapMs), .real("lga", \.gapAtMs), .name("st", \.stop), .text("er", \.error),
            .name("ev", \.kind), .name("tl", \.tool), .text("ci", \.callId), .flag("ok", \.ok), .int("at", \.attempt),
            .int("tb", \.tokensBefore), .int("ta", \.tokensAfter), .name("mc", \.machine), .name("vi", \.via),
            .int("bi", \.bytesIn), .int("bo", \.bytesOut), .real("fm", \.firstMs), .real("bk", \.backMs), .real("rt", \.rttMs),
            .int("ac", \.askChars), .text("rp", \.rpc), .int("rs", \.reasoning), .int("cw", \.cacheWritten), .flag("sa", \.subagent),
            .packed("tc", \.toolCalls, pack: { $0.joined(separator: between) },
                    unpack: { $0.isEmpty ? [] : $0.components(separatedBy: between) }),
        ],
        empty: { SavedReply(time: 0, agent: "", server: "", model: "") })

    static let toolKinds = "('tool_start', 'tool_end', 'tool_call')"
}

// MARK: Tool calls of the sessions told once

/// One tool call of a session on a shelf (`SessionShelf`), with what the tool figures need of its task and session;
/// or, with `call` false, a task that ran no tool, which is still counted as a task.
struct ToolCallRow {
    var shelf = ""
    /// The session as the shelf names it, and when it was last busy.
    var id = ""
    var end = 0.0
    var taskStart = 0.0
    var taskSeconds = 0.0
    var call = false
    var sample = ToolStats.Sample(key: "", name: "", subagent: false, agent: "", session: "", task: 0,
                                  start: Date(timeIntervalSince1970: 0), seconds: 0, running: false, alongside: false, retry: false)
}

enum ToolCallTable {
    typealias Column = RowTable<ToolCallRow>.Column

    static let table = RowTable<ToolCallRow>(
        name: "session_tools",
        columns: [
            .name("shelf", \.shelf), .text("ss", \.id), .real("se", \.end), .name("ag", \.sample.agent),
            .text("ts", \.sample.session), .int("tk", \.sample.task), .real("tt", \.taskStart), .real("td", \.taskSeconds),
            .flag("call", \.call), .name("ky", \.sample.key), .name("nm", \.sample.name), .name("sv", \.sample.server),
            .name("mc", \.sample.machine), .flag("sub", \.sample.subagent),
            Column(name: "t", type: "REAL NOT NULL", bind: { $1.bind($2, $0.sample.start.timeIntervalSince1970) },
                   read: { row, statement, column, _ in row.sample.start = Date(timeIntervalSince1970: statement.double(column)) }),
            .real("d", \.sample.seconds), .flag("ok", \.sample.ok), .flag("run", \.sample.running),
            .flag("al", \.sample.alongside), .flag("re", \.sample.retry), .int("tb", \.sample.tokensBack),
            .int("rr", \.sample.rereads), .int("bb", \.sample.bytesBack), .real("bs", \.sample.beforeServer),
            .real("ow", \.sample.onTheWay), .real("ins", \.sample.inServer), .name("ln", \.sample.link),
        ],
        empty: { ToolCallRow() })

    /// A session's tool calls as rows.
    static func rows(_ tools: ToolStats.SessionTools, shelf: String, id: String) -> [ToolCallRow] {
        var rows: [ToolCallRow] = []
        let end = tools.end.timeIntervalSince1970
        if tools.tasks.isEmpty {
            // A session whose tasks couldn't be traced still names its agent: a row that is no task.
            var row = ToolCallRow(shelf: shelf, id: id, end: end)
            row.sample.agent = tools.agent
            row.sample.task = -1
            return [row]
        }
        for task in tools.tasks {
            var row = ToolCallRow(shelf: shelf, id: id, end: end, taskStart: task.start.timeIntervalSince1970, taskSeconds: task.seconds)
            guard !task.samples.isEmpty else {
                let parts = task.key.split(separator: "#", omittingEmptySubsequences: false)
                row.sample.agent = tools.agent
                row.sample.session = parts.dropLast().joined(separator: "#")
                row.sample.task = parts.last.flatMap { Int($0) } ?? 0
                rows.append(row)
                continue
            }
            row.call = true
            for sample in task.samples {
                row.sample = sample
                rows.append(row)
            }
        }
        return rows
    }

    /// Rows in the order they were kept, as the sessions they were made from.
    static func sessions(_ rows: [ToolCallRow]) -> [(id: String, tools: ToolStats.SessionTools)] {
        var found: [(id: String, tools: ToolStats.SessionTools)] = []
        var taskKey = ""
        for row in rows {
            if found.last?.id != row.id {
                found.append((row.id, ToolStats.SessionTools(agent: row.sample.agent, end: Date(timeIntervalSince1970: row.end), tasks: [])))
                taskKey = ""
            }
            let key = "\(row.sample.session)#\(row.sample.task)"
            if key != taskKey, row.call || row.sample.task >= 0 {
                taskKey = key
                found[found.count - 1].tools.tasks.append(.init(start: Date(timeIntervalSince1970: row.taskStart), key: key,
                                                                 seconds: row.taskSeconds, samples: []))
            }
            if row.call { found[found.count - 1].tools.tasks[found[found.count - 1].tools.tasks.count - 1].samples.append(row.sample) }
        }
        return found
    }
}
