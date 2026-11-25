import Foundation

/// Comparing tasks that started alike: grouped only by what was known at the start, compared by model, with the
/// difference in waiting split into more turns and faster turns.
extension Tests {
    static func taskCompare() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func task(_ index: Int, model: String, turns: Int, perTurn: Double, tools: Double, finished: Bool? = true,
                  ask: Int? = 300, context: Int = 9000) -> TaskCompare.Summary {
            let jitter = Double(index % 3) * 0.1
            let modelSeconds = Double(turns) * (perTurn + jitter)
            let key = ["pi", "/w", TaskCompare.band(ask).map(String.init) ?? "?", TaskCompare.band(context).map(String.init) ?? "?", "read"].joined(separator: "|")
            return TaskCompare.Summary(session: "s\(model)\(index)", task: 1, agent: "pi", project: "/w", model: model, server: "localhost:8000",
                                       start: t0.addingTimeInterval(Double(index) * 600), seconds: modelSeconds + tools + jitter,
                                       modelSeconds: modelSeconds, toolSeconds: tools, unseenSeconds: 0, turns: turns, retries: 0,
                                       toolAnswerTokens: 1000, wattHours: modelSeconds * 0.01, finished: finished, askChars: ask,
                                       contextStart: context, firstTool: "read", key: key, alike: "pi in w")
        }
        // "fast" answers each turn in 5 s but takes 10 turns; "steady" takes 10 s a turn and 4 turns.
        let fast = (0..<6).map { task($0, model: "fast", turns: 10, perTurn: 5, tools: 10) }
        let steady = (0..<6).map { task($0, model: "steady", turns: 4, perTurn: 10, tools: 10) }
        let unfinished = task(9, model: "fast", turns: 30, perTurn: 5, tools: 10, finished: false)
        let all = fast + steady + [unfinished]
        let comparison = TaskCompare.compare(all, by: "model", a: "steady", b: "fast")
        equal(comparison.aTasks, 6, "six finished tasks a side")
        equal(comparison.bUnfinished, 1, "the unfinished one counted beside")
        func verdict(_ key: String) -> String? { comparison.figures.first { $0.key == key }?.verdict }
        equal(verdict("wait"), "worse", "you waited longer with fast")
        equal(verdict("perTurn"), "better", "though each turn was faster")
        equal(verdict("turns"), "worse", "because it took more turns")
        expect(comparison.sentence.hasPrefix("fast answered each turn 50% faster but needed 2.5 times the turns, so you waited 21% longer than with steady (6 vs 6 tasks)"),
               "the sentence: \(comparison.sentence)")
        let reverse = TaskCompare.compare(all, by: "model", a: "fast", b: "steady")
        expect(reverse.sentence.hasPrefix("steady took 98% longer each turn but needed only 40% of the turns, so you waited 17% less than with fast"),
               "the other way round: \(reverse.sentence)")
        // Too few: a verdict needs five a side.
        let few = TaskCompare.compare(Array(fast.prefix(3)) + steady, by: "model", a: "steady", b: "fast")
        expect(few.sentence.contains("need five finished tasks each"), "too few to compare: \(few.sentence)")
        // Pairs: one group of alike tasks that both models answered five times or more.
        let pairs = TaskCompare.pairs(all)
        equal(pairs.map { "\($0.a)/\($0.b)" }, ["fast/steady"], "the pair worth comparing")
        // Alike by what was known at the start: a prompt ten times longer is another group.
        let long = task(20, model: "fast", turns: 10, perTurn: 5, tools: 10, ask: 3000)
        let similar = TaskCompare.similar(to: fast[0], among: all + [long])
        equal(similar.tasks.count, 12, "the other alike tasks, whatever model and however they went, the unfinished one too")
        expect(!similar.tasks.contains { $0.session == long.session }, "a much longer prompt isn't alike")
        equal(TaskCompare.band(300), 8, "bands double")
        equal(TaskCompare.bandWords(300, "characters"), "256 to 511 characters", "in words")
        equal(TaskCompare.family("mcp__search__find"), "mcp:search", "a server's tool by its server")
        // The Doctor names the trap.
        let findings = Doctor.turnTraps([comparison])
        equal(findings.first?.title, "A faster model made tasks slower", "the Doctor's finding")
        equal(findings.first?.subject, "fast", "about the faster model")
        expect(findings.first?.evidence.hasPrefix(comparison.sentence) == true, "with the same sentence")
    }
}
