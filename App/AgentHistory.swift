#if canImport(Combine)
import Combine
#endif
import Foundation

/// One finished model request a coding agent reported, kept for the session X-ray: which conversation it was in,
/// when it started and ended, what it read and wrote, and why it stopped. Or, with `kind` set (format 2 reports),
/// something the agent did around its requests: "task_start", "task_end", "tool_start", "tool_end", "retry" or
/// "compaction". Short keys, one line each.
struct SavedReply: Codable, Equatable {
    /// When the reply finished, in seconds since 1970.
    var time: Double
    var agent: String
    var session: String?
    var project: String?
    var server: String
    var model: String
    var prompt: Int
    var cached: Int
    var output: Int
    /// The whole request and the wait for its first token, in milliseconds, as the agent clocked them.
    var durationMs: Double?
    var ttftMs: Double?
    /// The longest quiet stretch between streamed pieces as the agent saw them, and when it began (ms from the
    /// start): what confirms, or not, the Engine Proxy's heartbeat of the same reply.
    var longestGapMs: Double?
    var gapAtMs: Double?
    /// Why the reply stopped ("stop", "toolUse", "length", "error", …) and the error, if any.
    var stop: String?
    var error: String?
    /// nil for a reply; else the event (see above), with the tool's name and call id, whether it went well, the
    /// retry's number, and the context's tokens before and after a compaction.
    var kind: String?
    var tool: String?
    var callId: String?
    var ok: Bool?
    var attempt: Int?
    var tokensBefore: Int?
    var tokensAfter: Int?
    /// For an event of an agent that runs somewhere else (a container, a VM, another computer): that machine's
    /// name, which says where the agent's own tools and the MCP servers it starts run.
    var machine: String?
    /// For a tool's event the MCP Proxy or `tokenmeter mcp-wrap` saw go by: "mcp-proxy" or "mcp-wrap", and on its
    /// end the bytes of the call and of its answer. nil for what the agent's own reporter sent.
    var via: String?
    var bytesIn: Int?
    var bytesOut: Int?
    /// On a proxy's call: to the answer's first byte, the answer coming in, and the round trip then, in ms.
    var firstMs: Double?
    var backMs: Double?
    var rttMs: Double?
    /// On a "task_start": how long your prompt was, in characters (the number only).
    var askChars: Int?
    /// A proxy's call: its JSON-RPC id. See `ToolCalls`.
    var rpc: String?
    /// Of the output, the tokens spent thinking, and prompt tokens written into the cache, as the agent said.
    var reasoning: Int?
    var cacheWritten: Int?
    /// Sent by a subagent the agent started, and, on a reply, the tool calls it asked for (by `callId`).
    var subagent: Bool?
    var toolCalls: [String]?
    /// Set when read from another machine's shared history: that machine's name, whose clock the times are on.
    /// Never saved.
    var seenOn: String?

    enum CodingKeys: String, CodingKey {
        case time = "t", agent = "a", session = "ss", project = "pj", server = "s", model = "m", prompt = "p",
             cached = "k", output = "o", durationMs = "d", ttftMs = "ft", stop = "st", error = "er", kind = "ev",
             tool = "tl", callId = "ci", ok, attempt = "at", tokensBefore = "tb", tokensAfter = "ta",
             machine = "mc", via = "vi", bytesIn = "bi", bytesOut = "bo", rpc = "rp", seenOn = "on",
             longestGapMs = "lg", gapAtMs = "lga", askChars = "ac",
             firstMs = "fm", backMs = "bk", rttMs = "rt", reasoning = "rs", cacheWritten = "cw", subagent = "sa", toolCalls = "tc"
    }

    var isReply: Bool { kind == nil }

    init(time: Double, agent: String, session: String? = nil, project: String? = nil, server: String, model: String,
         prompt: Int = 0, cached: Int = 0, output: Int = 0, durationMs: Double? = nil, ttftMs: Double? = nil,
         stop: String? = nil, error: String? = nil) {
        self.time = time
        self.agent = agent
        self.session = session
        self.project = project
        self.server = server
        self.model = model
        self.prompt = prompt
        self.cached = cached
        self.output = output
        self.durationMs = durationMs
        self.ttftMs = ttftMs
        self.stop = stop
        self.error = error
    }

