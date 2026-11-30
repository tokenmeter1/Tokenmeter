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
        /// The machine its server runs on.
        var machine: String?
        /// A call that started a subagent (its steps sat under it).
        var subagent: Bool?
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
        /// How many prompts carried a call's answer, on average.
        var rereads: Double?
        var bytesBack: Int?
        /// Where its time went, for calls a proxy timed: seconds before the server, on the way, in the server.
        var split: Split?
        /// The same tool in the window before, as long as this one.
        var before: Before?
        /// Its calls a day, oldest first, for a line.
        var days: [Day]
        /// Where to open the trace of its slowest call, and of its slowest and failed calls (up to five each).
        var slowest: Ref
        var examples: [Ref]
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
        var ok: Bool? = nil
    }

    /// `GET /xray/tools`.
    struct Answer: Codable, Equatable {
        var days: Double
        var since: Date
        var calls: Int
        var tasks: Int
        /// The tasks' time added up, which a tool's critical-path time is a share of.
        var taskSeconds: Double
        /// The agents with tool calls in the window, and the one the stats were narrowed to.
        var agents: [String]
        var agent: String?
        /// How the tools were linked to their steps: "exact", "inferred", "mixed" or "none".
        var links: String
        var tools: [Tool]
    }

    /// One tool call, as its trace row gave it.
    struct Sample {
        var key: String
        var name: String
        var server: String?
        var machine: String?
        var subagent: Bool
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

    /// One session's tool calls, task by task, traced once from its story: what the stats are made of. Kept per
    /// session by `XRaySource`, so a session that hasn't changed isn't traced again.
    struct SessionTools {
        struct Traced {
            /// The task's start, its key ("session#task") and length, and its tool calls.
            var start: Date
            var key: String
            var seconds: Double
            var samples: [Sample]
        }
        var agent: String
        var end: Date
        var tasks: [Traced]
    }

    /// The tool calls of `story`'s tasks; nil for a session that isn't an agent's or ran no tools.
    static func tools(_ story: XRay.Story) -> SessionTools? {
        guard story.session.source == "agent", !story.tools.isEmpty else { return nil }
        var tasks: [SessionTools.Traced] = []
        for task in story.tasks {
            guard let trace = XRay.trace(story, task: task.id) else { continue }
            var out: [Sample] = []
            let hosts = Set(trace.rows.compactMap(\.parent))
            var failedLast: Set<String> = []
            for row in trace.rows.filter({ $0.kind == "tool" }).sorted(by: { $0.start < $1.start }) {
                let key = row.label + "|" + (row.server ?? "")
                let retry = failedLast.contains(key)
                if row.ok == false { failedLast.insert(key) } else if row.running != true { failedLast.remove(key) }
                out.append(Sample(key: key, name: row.label, server: row.server, machine: row.machine,
                                  subagent: hosts.contains(row.id) && trace.rows.contains { $0.parent == row.id && $0.kind == "step" },
                                  agent: story.session.name, session: trace.session,
                                  task: trace.task, start: row.start, seconds: row.seconds, ok: row.running == true ? nil : row.ok,
                                  running: row.running == true, alongside: row.alongside == true, retry: retry,
                                  tokensBack: row.tokensBack, rereads: row.rereads, bytesBack: row.bytesBack,
                                  beforeServer: row.beforeServer, onTheWay: row.onTheWay, inServer: row.inServer, link: row.link))
            }
            tasks.append(SessionTools.Traced(start: task.start, key: "\(trace.session)#\(trace.task)", seconds: trace.seconds, samples: out))
        }
        return SessionTools(agent: story.session.name, end: story.session.end, tasks: tasks)
    }

    /// The tool calls of every task of `stories` that started on or after `since`.
    static func samples(_ stories: [XRay.Story], since: Date) -> (samples: [Sample], tasks: [String: Double]) {
        samples(stories.compactMap(tools), since: since)
    }

    static func samples(_ sessions: [SessionTools], since: Date) -> (samples: [Sample], tasks: [String: Double]) {
        var out: [Sample] = []
        var tasks: [String: Double] = [:]
        for session in sessions {
            for task in session.tasks where task.start >= since {
                tasks[task.key] = task.seconds
                out += task.samples
            }
        }
        return (out, tasks)
    }

    /// The stats of the last `days` before `now`, from stories that reach back twice that far (for `before`).
    static func answer(_ stories: [XRay.Story], days: Double, agent: String? = nil, now: Date = Date()) -> Answer {
        answer(stories.compactMap(tools), days: days, agent: agent, now: now)
    }

    static func answer(_ sessions: [SessionTools], days: Double, agent: String? = nil, now: Date = Date()) -> Answer {
        let since = now.addingTimeInterval(-days * 86_400)
        let agents = Set(sessions.filter { $0.end >= since }.map(\.agent)).sorted()
        let all = samples(sessions.filter { agent == nil || $0.agent == agent }, since: since.addingTimeInterval(-days * 86_400))
        let current = all.samples.filter { $0.start >= since }
        let earlier = Dictionary(grouping: all.samples.filter { $0.start < since }, by: \.key)
        let held = Set(current.map { "\($0.session)#\($0.task)" })
        let tasks = held.count
        let taskSeconds = all.tasks.filter { held.contains($0.key) }.map(\.value).reduce(0, +)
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
            let carried = samples.filter { $0.tokensBack != nil }.compactMap(\.rereads).map(Double.init)
            func ref(_ sample: Sample) -> Ref {
                Ref(session: sample.session, task: sample.task, start: sample.start, seconds: sample.seconds, ok: sample.ok)
            }
            var examples = Array(samples.sorted { $0.seconds > $1.seconds }.prefix(5))
            for sample in samples.filter({ $0.ok == false }).sorted(by: { $0.start > $1.start }).prefix(5)
            where !examples.contains(where: { $0.session == sample.session && $0.start == sample.start }) {
                examples.append(sample)
            }
            tools.append(Tool(name: slow.name, server: slow.server, machine: samples.compactMap(\.machine).first,
                              subagent: samples.contains(where: \.subagent) ? true : nil, agents: Array(Set(samples.map(\.agent))).sorted(),
                              calls: samples.count, failed: failed, running: samples.count - ended.count,
                              success: ended.isEmpty ? 1 : Double(ended.count - failed) / Double(ended.count),
                              median: Stats.percentile(times, 0.5) ?? 0, p90: Stats.percentile(times, 0.9) ?? 0, longest: times.max() ?? 0,
                              seconds: samples.map(\.seconds).reduce(0, +), critical: samples.filter { !$0.alongside }.map(\.seconds).reduce(0, +),
                              retries: samples.filter(\.retry).count,
                              tokensBack: Stats.percentile(backs.map(Double.init), 0.5).map { Int($0.rounded()) },
                              tokensTotal: backs.isEmpty ? nil : backs.reduce(0, +),
                              rereadTokens: backs.isEmpty ? nil : samples.map { ($0.tokensBack ?? 0) * ($0.rereads ?? 0) }.reduce(0, +),
                              rereads: carried.isEmpty ? nil : carried.reduce(0, +) / Double(carried.count),
                              bytesBack: Stats.percentile(bytes, 0.5).map { Int($0.rounded()) }, split: split, before: before, days: line,
                              slowest: ref(slow), examples: examples.map(ref)))
        }
        tools.sort { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.name < $1.name }
        let linked = links.isEmpty ? "none" : links.count > 1 ? "mixed" : links.first!
        return Answer(days: days, since: since, calls: current.count, tasks: tasks, taskSeconds: taskSeconds, agents: agents,
                      agent: agent, links: linked, tools: tools)
    }
}

