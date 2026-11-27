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

        // MARK: The rules.
        // ci-bot spends about $1 an hour every hour for four weeks; now $6 this hour from 3x the requests.
        let current = 4_000 * 3600.0
        func hour(_ at: Double, key: String = "ci-bot", requests: Int = 10, prompt: Int = 10_000, cached: Int = 5_000, output: Int = 1_000,
                  spent: Double? = 1, model: String = "claude") -> SpendHour {
            SpendHour(hour: at, key: key, model: model, server: "localhost:4000", requests: requests, prompt: prompt, cached: cached, output: output, spent: spent)
        }
        var history = (1...(28 * 24)).map { hour(current - Double($0) * 3600) }
        let calm = SpendRules.judge(history + [hour(current)], settings: SpendSettings(), names: [:], now: Date(timeIntervalSince1970: current + 1800))
        expect(calm.isEmpty, "a usual hour is no spike: \(calm.map(\.title))")
        history.append(hour(current, requests: 30, prompt: 60_000, cached: 6_000, output: 6_000, spent: 6))
        let found = SpendRules.judge(history, settings: SpendSettings(), names: ["ci-bot": "CI bot"], now: Date(timeIntervalSince1970: current + 1800))
        let spike = found.first { $0.kind == "spike" }
        equal(spike?.title, "Spending spike: CI bot", "a spike, by the key's name")
        equal(spike?.usual, 1, "the usual: the same hour over 4 weeks")
        equal(spike?.text, "CI bot spent $6.00 this hour so far, 6.0× its usual $1.00.", "the sentence")
        let product = (spike?.factors ?? []).reduce(1.0) { $0 * $1.factor }
        expect(abs(product - 6) < 1e-9, "the factors multiply to the jump: \(product)")
        equal(spike?.factors.first?.factor, 3, "3× the requests")
        expect(abs((spike?.factors[1].factor ?? 0) - 2) < 1e-9, "2× the tokens a request")
        expect(spike?.details.contains { $0.hasPrefix("cache hits lost") } == true, "cache hits lost: \(spike?.details ?? [])")
        equal(spike?.who, "100% on claude", "who")
        let louder = SpendRules.judge(history, settings: { var s = SpendSettings(); s.factor = 10; return s }(), names: [:], now: Date(timeIntervalSince1970: current + 1800))
        expect(!louder.contains { $0.kind == "spike" }, "10× isn't reached")
        let floored = SpendRules.judge(history, settings: { var s = SpendSettings(); s.floor = 6; return s }(), names: [:], now: Date(timeIntervalSince1970: current + 1800))
        expect(!floored.contains { $0.kind == "spike" }, "under the dollar floor")
        let few = SpendRules.judge(history, settings: { var s = SpendSettings(); s.fewest = 31; return s }(), names: [:], now: Date(timeIntervalSince1970: current + 1800))
        expect(!few.contains { $0.kind == "spike" }, "too few requests")
        let alert = spike.map { SpendRules.alert($0, machine: "spark") }
        equal(alert?.id, "spend:spike|ci-bot", "the alert's id")
        expect(alert?.body.contains("more requests 3.0×") == true, "the alert says why: \(alert?.body ?? "")")
        let insight = spike.map { SpendRules.insight($0, now: Date()) }
        equal(insight?.kind, "spend", "an Insights finding")
        equal(insight?.evidence.calculated.first?.value, "$1.00", "the usual as evidence")

        // A new key over $5 in its first hour; a cap at 80% and 100%.
        let fresh = [hour(current, key: "key 0badf00d", spent: 7)]
        let newKey = SpendRules.judge(fresh, settings: SpendSettings(), names: [:], now: Date(timeIntervalSince1970: current + 1800)).first
        equal(newKey?.kind, "newKey", "a new key spending")
        expect(SpendRules.judge([hour(current, key: "k", spent: 4)], settings: SpendSettings(), names: [:], now: Date(timeIntervalSince1970: current + 1800)).isEmpty,
               "a new key under $5")
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        var capped = SpendSettings()
        capped.caps = ["ci-bot": 10]
        let day = utc.startOfDay(for: Date(timeIntervalSince1970: current)).timeIntervalSince1970
        let today = (0..<9).map { hour(day + Double($0) * 3600) }
        let warn = SpendRules.judge(today, settings: capped, names: [:], now: Date(timeIntervalSince1970: day + 9 * 3600), calendar: utc).first { $0.kind == "cap" }
        equal(warn?.severity, .warning, "80% of a cap warns")
        expect(warn?.text.contains("max_budget") == true, "and says Tokenmeter can't stop it")
        let full = SpendRules.judge(today + [hour(day + 9 * 3600, spent: 2)], settings: capped, names: [:], now: Date(timeIntervalSince1970: day + 10 * 3600), calendar: utc)
        equal(full.first { $0.kind == "cap" }?.severity, .critical, "100% is Critical")
        let decoded = try? JSONDecoder().decode(SpendSettings.self, from: Data(#"{"factor": 5}"#.utf8))
        equal(decoded?.factor, 5, "settings read back")
        equal(decoded?.floor, 1, "with the rest at their defaults")
    }
}