    init(_ report: AgentReport) {
        self.init(time: report.time.timeIntervalSince1970, agent: report.agent,
                  session: report.session.isEmpty ? nil : String(report.session.prefix(80)),
                  project: report.project.isEmpty ? nil : report.project, server: report.server, model: report.model,
                  prompt: report.prompt, cached: report.cached, output: report.output, durationMs: report.durationMs,
                  ttftMs: report.ttftMs, stop: report.stop.isEmpty ? nil : report.stop,
                  error: report.error.isEmpty ? nil : String(report.error.prefix(200)))
        longestGapMs = report.longestGapMs
        gapAtMs = report.gapAtMs
        reasoning = report.reasoning
        cacheWritten = report.cacheWritten
        subagent = report.subagent ? true : nil
        toolCalls = report.toolCalls.isEmpty ? nil : report.toolCalls
        if !report.event.isRequest {
            server = ""
            model = ""
            kind = report.event.rawValue
            tool = report.tool.isEmpty ? nil : report.tool
            callId = report.callId.isEmpty ? nil : report.callId
            ok = report.ok
            attempt = report.attempt
            tokensBefore = report.tokensBefore
            tokensAfter = report.tokensAfter
            machine = report.machine.isEmpty ? nil : report.machine
            via = report.via.isEmpty ? nil : report.via
            // An MCP Proxy's session is kept only as its hash, even when an older proxy sent it as the server gave it.
            if via != nil, let raw = session { session = MCPReports.sessionKey(raw) }
            bytesIn = report.bytesIn
            bytesOut = report.bytesOut
            firstMs = report.firstMs
            backMs = report.backMs
            rttMs = report.rttMs
            askChars = report.askChars
            rpc = report.rpc.isEmpty ? nil : report.rpc
        }
    }

    /// An event the agent reported around its requests (format 2).
    static func event(_ kind: String, at time: Double, agent: String = "oh-my-pi", session: String?, tool: String? = nil,
                      callId: String? = nil, ok: Bool? = nil, stop: String? = nil, error: String? = nil, attempt: Int? = nil,
                      tokensBefore: Int? = nil, tokensAfter: Int? = nil) -> SavedReply {
        var event = SavedReply(time: time, agent: agent, session: session, server: "", model: "", stop: stop, error: error)
        event.kind = kind
        event.tool = tool
        event.callId = callId
        event.ok = ok
        event.attempt = attempt
        event.tokensBefore = tokensBefore
        event.tokensAfter = tokensAfter
        return event
    }

    var projectName: String? { project.map { ($0 as NSString).lastPathComponent } }
}

/// Every reply coding agents reported, kept for `keepDays` days so a session can be told as a story after it
/// ended (the report store keeps only the last 200, in memory). Tool events have their own cap, so a busy agent's
/// tool calls never push its model replies out.
///
/// Like the request log: the service keeps them in the database (`ReplyTable`) with the last `windowDays` in
/// memory, and reads further back when a page asks (`replies(since:)`, `session(_:)`); the app holds them all.
@MainActor
final class AgentHistoryStore: ObservableObject {
    static let shared = AgentHistoryStore()
    /// 30 unless changed on Settings' Storage card (`HistoryLength`).
    nonisolated static var keepDays: Int { HistoryLength.replies.days }
    nonisolated static let limit = 100_000
    nonisolated static let toolLimit = 150_000
    /// How far back the service holds replies in memory.
    nonisolated static let windowDays = 3.0

    /// The replies in memory, oldest first: in the service the last `windowDays`, in the app every one.
    @Published private(set) var replies: [SavedReply] = []
    /// Replies from before this are in the database only. 0 where every reply is in memory.
    private(set) var windowStart = 0.0
    @Published private(set) var loaded = false
    private var prunedAt = Date()

    private nonisolated static var url: URL { AppPaths.support.appendingPathComponent("agent-replies.jsonl") }
    private static let reader = DispatchQueue(label: "tokenmeter.agent-replies.read", qos: .utility)

    private init() {
        if ServiceLink.isClient {
            Self.reader.async {
                let saved = Self.savedForApp()
                Task { @MainActor in
                    let store = AgentHistoryStore.shared
                    let first = store.replies.first?.time ?? .infinity
                    store.replies = (saved.filter { $0.time < first } + store.replies).sorted { $0.time < $1.time }
                    store.loaded = true
                }
            }
            return
        }
        guard let database = Database.shared else {
            loaded = true
            return
        }
        HistoryMove.begin()
        let start = Date().timeIntervalSince1970 - Self.windowDays * 86_400
        windowStart = start
        database.afterWrites {
            Self.prune(database)
            let saved = database.read { ReplyTable.table.rows($0, "WHERE t >= ? ORDER BY t, id") { $0.bind(1, start) } }
            Task { @MainActor in
                let store = AgentHistoryStore.shared
                // Replies that came while the saved ones were read are written after that read, so none is here twice.
                store.replies = (saved + store.replies).sorted { $0.time < $1.time }
                store.loaded = true
            }
        }
    }

