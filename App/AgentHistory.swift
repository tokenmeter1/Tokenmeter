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

/// Every reply coding agents reported, kept in `agent-replies.jsonl` for `keepDays` days so a session can be told
/// as a story after it ended (the report store keeps only the last 200, in memory). Tool events have their own
/// cap, so a busy agent's tool calls never push its model replies out.
@MainActor
final class AgentHistoryStore: ObservableObject {
    static let shared = AgentHistoryStore()
    nonisolated static let keepDays = 30
    nonisolated static let limit = 100_000
    nonisolated static let toolLimit = 150_000

    @Published private(set) var replies: [SavedReply] = []

    private static var url: URL { AppPaths.support.appendingPathComponent("agent-replies.jsonl") }
    private static let writer = DispatchQueue(label: "tokenmeter.agent-replies.save", qos: .utility)

    private init() {
        let url = Self.url
        Self.writer.async {
            let saved = Self.read(url)
            Task { @MainActor in
                let store = AgentHistoryStore.shared
                let first = store.replies.first?.time ?? .infinity
                store.replies = (saved.filter { $0.time < first } + store.replies).sorted { $0.time < $1.time }
            }
        }
    }

    private nonisolated static func read(_ url: URL) -> [SavedReply] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let earliest = Date().timeIntervalSince1970 - Double(keepDays) * 86_400
        let decoder = JSONDecoder()
        var replies: [SavedReply] = []
        var lines = 0
        var changed = false
        for line in data.split(separator: UInt8(ascii: "\n")) {
            lines += 1
            guard var reply = try? decoder.decode(SavedReply.self, from: Data(line)), reply.time >= earliest else { continue }
            // 0.8.16 and before kept a proxy's MCP session as the server gave it: hashed from now on.
            if reply.via != nil, let session = reply.session, !session.hasPrefix("m:") {
                reply.session = MCPReports.sessionKey(session)
                changed = true
            }
            replies.append(reply)
        }
        let kept = trimmed(replies)
        if kept.count != replies.count { changed = true }
        replies = kept
        if replies.count != lines || changed, !ServiceLink.isClient {
            let encoder = JSONEncoder()
            var out = Data()
            for reply in replies {
                guard let line = try? encoder.encode(reply) else { continue }
                out.append(line)
                out.append(UInt8(ascii: "\n"))
            }
            try? out.write(to: url, options: .atomic)
        }
        return replies
    }

    func add(_ reply: SavedReply) {
        replies.append(reply)
        if replies.count > Self.limit + Self.toolLimit + 1000 { replies = Self.trimmed(replies) }
        if let last = replies.dropLast().last, last.time > reply.time { replies.sort { $0.time < $1.time } }
        guard let line = try? JSONEncoder().encode(reply) else { return }
        let url = Self.url
        Self.writer.async {
            var data = line
            data.append(UInt8(ascii: "\n"))
            if let handle = try? FileHandle(forWritingTo: url) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
                try? handle.close()
            } else {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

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
    func replaceForTesting(_ replies: [SavedReply]) { self.replies = replies }
    #endif
}

// MARK: Shown from the background service

extension AgentHistoryStore: MirroredStore {
    func mirror(since: Double?) -> TailMirror<SavedReply> { Tail.mirror(replies, since: since, time: \.time) }

    func adopt(_ mirror: TailMirror<SavedReply>) -> Double? {
        if let next = Tail.adopt(mirror, into: replies, time: \.time) { replies = next }
        return Tail.next(replies, mirror, time: \.time)
    }
}
