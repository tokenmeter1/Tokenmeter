import Foundation

/// Comparing tasks, not engines: groups of tasks that looked alike when they started, told apart by the model (or the
/// engine) that answered them, with the difference in how long you waited split into "more turns" and "faster
/// turns". Tasks are grouped only by what was known at their start (the agent, the project, the length of your
/// prompt, the context it started with and the first tool it ran), never by how they went, so a model that needed
/// more turns can't be hidden by the grouping. Organic tasks aren't a controlled test: the answer says "suggests".
enum TaskCompare {
    /// One finished or unfinished task, as compared.
    struct Summary: Codable, Equatable {
        var session: String
        var task: Int
        var agent: String
        var project: String?
        /// The model and the server that did most of its model time.
        var model: String
        var server: String
        var start: Date
        /// How long you waited: the task's whole time.
        var seconds: Double
        var modelSeconds: Double
        var toolSeconds: Double
        var unseenSeconds: Double
        var turns: Int
        var retries: Int
        var toolAnswerTokens: Int
        var wattHours: Double?
        var finished: Bool?
        var askChars: Int?
        var contextStart: Int
        var firstTool: String?
        /// The group of tasks it is like (see `key`), and the same in words.
        var key: String
        var alike: String

        var perTurn: Double? { turns > 0 ? modelSeconds / Double(turns) : nil }
    }

    /// Doubling bands: 1 for 1, 2 to 3, 4 to 7, …
    static func band(_ value: Int?) -> Int? {
        guard let value, value > 0 else { return nil }
        return Int(log2(Double(value)).rounded(.down))
    }

    static func bandWords(_ value: Int?, _ unit: String) -> String {
        guard let band = band(value) else { return "\(unit) not known" }
        let low = 1 << band, high = (1 << (band + 1)) - 1
        func short(_ n: Int) -> String { n >= 1000 ? String(format: "%.0fk", Double(n) / 1000) : "\(n)" }
        return "\(short(low)) to \(short(high)) \(unit)"
    }

    /// What kind of tool a name is: a server's tool by its server, else the tool's own name.
    static func family(_ tool: String?) -> String? {
        guard let tool, !tool.isEmpty else { return nil }
        if let split = MCPTools.split(tool: tool, servers: []) { return "mcp:" + split.server }
        return tool.lowercased()
    }

    static func summaries(_ story: XRay.Story) -> [Summary] {
        story.tasks.map { task in
            let inside = story.calls.filter { $0.end >= task.start.addingTimeInterval(-1) && $0.start <= task.end.addingTimeInterval(1) }
            var byModel: [String: Double] = [:], byServer: [String: Double] = [:]
            for call in inside {
                byModel[call.model, default: 0] += max(call.seconds, 0.001)
                byServer[call.server, default: 0] += max(call.seconds, 0.001)
            }
            func top(_ counts: [String: Double]) -> String {
                counts.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key ?? ""
            }
            let wait = task.breakdown
            let first = story.tools.filter { $0.start >= task.start.addingTimeInterval(-1) && $0.start <= task.end }.min { $0.start < $1.start }?.name
            let receipt = task.receipt
            let contextStart = receipt?.contextStart ?? inside.first?.prompt ?? 0
            let agent = story.session.name, project = story.session.project
            let key = [agent, project ?? "", band(task.askChars).map(String.init) ?? "?", band(contextStart).map(String.init) ?? "?",
                       family(first) ?? "-"].joined(separator: "|")
            var words = [project.map { "\(agent) in \(($0 as NSString).lastPathComponent)" } ?? agent]
            if task.askChars != nil { words.append("a prompt of " + bandWords(task.askChars, "characters")) }
            words.append("starting with " + bandWords(contextStart, "tokens") + " of context")
            words.append(first.map { "first tool \(family($0) ?? $0)" } ?? "no tool first")
            return Summary(session: story.session.id, task: task.id, agent: agent, project: project, model: top(byModel),
                           server: top(byServer), start: task.start, seconds: wait?.seconds ?? task.seconds,
                           modelSeconds: wait?.seconds("model") ?? task.modelSeconds,
                           toolSeconds: wait?.toolSeconds ?? task.toolSeconds, unseenSeconds: wait?.seconds("unseen") ?? task.otherSeconds,
                           turns: task.calls, retries: (receipt?.modelRetries ?? task.retries) + (receipt?.toolReruns ?? 0),
                           toolAnswerTokens: receipt?.toolAnswerTokens ?? 0, wattHours: task.energyWh, finished: task.finished,
                           askChars: task.askChars, contextStart: contextStart, firstTool: first, key: key,
                           alike: words.joined(separator: ", "))
        }
    }

