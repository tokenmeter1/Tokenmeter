import Foundation

/// How requests ended: what each finish reason counts as, the Reliability card's tally, and the finding when a
/// model's share of troubled endings rises above its own normal.
extension Tests {
    static func reliability() {
        // MARK: What a finish reason means.
        equal(Endings.kind(of: "stop"), .finished, "stop is finished")
        equal(Endings.kind(of: "tool_calls"), .finished, "so is a tool call")
        equal(Endings.kind(of: "end_turn"), .finished, "and Anthropic's end of turn")
        equal(Endings.kind(of: "length"), .cut, "length is cut off")
        equal(Endings.kind(of: " MAX_TOKENS "), .cut, "whatever its case and spaces")
        equal(Endings.kind(of: "aborted"), .aborted, "aborted")
        equal(Endings.kind(of: "error"), .failed, "error is failed")
        equal(Endings.kind(of: "timeout"), .failed, "and so is a timeout")
        equal(Endings.kind(of: ""), nil, "an empty reason says nothing")
        equal(Endings.kind(of: nil), nil, "nor does a missing one")
        equal(Endings.percent(0), "0%", "nothing troubled")
        equal(Endings.percent(0.032), "3.2%", "a small share keeps a decimal")
        equal(Endings.percent(0.25), "25%", "a large one doesn't")

        // MARK: The tally.
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func row(_ minutesAgo: Double, _ finish: String?, model: String = "qwen3", client: String? = "pi") -> LoggedRequest {
            var r = LoggedRequest(server: "localhost:8080", engine: "llama.cpp", model: model, requests: 1, prompt: 1000,
                                  cached: 0, output: 200, at: now.addingTimeInterval(-minutesAgo * 60))
            r.finish = finish
            r.client = client
            r.tokensPerSecond = 40
            r.perRequest = true
            return r
        }
        var tally = ReliabilityTally()
        for finish in ["stop", "stop", "stop", "length", "aborted", "error", nil] { tally.add(row(5, finish)) }
        tally.add(row(5, "length", model: "gemma", client: nil))
        tally.add(row(3 * 1440, "stop"))
        let card = tally.result
        equal(card.requests, 9, "every request is counted")
        equal(card.all.known, 8, "the one without a reason is left out of the shares")
        equal(card.all.troubled, 4, "cut, aborted, failed and the other model's cut")
        equal(card.all.share, 0.5, "half didn't finish on their own")
        equal(card.days.count, 2, "two days")
        expect(card.days.first.map { $0.id < card.days[1].id } == true, "in order")
        equal(card.models.map(\.id), ["qwen3", "gemma"], "the model with the most troubled endings first")
        equal(card.clients.first?.id, "pi", "and the client")
        expect(card.said.hasPrefix("50% of 8 answers didn't finish on their own: 2 cut off at the length limit, 1 aborted, 1 failed"), "said in a sentence: \(card.said)")
        expect(card.said.contains("of 9"), "with how many it covers")
        equal(Reliability().said, "No requests in this range.", "an empty range says so")
        var silent = ReliabilityTally()
        silent.add(row(1, nil))
        expect(silent.result.said.contains("says how it ended"), "a range without reasons says that, not 0%")

        // MARK: The finding.
        // Over five days of history, one request every two hours, one in thirty-two cut off.
        let history = (0..<64).map { row(Double(7_680 - $0 * 120), $0 % 32 == 5 ? "length" : "stop") }
        func found(_ recent: [LoggedRequest], _ level: InsightSensitivity = .normal, widened: Set<String> = []) -> Insight? {
            Insights.detect(Insights.Input(rows: history + recent, servers: [], now: now, sensitivity: level, widened: widened))
                .found.first { $0.kind == "endings" }
        }
        let fine = (0..<12).map { row(Double(12 - $0) * 0.5, "stop") }
        expect(found(fine) == nil, "all finished: nothing to say")
        let cut = (0..<12).map { row(Double(12 - $0) * 0.5, $0 % 3 == 0 ? "length" : "stop") }
        let finding = found(cut)
        expect(finding != nil, "a third cut off against 3% usually opens a finding")
        equal(finding?.title, "More requests end badly: 33%", "it says the share")
        equal(finding?.priority, 2, "a quarter or more is high priority, which the Insights alert speaks up for")
        expect(finding?.summary.hasPrefix("4 of the last 12 requests") == true, "and the count: \(finding?.summary ?? "")")
        expect(finding?.evidence.inferred.first?.value.contains("length limit") == true, "the likely factor follows the commonest ending")
        equal(finding?.evidence.observed.first?.grade, .measured, "the endings are the engine's own")
        let failing = (0..<12).map { row(Double(12 - $0) * 0.5, $0 % 4 == 0 ? "error" : "stop") }
        expect(found(failing)?.evidence.inferred.first?.value.contains("error") == true, "failures are named as such")
        let few = (0..<12).map { row(Double(12 - $0) * 0.5, $0 < 2 ? "aborted" : "stop") }
        expect(found(few) == nil, "two aborted requests are not a pattern")
        let some = (0..<20).map { row(Double(20 - $0) * 0.5, $0 % 5 == 0 ? "aborted" : "stop") }
        equal(found(some)?.priority, 1, "a fifth is worth knowing")
        expect(found(some, widened: ["endings|localhost:8080|qwen3"]) == nil, "and marked normal it needs twice the gap")
        let unsaid = (0..<12).map { row(Double(12 - $0) * 0.5, $0 % 3 == 0 ? "length" : nil) }
        expect(found(unsaid) == nil, "four endings known out of twelve requests are too few to judge")
        // A model whose history never said how requests ended has no normal to rise above.
        let mute = (0..<64).map { row(Double(7_680 - $0 * 120), nil, model: "mute") } + (0..<12).map { row(Double(12 - $0) * 0.5, "length", model: "mute") }
        expect(Insights.detect(Insights.Input(rows: mute, servers: [], now: now, sensitivity: .normal)).found.first { $0.kind == "endings" } == nil,
               "no finding without a normal")
    }
}