    private nonisolated static func savedForApp() -> [SavedReply] {
        let earliest = Date().timeIntervalSince1970 - Double(keepDays) * 86_400
        for _ in 0..<60 {
            if let database = try? Database.start(readOnly: true) {
                if HistoryMove.waiting("agent-replies.jsonl", in: database) {
                    Thread.sleep(forTimeInterval: 2)
                    continue
                }
                return database.read { ReplyTable.table.rows($0, "WHERE t >= ? ORDER BY t, id") { $0.bind(1, earliest) } }
            }
            guard !FileManager.default.fileExists(atPath: url.path) else { break }
            Thread.sleep(forTimeInterval: 2)
        }
        return decode((try? Data(contentsOf: url)) ?? Data()).replies
    }

    /// The replies of an `agent-replies.jsonl`, oldest first, within `keepDays` and the caps, and its lines.
    nonisolated static func decode(_ data: Data, now: Date = Date()) -> (replies: [SavedReply], lines: Int) {
        let earliest = now.timeIntervalSince1970 - Double(keepDays) * 86_400
        let decoder = JSONDecoder()
        var replies: [SavedReply] = []
        var lines = 0
        for line in data.split(separator: UInt8(ascii: "\n")) {
            lines += 1
            guard var reply = try? decoder.decode(SavedReply.self, from: Data(line)), reply.time >= earliest else { continue }
            // 0.8.16 and before kept a proxy's MCP session as the server gave it: hashed from now on.
            if reply.via != nil, let session = reply.session, !session.hasPrefix("m:") {
                reply.session = MCPReports.sessionKey(session)
            }
            reply.seenOn = nil
            replies.append(reply)
        }
        return (trimmed(replies), lines)
    }

    /// Drops what is past `keepDays` or over the caps from the database.
    private nonisolated static func prune(_ database: Database) {
        let earliest = Date().timeIntervalSince1970 - Double(keepDays) * 86_400
        database.writeNow { connection in
            try? connection.run("DELETE FROM replies WHERE t < ?") { $0.bind(1, earliest) }
            let tools = "ev IN \(ReplyTable.toolKinds)"
            for (which, cap) in [(tools, toolLimit), ("(ev IS NULL OR NOT \(tools))", limit)] {
                let over = Int(connection.number("SELECT COUNT(*) FROM replies WHERE \(which)")) - cap
                guard over > 0 else { continue }
                try? connection.run("DELETE FROM replies WHERE id IN (SELECT id FROM replies WHERE \(which) ORDER BY t, id LIMIT ?)") { $0.bind(1, over) }
            }
        }
    }

    func add(_ reply: SavedReply) {
        // One from before the window (a report that arrived late) is the database's alone.
        if reply.time >= windowStart {
            replies.append(reply)
            if replies.count > Self.limit + Self.toolLimit + 1000 { replies = Self.trimmed(replies) }
            if let last = replies.dropLast().last, last.time > reply.time { replies.sort { $0.time < $1.time } }
        }
        guard !ServiceLink.isClient, let database = Database.shared else { return }
        var saved = reply
        saved.seenOn = nil
        database.write { [saved] connection in try? ReplyTable.table.add(saved, to: connection) }
        trim()
    }

    /// After the days kept were set shorter: what is too old goes now, not within the hour.
    func shorten() {
        prunedAt = .distantPast
        trim()
        HistoryWork.queue.async { SessionShelf.prune() }
    }

    private func trim(now: Date = Date()) {
        guard windowStart > 0, now.timeIntervalSince(prunedAt) >= 3600, let database = Database.shared else { return }
        prunedAt = now
        let start = now.timeIntervalSince1970 - Self.windowDays * 86_400
        windowStart = start
        if let first = replies.first, first.time < start { replies.removeAll { $0.time < start } }
        database.afterWrites { Self.prune(database) }
    }

    // MARK: Further back than memory

    /// What a reader on another line needs to find any stretch (see `RequestLogStore.Reach`).
    struct Reach: @unchecked Sendable {
        var window: [SavedReply]
        var windowStart: Double
        var lent: Lent?

        /// The replies and events from `since` on (up to `until`), oldest first. Read on the caller's line.
        func replies(since: Double, until: Double = .infinity) -> [SavedReply] {
            var found: [SavedReply] = []
            if since < windowStart {
                let end = min(until, windowStart)
                if let lent, lent.since <= since, lent.until >= end {
                    found = lent.replies.filter { $0.time >= since && $0.time < windowStart && $0.time <= until }
                } else if let database = Database.shared {
                    found = database.read {
                        ReplyTable.table.rows($0, "WHERE t >= ? AND t < ? AND t <= ? ORDER BY t, id") {
                            $0.bind(1, since)
                            $0.bind(2, windowStart)
                            $0.bind(3, until.isFinite ? until : Double.greatestFiniteMagnitude)
                        }
                    }
                }
            }
            guard until >= windowStart else { return found }
            if let first = window.first, first.time >= since, until == .infinity { return found + window }
            return found + window.filter { $0.time >= since && $0.time <= until }
        }

    }