    // MARK: Similar tasks

    struct Similar: Codable, Equatable {
        var task: Summary
        /// Why they count as alike, in words.
        var alike: String
        var tasks: [Summary]
    }

    /// The tasks like `task`, newest first.
    static func similar(to task: Summary, among all: [Summary]) -> Similar {
        Similar(task: task, alike: task.alike,
                tasks: all.filter { $0.key == task.key && !($0.session == task.session && $0.task == task.task) }.sorted { $0.start > $1.start })
    }

    // MARK: Comparing two groups

    struct Figure: Codable, Equatable {
        var key: String
        var label: String
        var a: Double?
        var b: Double?
        /// "better", "worse" or "same" for B against A, "few" with fewer than five tasks a side, "shown" when not judged.
        var verdict: String
    }

    struct Comparison: Codable, Equatable {
        /// "model" or "engine", and the two sides' names.
        var by: String
        var a: String
        var b: String
        var aTasks: Int
        var bTasks: Int
        var aUnfinished: Int
        var bUnfinished: Int
        var figures: [Figure]
        /// The one sentence: what made the difference in how long you waited.
        var sentence: String
        var notes: [String]
    }

    static func median(_ values: [Double]) -> Double? { Stats.percentile(values, 0.5) }

    /// B against A. Only finished tasks are compared; unfinished ones are counted beside.
    static func compare(_ all: [Summary], by: String, a: String, b: String) -> Comparison {
        func side(_ name: String) -> [Summary] { all.filter { (by == "engine" ? $0.server : $0.model) == name } }
        let sideA = side(a), sideB = side(b)
        let doneA = sideA.filter { $0.finished != false }, doneB = sideB.filter { $0.finished != false }
        func figure(_ key: String, _ label: String, lowerIsBetter: Bool = true, judged: Bool = true, _ value: (Summary) -> Double?) -> Figure {
            let xs = doneA.compactMap(value), ys = doneB.compactMap(value)
            return Figure(key: key, label: label, a: median(xs), b: median(ys),
                          verdict: judged ? PhaseHistory.verdict(xs, ys, lowerIsBetter: lowerIsBetter) : "shown")
        }
        let figures = [
            figure("wait", "You waited per task") { $0.seconds },
            figure("model", "Model time per task") { $0.modelSeconds },
            figure("tools", "Tool time per task") { $0.toolSeconds },
            figure("unseen", "Not seen per task", judged: false) { $0.unseenSeconds },
            figure("turns", "Turns per task") { Double($0.turns) },
            figure("perTurn", "Seconds per turn") { $0.perTurn },
            figure("retries", "Retries per task") { Double($0.retries) },
            figure("toolAnswers", "Tokens from tool answers", judged: false) { Double($0.toolAnswerTokens) },
            figure("energy", "Own energy per task (Wh)") { $0.wattHours },
        ]
        return Comparison(by: by, a: a, b: b, aTasks: doneA.count, bTasks: doneB.count,
                          aUnfinished: sideA.count - doneA.count, bUnfinished: sideB.count - doneB.count,
                          figures: figures, sentence: sentence(figures, a: a, b: b, aCount: doneA.count, bCount: doneB.count),
                          notes: [
                            "Tasks count as alike only by what was known when they started, never by how they went. They weren't run as a test, so a difference suggests a cause rather than proves one.",
                            "Unfinished tasks are counted beside, not compared. Tokenmeter doesn't judge the answers' quality.",
                          ])
    }

