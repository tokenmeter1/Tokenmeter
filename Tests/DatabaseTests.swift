import Foundation

/// The history database: rows go in and come out the same, the old files are moved in whole, once, and a
/// database from a later version is left alone.
extension Tests {
    private static func scratch(_ name: String) -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tokenmeter-db-\(name)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func fullRow(_ time: Double) -> LoggedRequest {
        var row = LoggedRequest(server: "localhost:8080", engine: "llama.cpp", model: "qwen3-coder-30b", requests: 1, prompt: 9000,
                                cached: 7200, output: 412, at: Date(timeIntervalSince1970: time))
        row.client = "claude-code"
        row.prefillMs = 601.25
        row.decodeMs = 10_712
        row.firstTokenMs = 640
        row.tokensPerSecond = 38.46153846153846
        row.finish = "tool_calls"
        row.acceptance = 0.731
        row.toolCalls = 2
        row.perRequest = true
        row.totalMs = 11_362.5
        row.queueMs = 12
        row.loadMs = 0
        row.session = "s-4411"
        row.outsideBy = "proxy"
        row.outsideFirstTokenMs = 655.5
        row.outsideTotalMs = 11_400
        row.stream = StreamBeat(end: "done", finish: "tool_calls", streamed: true, headMs: 12.5, firstContentMs: 640, firstAnswerMs: 1810,
                                lastContentMs: 11_300, chunks: 96, longestGapMs: 2400.5, gapAtMs: 5200, gapPhase: "thinking", stalls: 1,
                                stalledMs: 2400.5, top: [[5200, 2400.5], [900, 310], [0.1, 0.25]], medianGapMs: 104.1, sendLagMs: 3,
                                thinkingChunks: 40, toolChunks: 6)
        row.reasoning = 120
        row.cacheWritten = 1800
        row.key = "key 9f2c"
        row.spent = 0.00412
        return row
    }

    private static func fullReply(_ time: Double) -> SavedReply {
        var reply = SavedReply(time: time, agent: "oh-my-pi", session: "s-4411", project: "/home/dev/shop-api", server: "127.0.0.1:8080",
                               model: "qwen3-coder-30b", prompt: 9000, cached: 7200, output: 412, durationMs: 11_362.5, ttftMs: 640,
                               stop: "toolUse", error: "it said \"no\"\nand stopped")
        reply.longestGapMs = 2400.5
        reply.gapAtMs = 5200
        reply.reasoning = 120
        reply.cacheWritten = 1800
        reply.subagent = true
        reply.toolCalls = ["c-1", "c 2", ""]
        return reply
    }

    static func database() {
        let folder = scratch("rows")
        defer { try? FileManager.default.removeItem(at: folder) }
        guard let database = try? Database.forTesting(folder) else { return expect(false, "a database opens in an empty folder") }

        // Rows in, rows out.
        var plain = LoggedRequest(server: "studio:8000", engine: "oMLX", model: "gemma-3-27b", requests: 14, prompt: 52_000, cached: 0, output: 3100,
                                  at: Date(timeIntervalSince1970: 1_800_000_100))
        plain.stream = StreamBeat(end: "cancelled", streamed: false, chunks: 0, stalls: 0, stalledMs: 0, top: [])
        let rows = [fullRow(1_800_000_000.123), plain]
        database.writeNow { connection in
            try? connection.transaction { for row in rows { try RequestTable.table.add(row, to: connection) } }
        }
        let back = database.read { RequestTable.table.rows($0, "ORDER BY t, id") }
        equal(back.count, 2, "two requests saved are two read")
        expect(back == rows, "and every figure of a request comes back as it went in, its stream's heartbeat too")
        equal(database.read { RequestTable.table.rows($0, "WHERE t >= ? ORDER BY t") { $0.bind(1, 1_800_000_050.0) } }.map(\.model), ["gemma-3-27b"],
              "a stretch is asked for by time")

        var event = SavedReply.event("tool_end", at: 1_800_000_010, agent: "codex", session: "m:ab12", tool: "bash", callId: "c-9", ok: false,
                                     attempt: 2, tokensBefore: 90_000, tokensAfter: 31_000)
        event.machine = "devbox"
        event.via = "mcp-proxy"
        event.bytesIn = 412
        event.bytesOut = 90_112
        event.firstMs = 40
        event.backMs = 6
        event.rttMs = 1.5
        event.askChars = 220
        event.rpc = "17"
        var none = fullReply(1_800_000_020)
        none.toolCalls = []
        let replies = [fullReply(1_800_000_000.5), event, none]
        database.writeNow { connection in for reply in replies { try? ReplyTable.table.add(reply, to: connection) } }
        expect(database.read { ReplyTable.table.rows($0, "ORDER BY t, id") } == replies,
               "an agent's reply and an event come back as they went in: its tool calls' ids, an error with quotes and a line break")
        expect(database.read { ReplyTable.table.rows($0, "WHERE ss = ? ORDER BY t") { $0.bind(1, "m:ab12") } } == [event], "a session's own are found by its id")

        // Notes kept by name.
        database.setNote("sessions told to", "1800000000")
        database.writeNow { _ in }
        equal(database.note("sessions told to"), "1800000000", "a note is read back")
        equal(database.note("never set"), nil, "and one never set is nil")
        expect(database.bytes > 0, "the file has a size")
    }

