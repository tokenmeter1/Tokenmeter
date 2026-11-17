#if canImport(Combine)
import Combine
#endif
import Foundation

/// One finished model request a coding agent reported, kept for the session X-ray: which conversation it was in,
/// when it started and ended, what it read and wrote, and why it stopped. Short keys, one line each.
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
    /// Why the reply stopped ("stop", "toolUse", "length", "error", …) and the error, if any.
    var stop: String?
    var error: String?

    enum CodingKeys: String, CodingKey {
        case time = "t", agent = "a", session = "ss", project = "pj", server = "s", model = "m", prompt = "p",
             cached = "k", output = "o", durationMs = "d", ttftMs = "ft", stop = "st", error = "er"
    }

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
    }

    var projectName: String? { project.map { ($0 as NSString).lastPathComponent } }
}

/// Every reply coding agents reported, kept in `agent-replies.jsonl` for `keepDays` days so a session can be told
/// as a story after it ended (the report store keeps only the last 200, in memory).
@MainActor
final class AgentHistoryStore: ObservableObject {
    static let shared = AgentHistoryStore()
    nonisolated static let keepDays = 30
    nonisolated static let limit = 100_000

    @Published private(set) var replies: [SavedReply] = []

    private static var url: URL { AppPaths.support.appendingPathComponent("agent-replies.jsonl") }
    private static let writer = DispatchQueue(label: "tokenmeter.agent-replies.save", qos: .utility)

    private init() {
        let url = Self.url
        Self.writer.async {
            let saved = Self.read(url)
            Task { @MainActor in
                let store = AgentHistoryStore.shared
                store.replies = (saved + store.replies).sorted { $0.time < $1.time }
            }
        }
    }

    private nonisolated static func read(_ url: URL) -> [SavedReply] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let earliest = Date().timeIntervalSince1970 - Double(keepDays) * 86_400
        let decoder = JSONDecoder()
        var replies: [SavedReply] = []
        var lines = 0
        for line in data.split(separator: UInt8(ascii: "\n")) {
            lines += 1
            guard let reply = try? decoder.decode(SavedReply.self, from: Data(line)), reply.time >= earliest else { continue }
            replies.append(reply)
        }
        if replies.count > limit { replies.removeFirst(replies.count - limit) }
        if replies.count != lines {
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
        if replies.count > Self.limit + 1000 { replies.removeFirst(replies.count - Self.limit) }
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

    #if TESTING
    func replaceForTesting(_ replies: [SavedReply]) { self.replies = replies }
    #endif
}