    /// Everything these sessions sent before `before`, oldest first: what makes a long-running session whole again
    /// when only its last hours were asked for. Read on the caller's line.
    nonisolated static func earlier(sessions: Set<String>, before: Double) -> [SavedReply] {
        guard !sessions.isEmpty, before > 0, let database = Database.shared else { return [] }
        var found: [SavedReply] = []
        database.read { connection in
            for session in sessions.sorted() {
                found += ReplyTable.table.rows(connection, "WHERE ss = ? AND t < ? ORDER BY t, id") {
                    $0.bind(1, session)
                    $0.bind(2, before)
                }
            }
        }
        return found.sorted { $0.time < $1.time }
    }

    /// The saved replies of a stretch before the window (see `RequestLogStore.Lent`).
    struct Lent: @unchecked Sendable {
        var since: Double
        var until: Double
        var replies: [SavedReply]
    }

    var lent: Lent?

    var reach: Reach { Reach(window: replies, windowStart: windowStart, lent: lent) }

    /// The newest `count` replies and events at most, of those after `since`, oldest first.
    func latest(_ count: Int, since: Double) -> [SavedReply] {
        let inMemory = since > 0 ? replies.filter { $0.time > since } : replies
        guard inMemory.count < count, since < windowStart, let database = Database.shared else { return Array(inMemory.suffix(count)) }
        let end = windowStart
        let older = database.read {
            ReplyTable.table.rows($0, "WHERE t > ? AND t < ? ORDER BY t DESC, id DESC LIMIT ?") {
                $0.bind(1, since)
                $0.bind(2, end)
                $0.bind(3, count - inMemory.count)
            }
        }
        return older.reversed() + inMemory
    }

    private var heard: (at: Date, agents: [String: Date])?

    /// When each agent was last heard from, over everything kept. Looked up again every five minutes at most.
    func lastHeard(now: Date = Date()) -> [String: Date] {
        if let heard, abs(now.timeIntervalSince(heard.at)) < 300 { return heard.agents }
        var agents: [String: Date] = [:]
        if windowStart > 0, let database = Database.shared {
            database.read { $0.each("SELECT a, MAX(t) FROM replies GROUP BY a") { agents[$0.text(0)] = Date(timeIntervalSince1970: $0.double(1)) } }
        }
        for reply in replies {
            let time = Date(timeIntervalSince1970: reply.time)
            if agents[reply.agent].map({ $0 < time }) ?? true { agents[reply.agent] = time }
        }
        heard = (now, agents)
        return agents
    }

    func replies(since: Double, until: Double = .infinity) -> [SavedReply] {
        if since < windowStart, lent.map({ $0.since > since || $0.until < min(until, windowStart) }) ?? true {
            missed = min(missed ?? .infinity, since)
        }
        return reach.replies(since: since, until: until)
    }

    /// See `RequestLogStore.missed`.
    var missed: Double?

    /// The newest `limit` replies and other events and the newest `toolLimit` tool events, oldest first.
    nonisolated static func trimmed(_ replies: [SavedReply], limit: Int = limit, toolLimit: Int = toolLimit) -> [SavedReply] {
        func isTool(_ reply: SavedReply) -> Bool { ["tool_start", "tool_end", "tool_call"].contains(reply.kind ?? "") }
        let tools = replies.filter(isTool).count, rest = replies.count - tools
        guard tools > toolLimit || rest > limit else { return replies }
        var dropTools = max(0, tools - toolLimit), dropRest = max(0, rest - limit)
        return replies.filter { reply in
            if isTool(reply) {
                guard dropTools > 0 else { return true }
                dropTools -= 1
            } else {
                guard dropRest > 0 else { return true }
                dropRest -= 1
            }
            return false
        }
    }

    #if TESTING
    func replaceForTesting(_ replies: [SavedReply], windowStart: Double = 0) {
        self.replies = replies
        self.windowStart = windowStart
    }
    #endif
}

// MARK: Shown from the background service

extension AgentHistoryStore: MirroredStore {
    func mirror(since: Double?) -> TailMirror<SavedReply> {
        if let since, since - Tail.overlap < windowStart { return Tail.mirror(replies(since: since - Tail.overlap), since: since, time: \.time) }
        return Tail.mirror(replies, since: since, time: \.time)
    }

    func adopt(_ mirror: TailMirror<SavedReply>) -> Double? {
        if let next = Tail.adopt(mirror, into: replies, time: \.time) { replies = next }
        return Tail.next(replies, mirror, time: \.time)
    }
}