    /// The old files move in whole and once; what can't be read stays.
    static func historyMove() {
        let folder = scratch("move")
        defer { try? FileManager.default.removeItem(at: folder) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let encoder = JSONEncoder()
        func line<T: Encodable>(_ value: T) -> String { String(data: (try? encoder.encode(value)) ?? Data(), encoding: .utf8) ?? "" }
        let recent = fullRow(now.timeIntervalSince1970 - 3600)
        var old = fullRow(now.timeIntervalSince1970 - 100 * 86_400)
        old.session = "too old to keep"
        // A line as 0.2 wrote it: only the first keys.
        let early = "{\"t\":\(now.timeIntervalSince1970 - 40 * 86_400),\"s\":\"localhost:8000\",\"e\":\"Kapitsa\",\"m\":\"mlx-model\",\"n\":3,\"p\":1200,\"k\":0,\"o\":300}"
        let requests = [line(old), early, "not json at all", line(recent), ""].joined(separator: "\n")
        try? Data(requests.utf8).write(to: folder.appendingPathComponent("requests.jsonl"))
        // A proxy's line from 0.8.16 and before kept the MCP session as the server gave it.
        var proxied = SavedReply.event("tool_call", at: now.timeIntervalSince1970 - 7200, agent: "claude-code", session: "raw-session-id", tool: "search")
        proxied.via = "mcp-proxy"
        var seen = fullReply(now.timeIntervalSince1970 - 60)
        seen.seenOn = "another machine"
        try? Data([line(proxied), line(seen)].joined(separator: "\n").utf8).write(to: folder.appendingPathComponent("agent-replies.jsonl"))

        guard let database = try? Database.forTesting(folder) else { return expect(false, "a database opens beside the old files") }
        expect(HistoryMove.waiting("requests.jsonl", in: database), "a file there and not taken yet waits")
        expect(!HistoryMove.waiting("usage.json", in: database), "one that isn't there doesn't")
        for step in HistoryMove.steps {
            let moved = database.writeNow { HistoryMove.move(step, in: database, $0, now: now) }
            expect(moved, "\(step.file) moves in")
        }
        let rows = database.read { RequestTable.table.rows($0, "ORDER BY t, id") }
        equal(rows.count, 2, "the rows still within the days kept are in, the one past them and the line that isn't JSON are not")
        equal(rows.first?.engine, "Kapitsa", "a line of the earliest shape is read")
        equal(rows.first?.requests, 3, "with its figures")
        expect(rows.last == recent, "and a full row is the same row")
        let replies = database.read { ReplyTable.table.rows($0, "ORDER BY t, id") }
        equal(replies.count, 2, "both of the agents' lines are in")
        equal(replies.first?.session, MCPReports.sessionKey("raw-session-id"), "an old proxy line's session is kept as its hash")
        equal(replies.last?.seenOn, nil, "where a reply was seen is never saved")
        let fm = FileManager.default
        expect(!fm.fileExists(atPath: folder.appendingPathComponent("requests.jsonl").path), "the old file is no longer in the folder")
        let aside = HistoryMove.aside(in: database)
        equal(aside.files, ["agent-replies.jsonl", "requests.jsonl"], "it is set aside in before-sqlite, with the other")
        equal(aside.bytes > 0, true, "which has a size to show")
        equal(Int(database.read { $0.number("SELECT lines FROM files_taken WHERE name = 'requests.jsonl'") }), 4, "the database notes the lines it had")
        expect(!HistoryMove.waiting("requests.jsonl", in: database), "and no longer waits for it")

        // A file that turns up again under the same name is not taken twice.
        try? Data(requests.utf8).write(to: folder.appendingPathComponent("requests.jsonl"))
        expect(!HistoryMove.waiting("requests.jsonl", in: database), "a file of a name already taken is left alone")
        equal(database.read { RequestTable.table.rows($0, "") }.count, 2, "so nothing is in twice")

        // What can't be read stays where it is, and the rest carries on.
        let other = scratch("unreadable")
        defer { try? fm.removeItem(at: other) }
        try? Data("<html>this is not a request log</html>\nnor is this\n".utf8).write(to: other.appendingPathComponent("requests.jsonl"))
        try? Data(line(seen).utf8).write(to: other.appendingPathComponent("agent-replies.jsonl"))
        guard let second = try? Database.forTesting(other) else { return expect(false, "a second database opens") }
        HistoryMove.resetForTesting()
        let results = HistoryMove.steps.map { step in second.writeNow { HistoryMove.move(step, in: second, $0, now: now) } }
        equal(results, [false, true], "the unreadable file doesn't move, the readable one does")
        expect(fm.fileExists(atPath: other.appendingPathComponent("requests.jsonl").path), "it stays where it was")
        expect(HistoryMove.waiting("requests.jsonl", in: second), "to be tried again at the next start")
        expect(HistoryMove.problems["requests.jsonl"] != nil, "and Settings can name it")
        equal(second.read { RequestTable.table.rows($0, "") }.count, 0, "none of it is in the database")
        HistoryMove.removeAside(in: second)
        equal(HistoryMove.aside(in: second).files, [], "the set-aside files go when asked")
        HistoryMove.resetForTesting()
    }

    /// A database from a later version is never opened, and never changed.
    static func databaseNewer() {
        let folder = scratch("newer")
        defer { try? FileManager.default.removeItem(at: folder) }
        guard let database = try? Database.forTesting(folder) else { return expect(false, "a database opens") }
        database.writeNow { try? $0.exec("PRAGMA user_version = \(Database.layout + 5)") }
        database.writeNow { try? $0.exec("PRAGMA wal_checkpoint(TRUNCATE)") }
        let before = try? Data(contentsOf: folder.appendingPathComponent(Database.fileName))
        do {
            _ = try Database.forTesting(folder)
            expect(false, "a later layout is refused")
        } catch Database.Problem.newer(let found, let known) {
            equal(found, Int(Database.layout) + 5, "the refusal says which layout it found")
            equal(known, Int(Database.layout), "and which this version knows")
            expect("\(Database.Problem.newer(found: found, known: known))".contains("later version"), "in plain words")
        } catch {
            expect(false, "a later layout is refused as later, not as broken: \(error)")
        }
        expect(before != nil && before == (try? Data(contentsOf: folder.appendingPathComponent(Database.fileName))), "and the file is as it was")
    }

    /// A stretch is put together from what memory holds and what the database does.
    @MainActor static func historyReach() {
        let folder = scratch("reach")
        defer {
            Database.replaceForTesting(nil)
            try? FileManager.default.removeItem(at: folder)
        }
        guard let database = try? Database.forTesting(folder) else { return expect(false, "a database opens") }
        Database.replaceForTesting(database)
        func row(_ time: Double) -> LoggedRequest {
            LoggedRequest(server: "localhost:8080", engine: "llama.cpp", model: "m", requests: 1, prompt: 10, cached: 0, output: 5, at: Date(timeIntervalSince1970: time))
        }
        // In the database: 100 to 190. In memory: the window from 150 on (150 to 190), and two not saved yet.
        database.writeNow { connection in for time in stride(from: 100.0, to: 200, by: 10) { try? RequestTable.table.add(row(time), to: connection) } }
        let window = stride(from: 150.0, to: 200, by: 10).map(row) + [row(200), row(210)]
        let reach = RequestLogStore.Reach(window: window, windowStart: 150)
        equal(reach.rows(since: 160).map(\.time), [160, 170, 180, 190, 200, 210], "a stretch inside the window comes from memory")
        equal(reach.rows(since: 120).map(\.time), [120, 130, 140, 150, 160, 170, 180, 190, 200, 210], "one that begins before it has the database's rows first, none twice")
        equal(reach.rows(since: 110, until: 130).map(\.time), [110, 120, 130], "one that ends before it is the database's alone")
        equal(reach.rows(since: 140, until: 160).map(\.time), [140, 150, 160], "and one across the edge is both")
        // Lent: read ahead on another line.
        var lending = reach
        lending.lent = RequestLogStore.Lent(since: 120, until: 150, rows: [row(120), row(130.5), row(140)])
        equal(lending.rows(since: 125).map(\.time), [130.5, 140, 150, 160, 170, 180, 190, 200, 210], "rows lent for the question are used in place of the database's")
        equal(lending.rows(since: 105).map(\.time).first, 110, "unless the question reaches further back than what was lent")

        func reply(_ time: Double, _ session: String) -> SavedReply { SavedReply(time: time, agent: "pi", session: session, server: "localhost:8080", model: "m") }
        database.writeNow { connection in
            for (time, session) in [(100.0, "long"), (110, "other"), (120, "long"), (160, "long")] { try? ReplyTable.table.add(reply(time, session), to: connection) }
        }
        let told = AgentHistoryStore.Reach(window: [reply(160, "long")], windowStart: 150)
        equal(told.replies(since: 105).map(\.time), [110, 120, 160], "the agents' replies are put together the same way")
        equal(AgentHistoryStore.earlier(sessions: ["long"], before: 150).map(\.time), [100, 120], "and a session that began before the window is made whole from the database")
        equal(AgentHistoryStore.earlier(sessions: [], before: 150).count, 0, "nothing is asked for no session")
    }

    /// The tool calls of the sessions kept come out of their table as they went in.
    @MainActor static func sessionTools() {
        let folder = scratch("tools")
        defer {
            Database.replaceForTesting(nil)
            try? FileManager.default.removeItem(at: folder)
        }
        guard let database = try? Database.forTesting(folder) else { return expect(false, "a database opens") }
        Database.replaceForTesting(database)
        func sample(_ session: String, _ task: Int, _ start: Double, _ name: String) -> ToolStats.Sample {
            ToolStats.Sample(key: name + "|files", name: name, server: "files", machine: nil, subagent: name == "task", agent: "pi", session: session,
                             task: task, start: Date(timeIntervalSince1970: start), seconds: 1.25, ok: name == "bash" ? false : true, running: false,
                             alongside: task == 2, retry: false, tokensBack: 420, rereads: 3, bytesBack: nil, beforeServer: 0.01, onTheWay: nil,
                             inServer: 1.2, link: "direct")
        }
        func tools(_ session: String, _ end: Double) -> ToolStats.SessionTools {
            ToolStats.SessionTools(agent: "pi", end: Date(timeIntervalSince1970: end), tasks: [
                .init(start: Date(timeIntervalSince1970: end - 300), key: "\(session)#1", seconds: 120, samples: [sample(session, 1, end - 290, "read"), sample(session, 1, end - 280, "bash")]),
                // A task that ran no tool is still a task.
                .init(start: Date(timeIntervalSince1970: end - 150), key: "\(session)#2", seconds: 30, samples: []),
                .init(start: Date(timeIntervalSince1970: end - 100), key: "\(session)#3", seconds: 90, samples: [sample(session, 3, end - 90, "task")]),
            ])
        }
        let kept = [("a#b", tools("a#b", 1000)), ("c", tools("c", 2000)), ("d", ToolStats.SessionTools(agent: "omp", end: Date(timeIntervalSince1970: 3000), tasks: []))]
        database.writeNow { connection in
            for (id, tools) in kept { for row in ToolCallTable.rows(tools, shelf: "here", id: id) { try? ToolCallTable.table.add(row, to: connection) } }
            for row in ToolCallTable.rows(tools("z", 2500), shelf: "all", id: "z") { try? ToolCallTable.table.add(row, to: connection) }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        func text(_ tools: ToolStats.SessionTools) -> String { String(decoding: (try? encoder.encode(tools)) ?? Data(), as: UTF8.self) }
        let back = SessionShelf.tools(on: "here", since: 0)
        equal(back.map(\.id), ["a#b", "c", "d"], "each shelf's sessions come back, oldest first")
        equal(back.map { text($0.tools) }, kept.map { text($0.1) }, "with every task and tool call as it was kept")
        equal(SessionShelf.tools(on: "here", since: 1500).map(\.id), ["c", "d"], "only those last busy in the stretch asked for")
        SessionShelf.prune(now: Date(timeIntervalSince1970: 1500 + Double(AgentHistoryStore.keepDays) * 86_400))
        database.writeNow { _ in }
        equal(SessionShelf.tools(on: "here", since: 0).map(\.id), ["c", "d"], "and what is too old goes")
    }

    /// The Performance page's running totals read the same as counting everything again.
    @MainActor static func performanceTally() {
        let now = Date()
        let t = now.timeIntervalSince1970
        func row(_ ago: Double, _ model: String, _ server: String = "localhost:8080") -> LoggedRequest {
            var row = LoggedRequest(server: server, engine: "llama.cpp", model: model, requests: 1, prompt: 2000 + Int(ago) % 700, cached: 500,
                                    output: 100 + Int(ago) % 90, at: Date(timeIntervalSince1970: t - ago))
            row.tokensPerSecond = 20 + ago.truncatingRemainder(dividingBy: 17)
            row.firstTokenMs = 300 + ago.truncatingRemainder(dividingBy: 450)
            row.prefillMs = 250
            row.client = Int(ago) % 3 == 0 ? "pi" : nil
            return row
        }
        var rows = stride(from: 20.0 * 86_400, to: 0, by: -1711).map { row($0, Int($0) % 2 == 0 ? "a" : "b", Int($0) % 5 == 0 ? "box:9000" : "localhost:8080") }
        let store = RequestLogStore.shared
        store.replaceForTesting(rows)
        PerformanceTally.forgetForTesting()
        defer {
            store.replaceForTesting([])
            PerformanceTally.forgetForTesting()
        }
        func same(_ range: UsageRange, _ server: String?, _ note: String) {
            let direct = RequestAnalysis(rows: server.map { key in rows.filter { $0.server == key } } ?? rows, activity: [:], since: range.start(now: now))
            let running = PerformanceTally.analysis(range: range, scope: .here, server: server, activity: [:], now: now)
            equal(running.rows, direct.rows, "\(note): as many requests")
            equal(running.all.output, direct.all.output, "\(note): as many tokens")
            equal(running.all.typicalWrite, direct.all.typicalWrite, "\(note): the same typical speed")
            equal(running.all.slowFirstToken, direct.all.slowFirstToken, "\(note): the same slow first token")
            equal(running.models.map(\.id), direct.models.map(\.id), "\(note): the same models")
            equal(running.clients.map(\.requests), direct.clients.map(\.requests), "\(note): the same clients")
            equal(running.trend.map(\.speed), direct.trend.map(\.speed), "\(note): the same trend")
            equal(running.buckets.map(\.group.requests), direct.buckets.map(\.group.requests), "\(note): the same prompt sizes")
        }
        for range in [UsageRange.all, .last7Days, .today] { same(range, nil, "\(range.rawValue) at first") }
        same(.all, "box:9000", "one server")
        expect(PerformanceTally.ready(range: .all, scope: .here, server: nil, now: now), "a stretch counted needs nothing old read again")
        // Requests since: only they are added.
        rows += [row(30, "a"), row(20, "c"), row(10, "b", "box:9000")]
        store.replaceForTesting(rows)
        for range in [UsageRange.all, .last7Days, .today] { same(range, nil, "\(range.rawValue) with new requests") }
        same(.all, "box:9000", "one server with new requests")
    }
}
