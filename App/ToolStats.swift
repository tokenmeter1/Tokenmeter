import Foundation

/// Each tool's calls across sessions, added up: how often it worked, how long it took (median, p90, the time on
/// the critical path), how often it was called again after failing, how many tokens its answers added to the
/// next prompt and how often later steps sent them again, where its time went, and how it compares with the
/// window before. Worked out from each task's trace (`XRay.trace`), so a tool here is a tool row there, and every
/// figure can be followed back to the trace of its slowest call.
enum ToolStats {
    /// One tool's calls in the window.
    struct Tool: Codable, Equatable {
        /// The tool's name as the trace shows it (its own name at its MCP server), and that server.
        var name: String
        var server: String?
        var agents: [String]
        var calls: Int
        var failed: Int
        /// Calls that hadn't ended when the stats were read.
        var running: Int
        /// Worked out of the calls that ended, 0 to 1.
        var success: Double
        var median: Double
        var p90: Double
        var longest: Double
        /// All its calls' time added up, and only the time no longer call of the same step covered.
        var seconds: Double
        var critical: Double
        /// Calls that came right after a failed call of the same tool in the same task.
        var retries: Int
        /// About how many tokens its answers added to the next prompt: per call (median) and in all, and those
        /// tokens counted each time a later prompt carried them, before the context was compacted.
        var tokensBack: Int?
        var tokensTotal: Int?
        var rereadTokens: Int?
        var bytesBack: Int?
        /// Where its time went, for calls a proxy timed: seconds before the server, on the way, in the server.
        var split: Split?
        /// The same tool in the window before, as long as this one.
        var before: Before?
        /// Its calls a day, oldest first, for a line.
        var days: [Day]
        /// Where to open the trace of its slowest call.
        var slowest: Ref
    }

    struct Split: Codable, Equatable {
        var calls: Int
        var beforeServer: Double
        var onTheWay: Double
        var inServer: Double
    }

    struct Before: Codable, Equatable {
        var calls: Int
        var failed: Int
        var median: Double
        var p90: Double
    }

    struct Day: Codable, Equatable {
        var start: Date
        var calls: Int
        var median: Double?
    }

    struct Ref: Codable, Equatable {
        var session: String
        var task: Int
        var start: Date
        var seconds: Double
    }

    /// `GET /xray/tools`.
    struct Answer: Codable, Equatable {
        var days: Double
        var since: Date
        var calls: Int
        var tasks: Int
        /// How the tools were linked to their steps: "exact", "inferred", "mixed" or "none".
        var links: String
        var tools: [Tool]
    }

    /// One tool call, as its trace row gave it.
    struct Sample {
        var key: String
        var name: String
        var server: String?
        var agent: String
        var session: String
        var task: Int
        var start: Date
        var seconds: Double
        var ok: Bool?
        var running: Bool
        var alongside: Bool
        var retry: Bool
        var tokensBack: Int?
        var rereads: Int?
        var bytesBack: Int?
        var beforeServer: Double?
        var onTheWay: Double?
        var inServer: Double?
        var link: String?
    }

    /// The tool calls of every task of `stories` that started on or after `since`.
    static func samples(_ stories: [XRay.Story], since: Date) -> (samples: [Sample], tasks: Int) {
        var out: [Sample] = []
        var tasks = 0
        for story in stories where story.session.source == "agent" && !story.tools.isEmpty {
            for task in story.tasks where task.start >= since {
                guard let trace = XRay.trace(story, task: task.id) else { continue }
                tasks += 1
                var failedLast: Set<String> = []
                for row in trace.rows.filter({ $0.kind == "tool" }).sorted(by: { $0.start < $1.start }) {
                    let key = row.label + "|" + (row.server ?? "")
                    let retry = failedLast.contains(key)
                    if row.ok == false { failedLast.insert(key) } else if row.running != true { failedLast.remove(key) }
                    out.append(Sample(key: key, name: row.label, server: row.server, agent: story.session.name, session: trace.session,
                                      task: trace.task, start: row.start, seconds: row.seconds, ok: row.running == true ? nil : row.ok,
                                      running: row.running == true, alongside: row.alongside == true, retry: retry,
                                      tokensBack: row.tokensBack, rereads: row.rereads, bytesBack: row.bytesBack,
                                      beforeServer: row.beforeServer, onTheWay: row.onTheWay, inServer: row.inServer, link: row.link))
            }
            }
        }
        return (out, tasks)
    }