/// Where the tool stats find their sessions, kept a minute: every task's trace is worked out to make them.
enum ToolStatsSource {
    private static let cache = Locked<[String: (time: Date, answer: ToolStats.Answer)]>([:])
    static let keep: TimeInterval = 60

    @MainActor static func answer(_ scope: MachineScope, days: Double, agent: String? = nil, now: Date = Date()) -> ToolStats.Answer {
        answer(XRaySource.inputs(scope), days: days, agent: agent, now: now)
    }

    /// From inputs gathered on the main line, on whichever line asks (the service asks on its history line).
    static func answer(_ inputs: XRaySource.Inputs, days: Double, agent: String? = nil, now: Date = Date()) -> ToolStats.Answer {
        let days = min(max(days, 0.25), Double(AgentHistoryStore.keepDays))
        let key = "\(inputs.scope)|\(days)|\(agent ?? "")"
        if let kept = cache.with({ $0[key] }), now.timeIntervalSince(kept.time) < keep, now >= kept.time { return kept.answer }
        let reach = min(2 * days, Double(AgentHistoryStore.keepDays))
        let sessions = XRaySource.digests(inputs, days: reach, now: now).compactMap(\.tools)
        let answer = ToolStats.answer(sessions, days: days, agent: agent, now: now)
        cache.with { cache in
            cache = cache.filter { now.timeIntervalSince($0.value.time) < keep }
            cache[key] = (now, answer)
        }
        return answer
    }

    @MainActor private static var weekly: (at: Date, replies: Int, answer: ToolStats.Answer)?
    @MainActor private static var working = false

    /// This machine's tools this week against the week before, for the Doctor and the live agents: worked out again
    /// every ten minutes, or every minute while agents report, on the history line. The answer given is the one
    /// worked out last (none at first: the Doctor asks again within the minute), so the main line never waits.
    @MainActor static func lately(now: Date = Date()) -> ToolStats.Answer {
        let replies = AgentHistoryStore.shared.replies.count
        let fresh = weekly.map { now.timeIntervalSince($0.at) < ($0.replies == replies ? 600 : 60) && now >= $0.at } ?? false
        if !fresh, !working {
            working = true
            let inputs = XRaySource.inputs(.here)
            HistoryWork.queue.async {
                let answer = ToolStats.answer(XRaySource.digests(inputs, days: 14, now: now).compactMap(\.tools), days: 7, now: now)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        weekly = (now, replies, answer)
                        working = false
                    }
                }
            }
        }
        return weekly?.answer ?? ToolStats.answer([ToolStats.SessionTools](), days: 7, now: now)
    }
}
