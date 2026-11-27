import Foundation

/// The cost ledger: key fingerprints, hours added up by key and model, Spent and Would Cost kept apart, the price
/// kept per hour, and the answer by key or by model.
extension Tests {
    @MainActor static func spend() {
        // MARK: Keys.
        let fingerprint = SpendLedger.fingerprint(authorization: "Bearer sk-test-123", apiKey: nil)
        equal(fingerprint?.count, 12, "key and 8 hex digits")
        expect(fingerprint?.hasPrefix("key ") == true, "named as a key")
        equal(SpendLedger.fingerprint(authorization: nil, apiKey: "sk-test-123"), fingerprint, "x-api-key gives the same fingerprint")
        expect(fingerprint?.contains("sk-test") == false, "the key itself isn't kept")
        equal(SpendLedger.fingerprint(authorization: "Bearer ", apiKey: ""), nil, "no key, no fingerprint")
        var row = LoggedRequest(server: "localhost:8080", engine: "llama.cpp", model: "qwen", requests: 1, prompt: 1000, cached: 200, output: 100,
                                at: Date(timeIntervalSince1970: 7200 + 60))
        equal(SpendLedger.key(row), DayUsage.unidentified, "no key or client")
        row.client = "pi"
        equal(SpendLedger.key(row), "pi", "the client's name")
        row.key = "key 3f9a2c1b"
        equal(SpendLedger.key(row), "key 3f9a2c1b", "the key first")
        var join = LoggedRequest(server: "s", engine: "e", model: "m", requests: 1, prompt: 1, cached: 0, output: 1)
        var timing = OutsideTiming(server: "s", model: "m", by: "proxy", session: nil, at: Date())
        timing.key = "key 00000001"
        join.join(timing)
        equal(join.key, "key 00000001", "the proxy's fingerprint joins the engine's row")

        // MARK: Hours.
        let price = SpendPrice(CloudModel(id: "qwen/qwen3", name: "Qwen3", input: 1, cachedInput: 0.5, output: 4))
        equal(price.cost(prompt: 1_000_000, cached: 500_000, output: 1_000_000), 0.5 + 0.25 + 4, "the price of tokens")
        var cloud = row
        cloud.model = "claude"
        cloud.key = "ci-bot"
        cloud.spent = 0.25
        var cloud2 = cloud
        cloud2.time += 120
        cloud2.spent = 0.5
        var later = row
        later.time += 3600
        let hours = SpendLedger.hours([row, cloud, cloud2, later], from: 0, to: 20_000) { $0 == "qwen" ? price : nil }
        equal(hours.count, 3, "an hour per key, model and server")
        let local = hours.first { $0.model == "qwen" && $0.hour == 7200 }
        equal(local?.spent, nil, "a local model spent nothing reported")
        equal(local?.wouldCost, price.cost(prompt: 1000, cached: 200, output: 100), "but would cost its twin's price")
        equal(local?.price, price, "the price kept with the hour")
        let paid = hours.first { $0.model == "claude" }
        equal(paid?.requests, 2, "two requests")
        equal(paid?.spent, 0.75, "the reported spend added up")
        equal(paid?.wouldCost, nil, "real money has no calculation beside it")
        equal(SpendLedger.hours([row], from: 0, to: 7200) { _ in price }.count, 0, "the end of the span is left out")

        // MARK: The answer.
        let now = Date(timeIntervalSince1970: 12_000)
        let byKey = SpendAnswer.make(hours, span: 24, by: "key", names: ["key 3f9a2c1b": "Laptop"], machine: "spark", priced: "", changes: [], now: now)
        equal(byKey.rows.map(\.name), ["ci-bot", "Laptop"], "most money first, keys by their names")
        equal(byKey.rows.last?.key, "key 3f9a2c1b", "the key kept beside its name")
        equal(byKey.rows.last?.requests, 2, "both of its hours")
        equal(byKey.spent, 0.75, "spent in total")
        expect(abs((byKey.wouldCost ?? 0) - 2 * price.cost(prompt: 1000, cached: 200, output: 100)) < 1e-12, "would cost in total, never added to spent")
        equal(byKey.hourly.count, 2, "two hours")
        let byModel = SpendAnswer.make(hours, span: 24, by: "model", names: ["key 3f9a2c1b": "Laptop"], machine: "spark", priced: "", changes: [], now: now)
        equal(byModel.rows.map(\.name), ["claude", "qwen"], "by model")
        equal(byModel.rows.last?.with, ["Laptop"], "the keys that used it, by name")
        let change = SpendPriceChange(time: 0, id: "qwen/qwen3", before: price,
                                      after: SpendPrice(CloudModel(id: "qwen/qwen3", name: "Qwen3", input: 2, cachedInput: 0.5, output: 4)))
        equal(change.text, "qwen/qwen3: $1 → $2 a million prompt tokens", "a price change in words")
    }
}