    /// The stats of the last `days` before `now`, from stories that reach back twice that far (for `before`).
    static func answer(_ stories: [XRay.Story], days: Double, now: Date = Date()) -> Answer {
        let since = now.addingTimeInterval(-days * 86_400)
        let all = samples(stories, since: since.addingTimeInterval(-days * 86_400))
        let current = all.samples.filter { $0.start >= since }
        let earlier = Dictionary(grouping: all.samples.filter { $0.start < since }, by: \.key)
        let tasks = Set(current.map { "\($0.session)#\($0.task)" }).count
        let links = Set(current.compactMap(\.link))
        let dayCount = max(1, min(30, Int(days.rounded(.up))))
        var tools: [Tool] = []
        for (key, samples) in Dictionary(grouping: current, by: \.key) {
            let ended = samples.filter { !$0.running }
            let times = ended.map(\.seconds)
            let failed = ended.filter { $0.ok == false }.count
            let slow = samples.max { $0.seconds < $1.seconds }!
            let backs = samples.compactMap(\.tokensBack)
            let bytes = samples.compactMap(\.bytesBack).map(Double.init)
            let timed = ended.filter { $0.inServer != nil }
            var split: Split?
            if !timed.isEmpty {
                split = Split(calls: timed.count, beforeServer: timed.compactMap(\.beforeServer).reduce(0, +),
                              onTheWay: timed.compactMap(\.onTheWay).reduce(0, +), inServer: timed.compactMap(\.inServer).reduce(0, +))
            }
            var before: Before?
            if let old = earlier[key]?.filter({ !$0.running }), !old.isEmpty {
                before = Before(calls: old.count, failed: old.filter { $0.ok == false }.count,
                                median: Stats.percentile(old.map(\.seconds), 0.5) ?? 0, p90: Stats.percentile(old.map(\.seconds), 0.9) ?? 0)
            }
            let dayLength = days * 86_400 / Double(dayCount)
            let line = (0..<dayCount).map { index -> Day in
                let start = since.addingTimeInterval(Double(index) * dayLength), end = start.addingTimeInterval(dayLength)
                let inside = ended.filter { $0.start >= start && ($0.start < end || index == dayCount - 1) }
                return Day(start: start, calls: inside.count, median: Stats.percentile(inside.map(\.seconds), 0.5))
            }
            tools.append(Tool(name: slow.name, server: slow.server, agents: Array(Set(samples.map(\.agent))).sorted(),
                              calls: samples.count, failed: failed, running: samples.count - ended.count,
                              success: ended.isEmpty ? 1 : Double(ended.count - failed) / Double(ended.count),
                              median: Stats.percentile(times, 0.5) ?? 0, p90: Stats.percentile(times, 0.9) ?? 0, longest: times.max() ?? 0,
                              seconds: samples.map(\.seconds).reduce(0, +), critical: samples.filter { !$0.alongside }.map(\.seconds).reduce(0, +),
                              retries: samples.filter(\.retry).count,
                              tokensBack: Stats.percentile(backs.map(Double.init), 0.5).map { Int($0.rounded()) },
                              tokensTotal: backs.isEmpty ? nil : backs.reduce(0, +),
                              rereadTokens: backs.isEmpty ? nil : samples.map { ($0.tokensBack ?? 0) * ($0.rereads ?? 0) }.reduce(0, +),
                              bytesBack: Stats.percentile(bytes, 0.5).map { Int($0.rounded()) }, split: split, before: before, days: line,
                              slowest: Ref(session: slow.session, task: slow.task, start: slow.start, seconds: slow.seconds)))
        }
        tools.sort { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.name < $1.name }
        let linked = links.isEmpty ? "none" : links.count > 1 ? "mixed" : links.first!
        return Answer(days: days, since: since, calls: current.count, tasks: tasks, links: linked, tools: tools)
    }
}

/// Where the tool stats find their sessions, kept a minute: every task's trace is worked out to make them.
@MainActor
enum ToolStatsSource {
    private static var cache: [String: (time: Date, answer: ToolStats.Answer)] = [:]
    static let keep: TimeInterval = 60

    static func answer(_ scope: MachineScope, days: Double, now: Date = Date()) -> ToolStats.Answer {
        let days = min(max(days, 0.25), Double(AgentHistoryStore.keepDays))
        let key = "\(scope)|\(days)"
        if let kept = cache[key], now.timeIntervalSince(kept.time) < keep, now >= kept.time { return kept.answer }
        let reach = min(2 * days, Double(AgentHistoryStore.keepDays))
        let stories = XRaySource.stories(scope, days: reach, now: now)
        let answer = ToolStats.answer(stories, days: days, now: now)
        cache = cache.filter { now.timeIntervalSince($0.value.time) < keep }
        cache[key] = (now, answer)
        return answer
    }
}
