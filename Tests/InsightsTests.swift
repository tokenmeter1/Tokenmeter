import Foundation

/// Insights: a model's own normal, drift from it that lasts, the sensitivity, and a finding's life.
extension Tests {
    static func insights() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func row(_ minutesAgo: Double, speed: Double, firstToken: Double = 0.3, prompt: Int = 2000, cached: Int = 1500,
                 model: String = "qwen3") -> LoggedRequest {
            var r = LoggedRequest(server: "localhost:8080", engine: "llama.cpp", model: model, requests: 1, prompt: prompt,
                                  cached: cached, output: 200, at: now.addingTimeInterval(-minutesAgo * 60))
            r.tokensPerSecond = speed
            r.firstTokenMs = firstToken * 1000
            r.perRequest = true
            return r
        }
        // Over five days of history at a steady 40 tok/s, one request every two hours.
        let history = (0..<64).map { row(Double(7_680 - $0 * 120), speed: 40 + Double($0 % 5) - 2) }
        func detect(_ recent: [LoggedRequest], _ level: InsightSensitivity = .normal, servers: [StatusReport.Server] = [],
                    widened: Set<String> = []) -> Insights.Result {
            Insights.detect(Insights.Input(rows: history + recent, servers: servers, now: now, sensitivity: level, widened: widened))
        }

        // MARK: Steady is quiet.
        let steady = (0..<12).map { row(Double(12 - $0), speed: 40) }
        equal(detect(steady).found.count, 0, "a model at its normal raises nothing")

        // MARK: Slower than its normal, lasting long enough.
        let slow = (0..<12).map { row(Double(12 - $0), speed: 30) }
        let found = detect(slow).found
        let slower = found.first { $0.kind == "slower" }
        expect(slower != nil, "25% slower over 12 requests opens a finding")
        equal(slower?.title, "Slower than its normal by 25%", "it says by how much")
        equal(slower?.evidence.observed.first?.grade, .measured, "the speed now is the engine's own")
        equal(slower?.evidence.calculated.first?.grade, .calculated, "the normal is worked out")
        expect(slower?.evidence.alternatives.isEmpty == false, "and it lists other explanations")
        equal(slower?.source, "anomaly", "a drift from normal")
        equal(slower?.subject, "qwen3 · llama.cpp · localhost:8080", "it names model, engine and server")

        // Too short to count.
        let blip = (0..<3).map { row(Double(3 - $0) * 0.5, speed: 30) }
        equal(detect(blip).found.filter { $0.kind == "slower" }.count, 0, "three quick requests aren't lasting")

        // MARK: Sensitivity: the same drift, three levels.
        let slight = (0..<12).map { row(Double(12 - $0), speed: 36) }
        equal(detect(slight, .conservative).found.count, 0, "10% slower: conservative stays quiet")
        equal(detect(slight, .normal).found.count, 0, "and so does normal")
        equal(detect(slight, .aggressive).found.filter { $0.kind == "slower" }.count, 1, "aggressive notices it")
        equal(detect(slow, .conservative).found.filter { $0.kind == "slower" }.count, 0, "conservative wants it to last longer than 12 requests")
        let longSlow = (0..<25).map { row(Double(25 - $0), speed: 29) }
        equal(detect(longSlow, .conservative).found.filter { $0.kind == "slower" }.count, 1, "27% over 25 requests is enough for conservative")

        // MARK: Still learning: not enough history yet.
        let young = Insights.detect(Insights.Input(rows: Array(history.suffix(20)) + slow, servers: [], now: now, sensitivity: .normal))
        equal(young.found.count, 0, "no finding before the normal is trusted")
        equal(young.learning.first?.needRequests, 30, "it says how much history it needs")
        equal(young.learning.first?.requests, 22, "and how much it has (the oldest of the slow ones count as history)")

        // MARK: Marked normal widens the rule.
        let rule = "slower|localhost:8080|qwen3"
        equal(detect(slow, widened: [rule]).found.filter { $0.kind == "slower" }.count, 0, "25% is within twice the gap")
        let slower2 = (0..<12).map { row(Double(12 - $0), speed: 20) }
        equal(detect(slower2, widened: [rule]).found.filter { $0.kind == "slower" }.count, 1, "50% still opens")

        // MARK: First token and the prompt cache.
        let waits = (0..<12).map { row(Double(12 - $0), speed: 40, firstToken: 0.6) }
        let ft = detect(waits).found.first { $0.kind == "firstToken" }
        expect(ft != nil, "first token twice its normal opens a finding")
        equal(ft?.priority, 2, "and twice the gap is high priority")
        let cold = (0..<12).map { row(Double(12 - $0), speed: 40, cached: 0) }
        equal(detect(cold).found.first { $0.kind == "cache" }?.title, "The prompt cache stopped helping", "the cache going cold is noticed")
        equal(detect(cold).found.first { $0.kind == "cache" }?.evidence.inferred.first?.grade, .inferred, "its cause is a judgment")

        // MARK: Queuing is the engine's fact: it shows even with no history.
        var server = StatusReport.Server(id: "x", engine: "llama.cpp", model: "qwen3", host: "127.0.0.1", port: 8080, status: "online")
        server.deferredRequests = 2; server.slots = 4; server.activeRequests = 4
        let queue = Insights.detect(Insights.Input(rows: [], servers: [server], now: now, sensitivity: .conservative)).found
        equal(queue.first?.title, "Requests are queuing · 4 of 4 slots busy", "a queue shows at every level")
        equal(queue.first?.source, "engine", "as the engine's own fact")

        // MARK: A finding's life.
        guard let open = slower else { return }
        var store = InsightStore.merge([], [open], now: now)
        equal(store.count, 1, "opened")
        let firstID = store[0].id
        expect(firstID.hasPrefix(rule + "@"), "each occurrence has its own id")
        var later = open
        later.updated = now.addingTimeInterval(60)
        later.opened = now.addingTimeInterval(60)
        store = InsightStore.merge(store, [later], now: now.addingTimeInterval(60))
        equal(store.count, 1, "still the same finding while it lasts")
        equal(store[0].id, firstID, "keeping its id")
        equal(store[0].opened, open.opened, "and when it opened")
        store = InsightStore.merge(store, [], now: now.addingTimeInterval(120))
        equal(store[0].state, "resolved", "resolved once the rule stops")
        expect(store[0].resolved != nil, "with when")
        store = InsightStore.merge(store, [later], now: now.addingTimeInterval(180))
        equal(store.filter(\.isOpen).count, 1, "coming back opens a new one")
        equal(Set(store.map(\.id)).count, 2, "with an id of its own")
        let old = InsightStore.merge(store, [], now: now.addingTimeInterval(91 * 86_400))
        equal(old.count, 1, "the one resolved 90 days ago is forgotten")
        equal(old.first?.state, "resolved", "and the open one resolves")
    }
}