    /// "qwen3-fast answered each turn 38% faster but needed 2.1 times the turns, so you waited 24% longer (12 vs 9
    /// tasks)." Model time is turns times seconds a turn, so its difference splits into the two, each measured
    /// against the average of the other.
    static func sentence(_ figures: [Figure], a: String, b: String, aCount: Int, bCount: Int) -> String {
        func value(_ key: String) -> Figure? { figures.first { $0.key == key } }
        let counts = "(\(bCount) vs \(aCount) tasks)"
        guard let wait = value("wait"), let waitA = wait.a, let waitB = wait.b, waitA > 0 else {
            return "\(b) and \(a) need five finished tasks each that started alike to be compared."
        }
        if wait.verdict == "few" { return "\(b) and \(a) need five finished tasks each that started alike to be compared \(counts)." }
        let change = (waitB - waitA) / waitA
        let waited = wait.verdict == "same" ? "you waited about as long" : change > 0
            ? "you waited \(percent(change)) longer" : "you waited \(percent(-change)) less"
        var why: [String] = []
        if let turns = value("turns"), let ta = turns.a, let tb = turns.b, ta > 0, turns.verdict != "same", turns.verdict != "few" {
            why.append(tb > ta ? "needed \(times(tb / ta)) the turns" : "needed only \(percent(tb / ta)) of the turns")
        }
        if let per = value("perTurn"), let pa = per.a, let pb = per.b, pa > 0, per.verdict != "same", per.verdict != "few" {
            why.insert(pb < pa ? "answered each turn \(percent((pa - pb) / pa)) faster" : "took \(percent((pb - pa) / pa)) longer each turn", at: 0)
        }
        if let tools = value("tools"), tools.verdict == "worse" || tools.verdict == "better", let ta = tools.a, let tb = tools.b {
            why.append("spent \(DigDeeper.duration(abs(tb - ta))) \(tb > ta ? "more" : "less") in tools")
        }
        guard !why.isEmpty else { return "With \(b), \(waited) than with \(a) \(counts)." }
        // "faster but more turns" pulls two ways; "slower and more turns" the same way.
        let faster = why.contains { $0.hasSuffix("faster") }, slower = why.contains { $0.hasSuffix("each turn") }
        let more = why.contains { $0.hasSuffix("times the turns") }, fewer = why.contains { $0.hasSuffix("% of the turns") }
        let mixed = (faster && more) || (slower && fewer)
        let joined = why.count == 1 ? why[0] : why.dropLast().joined(separator: ", ") + (mixed ? " but " : " and ") + why.last!
        return "\(b) \(joined), so \(waited) than with \(a) \(counts)."
    }

    static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }
    static func times(_ ratio: Double) -> String { String(format: ratio >= 10 ? "%.0f times" : "%.1f times", ratio) }

    // MARK: Pairs worth comparing

    /// Each group of alike tasks with two models that both have five finished tasks: the pair compared.
    static func pairs(_ all: [Summary]) -> [(key: String, a: String, b: String)] {
        var found: [(String, String, String)] = []
        for (key, tasks) in Dictionary(grouping: all.filter { $0.finished != false }, by: \.key) {
            let models = Dictionary(grouping: tasks, by: \.model).filter { $0.value.count >= PhaseHistory.fewRequests }
            let names = models.keys.sorted()
            for (index, a) in names.enumerated() { for b in names[(index + 1)...] { found.append((key, a, b)) } }
        }
        return found.sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
    }
}

/// Where the comparisons find their tasks: the sessions of the last days, as the Sessions page tells them.
enum TaskCompareSource {
    struct Side: Codable, Equatable {
        var name: String
        var tasks: Int
    }

    struct Pair: Codable, Equatable {
        var alike: String
        var a: String
        var b: String
    }

    /// `GET /xray/compare`: the models (or engines) that answered tasks lately, the groups of alike tasks two
    /// models both answered, and the comparison asked for (or the first such pair).
    struct Answer: Codable, Equatable {
        var days: Double
        var by: String
        var sides: [Side]
        var pairs: [Pair]
        var comparison: TaskCompare.Comparison?
    }

    static func summaries(_ inputs: XRaySource.Inputs, days: Double) -> [TaskCompare.Summary] {
        let days = min(max(days, 0.25), Double(AgentHistoryStore.keepDays))
        return XRaySource.digests(inputs, days: days).flatMap(\.summaries)
    }

    static func summaries(_ scope: MachineScope, days: Double, now: Date = Date()) -> [TaskCompare.Summary] {
        XRaySource.summaries(scope, days: days, now: now)
    }

    static func compare(_ scope: MachineScope, days: Double, by: String, a: String?, b: String?, key: String?) -> Answer {
        compare(summaries(scope, days: days), days: days, by: by, a: a, b: b, key: key)
    }

    static func similar(_ scope: MachineScope, session: String, task: Int, days: Double) -> TaskCompare.Similar? {
        let all = summaries(scope, days: days)
        guard let found = all.first(where: { $0.session == session && $0.task == task }) else { return nil }
        return TaskCompare.similar(to: found, among: all)
    }

    /// From inputs gathered on the main line, on whichever line asks (the service asks on its history line).
    static func compare(_ inputs: XRaySource.Inputs, days: Double, by: String, a: String?, b: String?, key: String?) -> Answer {
        compare(summaries(inputs, days: days), days: days, by: by, a: a, b: b, key: key)
    }

    /// The comparison, from the tasks' summaries.
    static func compare(_ all: [TaskCompare.Summary], days: Double, by: String, a: String?, b: String?, key: String?) -> Answer {
        let by = by == "engine" ? "engine" : "model"
        let alike = all.filter { $0.finished != false }
        func name(_ task: TaskCompare.Summary) -> String { by == "engine" ? task.server : task.model }
        var counts: [String: Int] = [:]
        for task in alike { counts[name(task), default: 0] += 1 }
        let sides = counts.map { Side(name: $0.key, tasks: $0.value) }.sorted { $0.tasks != $1.tasks ? $0.tasks > $1.tasks : $0.name < $1.name }
        let pairs = TaskCompare.pairs(all).map { pair in
            Pair(alike: all.first { $0.key == pair.key }?.alike ?? "", a: pair.a, b: pair.b)
        }
        var comparison: TaskCompare.Comparison?
        // Alike tasks only: those of the group asked for, else of the first group two models both answered.
        let group = key ?? (a == nil ? TaskCompare.pairs(all).first?.key : nil)
        let pool = group.map { key in all.filter { $0.key == key } } ?? all
        if let a, let b {
            comparison = TaskCompare.compare(pool, by: by, a: a, b: b)
        } else if let first = TaskCompare.pairs(all).first {
            // Told from the side of the model that answered each turn faster: that's the story worth reading.
            let pool = all.filter { $0.key == first.key }
            let one = TaskCompare.compare(pool, by: "model", a: first.a, b: first.b)
            let perTurn = one.figures.first { $0.key == "perTurn" }?.verdict
            comparison = perTurn == "worse" ? TaskCompare.compare(pool, by: "model", a: first.b, b: first.a) : one
        }
        return Answer(days: days, by: by, sides: sides, pairs: pairs, comparison: comparison)
    }

    static func similar(_ inputs: XRaySource.Inputs, session: String, task: Int, days: Double) -> TaskCompare.Similar? {
        let all = summaries(inputs, days: days)
        guard let found = all.first(where: { $0.session == session && $0.task == task }) else { return nil }
        return TaskCompare.similar(to: found, among: all)
    }

    @MainActor private static var cached: (at: Date, replies: Int, found: [TaskCompare.Comparison])?
    @MainActor private static var working = false

    /// Pairs where the model that answered each turn faster made you wait longer: for the Doctor, worked out at most
    /// every ten minutes, or after a minute when agents have reported more, on the history line. The answer given
    /// is the one worked out last (none at first: the Doctor asks again within the minute), so the main line
    /// never waits.
    @MainActor static func turnTraps(now: Date = Date()) -> [TaskCompare.Comparison] {
        let replies = AgentHistoryStore.shared.replies.count
        if let cached, now.timeIntervalSince(cached.at) < (cached.replies == replies ? 600 : 60) { return cached.found }
        if !working {
            working = true
            HistoryWork.queue.async {
                let found = traps(summaries(.here, days: 7, now: now))
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        cached = (now, replies, found)
                        working = false
                    }
                }
            }
        }
        return cached?.found ?? []
    }

    static func traps(_ all: [TaskCompare.Summary]) -> [TaskCompare.Comparison] {
        var found: [TaskCompare.Comparison] = []
        for pair in TaskCompare.pairs(all) {
            let pool = all.filter { $0.key == pair.key }
            for (a, b) in [(pair.a, pair.b), (pair.b, pair.a)] {
                let comparison = TaskCompare.compare(pool, by: "model", a: a, b: b)
                func verdict(_ key: String) -> String? { comparison.figures.first { $0.key == key }?.verdict }
                if verdict("wait") == "worse", verdict("perTurn") == "better" { found.append(comparison) }
            }
        }
        return found
    }
}
