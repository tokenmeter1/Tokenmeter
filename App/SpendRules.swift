import Foundation

/// The cost rules' settings (`spendRules`): how far above its usual an hour must run to be a spike, the
/// dollars a new key may spend in its first hour, each key's daily cap, and whether they alert.
struct SpendSettings: Codable, Equatable, Sendable {
    /// A spike is at least `factor` times the usual and `floor` dollars above it, over `fewest` requests or more.
    var factor: Double = 3
    var floor: Double = 1
    var fewest: Int = 10
    /// A key never seen before that spends more than this in its first hour.
    var newKey: Double = 5
    /// Dollars a day per key; a cap only warns (Tokenmeter can't stop spending).
    var caps: [String: Double] = [:]
    var alert: Bool = true

    static let key = "spendRules"
    static let factors: [Double] = [2, 3, 5]

    static var current: SpendSettings {
        guard let data = Prefs.defaults.data(forKey: key), let saved = try? JSONDecoder().decode(SpendSettings.self, from: data) else { return SpendSettings() }
        return saved
    }

    func save() {
        Prefs.defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
        Prefs.defaults.synchronize()
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        factor = try container.decodeIfPresent(Double.self, forKey: .factor) ?? 3
        floor = try container.decodeIfPresent(Double.self, forKey: .floor) ?? 1
        fewest = try container.decodeIfPresent(Int.self, forKey: .fewest) ?? 10
        newKey = try container.decodeIfPresent(Double.self, forKey: .newKey) ?? 5
        caps = try container.decodeIfPresent([String: Double].self, forKey: .caps) ?? [:]
        alert = try container.decodeIfPresent(Bool.self, forKey: .alert) ?? true
    }
}

/// Something the cost rules noticed: a spike, a new key spending, or a daily cap reached, with what made it.
struct SpendNotice: Codable, Equatable, Identifiable, Sendable {
    /// One part of a spike: "more requests" 2.1×. The factors multiply to the whole jump.
    struct Factor: Codable, Equatable, Sendable {
        var name: String
        var factor: Double
    }

    /// "spike|ci-bot", "newKey|key 3f9a2c1b", "cap|ci-bot|2026-11-26": the same while it lasts.
    var id: String
    /// "spike", "newKey" or "cap".
    var kind: String
    var key: String
    /// The key's name, or the key.
    var name: String
    var severity: AlertSeverity
    var title: String
    var text: String
    /// Dollars in the hour (or the day, for a cap), and the usual hour's; reported when an engine said them,
    /// else calculated at the cloud twin's price.
    var money: Double
    var usual: Double?
    var reported: Bool
    var factors: [Factor] = []
    /// What else describes the jump: longer prompts, longer answers, cache hits lost, a price change.
    var details: [String] = []
    /// "78% on claude-sonnet".
    var who: String?
}

/// The cost rules, on the ledger's hours. Pure, so the tests can give them any history.
enum SpendRules {
    /// The money an hour is judged by: what was reported where an engine said, else what it would cost.
    static func money(_ hour: SpendHour) -> Double { (hour.spent ?? 0) > 0 ? hour.spent ?? 0 : hour.wouldCost ?? 0 }

    /// One key's hour: every model added up.
    struct KeyHour: Equatable {
        var hour: Double
        var money = 0.0
        var reported = false
        var requests = 0
        var prompt = 0
        var cached = 0
        var output = 0
        /// Money by model.
        var models: [String: Double] = [:]
        /// The price per million prompt tokens each costed model was at.
        var prices: [String: Double] = [:]

        var tokens: Int { prompt + output }
    }

    static func byKey(_ hours: [SpendHour]) -> [String: [Double: KeyHour]] {
        var keys: [String: [Double: KeyHour]] = [:]
        for entry in hours {
            var hour = keys[entry.key]?[entry.hour] ?? KeyHour(hour: entry.hour)
            let money = Self.money(entry)
            hour.money += money
            hour.reported = hour.reported || (entry.spent ?? 0) > 0
            hour.requests += entry.requests
            hour.prompt += entry.prompt
            hour.cached += entry.cached
            hour.output += entry.output
            hour.models[entry.model, default: 0] += money
            if let price = entry.price { hour.prices[entry.model] = price.input }
            keys[entry.key, default: [:]][entry.hour] = hour
        }
        return keys
    }

    /// The usual hour for `hour`: the median of the same hour of the week over the last 4 weeks (an hour with no
    /// use counts as $0) when at least 2 of them had use; else the median of every hour with use in the last 7
    /// days before it. Nil without any history.
    static func usual(_ hours: [Double: KeyHour], at hour: Double) -> KeyHour? {
        let weekly = (1...4).map { hours[hour - Double($0) * 7 * 86_400] ?? KeyHour(hour: hour - Double($0) * 7 * 86_400) }
        if weekly.filter({ $0.requests > 0 }).count >= 2 { return median(weekly) }
        let lately = hours.values.filter { $0.hour < hour - 3600 && $0.hour >= hour - 7 * 86_400 && $0.requests > 0 }
        return lately.isEmpty ? nil : median(lately)
    }

    /// The hour whose money is the median (the lower middle for an even count), so its tokens explain it too.
    static func median(_ hours: [KeyHour]) -> KeyHour? {
        let sorted = hours.sorted { $0.money < $1.money || ($0.money == $1.money && $0.hour < $1.hour) }
        return sorted.isEmpty ? nil : sorted[(sorted.count - 1) / 2]
    }

    /// The jump from `usual` to `now` in factors that multiply to it: more requests, more tokens a request, and
    /// price, cache and mix (what is left). Plus what describes it without being a factor.
    static func explain(_ now: KeyHour, usual: KeyHour) -> (factors: [SpendNotice.Factor], details: [String]) {
        guard usual.money > 0, usual.requests > 0, now.requests > 0, now.money > 0 else { return ([], []) }
        let total = now.money / usual.money
        let requests = Double(now.requests) / Double(usual.requests)
        let perRequest = usual.tokens > 0 && now.tokens > 0 ? (Double(now.tokens) / Double(now.requests)) / (Double(usual.tokens) / Double(usual.requests)) : 1
        let rest = total / requests / perRequest
        var factors = [SpendNotice.Factor(name: "more requests", factor: requests),
                       SpendNotice.Factor(name: "more tokens a request", factor: perRequest),
                       SpendNotice.Factor(name: "price, cache and model mix", factor: rest)]
        for index in factors.indices where factors[index].factor < 1 { factors[index].name = factors[index].name.replacingOccurrences(of: "more", with: "fewer") }
        var details: [String] = []
        func ratio(_ a: Double, _ b: Double) -> Double? { b > 0 && a > 0 ? a / b : nil }
        if let prompt = ratio(Double(now.prompt) / Double(now.requests), Double(usual.prompt) / Double(usual.requests)), abs(prompt - 1) >= 0.2 {
            details.append(String(format: "prompts %@ (%.1f×)", prompt > 1 ? "longer" : "shorter", prompt))
        }
        if let answer = ratio(Double(now.output) / Double(now.requests), Double(usual.output) / Double(usual.requests)), abs(answer - 1) >= 0.2 {
            details.append(String(format: "answers %@ (%.1f×)", answer > 1 ? "longer" : "shorter", answer))
        }
        if now.prompt > 0, usual.prompt > 0 {
            let was = Double(usual.cached) / Double(usual.prompt), share = Double(now.cached) / Double(now.prompt)
            if was - share >= 0.15 { details.append(String(format: "cache hits lost: %.0f%% of the prompt read from cache, usually %.0f%%", share * 100, was * 100)) }
        }
        for (model, price) in now.prices.sorted(by: { $0.key < $1.key }) {
            if let before = usual.prices[model], before > 0, abs(price / before - 1) >= 0.05 {
                details.append(String(format: "%@'s price changed %.1f×", model, price / before))
            }
        }
        return (factors, details)
    }

    /// What the rules find now: spikes in the current or the last closed hour, keys new this hour or the last
    /// spending over the floor, and caps reached today.
    static func judge(_ hours: [SpendHour], settings: SpendSettings, names: [String: String], now: Date,
                      calendar: Calendar = .current) -> [SpendNotice] {
        let current = (now.timeIntervalSince1970 / 3600).rounded(.down) * 3600
        var notices: [SpendNotice] = []
        for (key, keyHours) in byKey(hours).sorted(by: { $0.key < $1.key }) {
            let name = names[key] ?? key
            let first = keyHours.keys.min() ?? current
            // A key that is new: its first hour is this one or the last.
            if first >= current - 3600 {
                let spent = keyHours.values.reduce(0) { $0 + $1.money }
                if spent > settings.newKey {
                    let reported = keyHours.values.contains { $0.reported }
                    notices.append(SpendNotice(id: "newKey|\(key)", kind: "newKey", key: key, name: name, severity: .warning,
                                               title: "New key spending: \(name)",
                                               text: "\(name) was first seen \(first == current ? "this hour" : "last hour") and has \(reported ? "spent" : "used what would cost") \(dollars(spent)) since, over the \(dollars(settings.newKey)) a new key may.",
                                               money: spent, usual: nil, reported: reported, who: who(keyHours.values.reduce(into: KeyHour(hour: first)) { total, hour in
                                                   for (model, money) in hour.models { total.models[model, default: 0] += money }
                                                   total.money += hour.money
                                               })))
                }
            } else {
                // A spike: the hour running now (so far) or the last closed one, against its usual.
                for hour in [current, current - 3600] {
                    guard let now = keyHours[hour], now.requests >= settings.fewest, let usual = usual(keyHours, at: hour) else { continue }
                    guard now.money >= usual.money * settings.factor, now.money >= usual.money + settings.floor else { continue }
                    let (factors, details) = explain(now, usual: usual)
                    let times = usual.money > 0 ? String(format: "%.1f× its usual %@", now.money / usual.money, dollars(usual.money)) : "with almost nothing usual"
                    notices.append(SpendNotice(id: "spike|\(key)", kind: "spike", key: key, name: name, severity: .warning,
                                               title: "Spending spike: \(name)",
                                               text: "\(name) \(now.reported ? "spent" : "would have cost") \(dollars(now.money)) \(hour == current ? "this hour so far" : "in the last hour"), \(times).",
                                               money: now.money, usual: usual.money, reported: now.reported, factors: factors, details: details, who: who(now)))
                    break
                }
            }
            // A daily cap.
            if let cap = settings.caps[key], cap > 0 {
                let start = calendar.startOfDay(for: now).timeIntervalSince1970
                let today = keyHours.values.filter { $0.hour >= start }
                let spent = today.reduce(0) { $0 + $1.money }
                if spent >= cap * 0.8 {
                    let full = spent >= cap
                    let day = Int(start)
                    notices.append(SpendNotice(id: "cap|\(key)|\(day)", kind: "cap", key: key, name: name, severity: full ? .critical : .warning,
                                               title: "\(name) at \(Int((spent / cap * 100).rounded()))% of its daily cap",
                                               text: "\(name) has \(today.contains { $0.reported } ? "spent" : "used what would cost") \(dollars(spent)) today of its \(dollars(cap)) cap. Tokenmeter can't stop it spending: for a hard stop, set max_budget on the key in LiteLLM.",
                                               money: spent, usual: nil, reported: today.contains { $0.reported }))
                }
            }
        }
        return notices
    }

    /// "78% on claude-sonnet": the model behind most of an hour's money.
    static func who(_ hour: KeyHour) -> String? {
        guard hour.money > 0, let top = hour.models.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }) else { return nil }
        return "\(Int((top.value / hour.money * 100).rounded()))% on \(top.key)"
    }

    /// A notice as an alert.
    static func alert(_ notice: SpendNotice, machine: String) -> MonitorAlert {
        var body = notice.text
        if !notice.factors.isEmpty { body += " " + notice.factors.map { String(format: "%@ %.1f×", $0.name, $0.factor) }.joined(separator: ", ") + "." }
        if !notice.details.isEmpty { body += " " + notice.details.joined(separator: "; ").capitalizedFirst + "." }
        if let who = notice.who { body += " " + who.capitalizedFirst + "." }
        return MonitorAlert(id: "spend:" + notice.id, title: notice.title, body: body, severity: notice.severity, machine: machine)
    }

    /// A notice as an Insights finding, the factors as its evidence.
    static func insight(_ notice: SpendNotice, now: Date) -> Insight {
        var evidence = InsightEvidence(asOf: now)
        let grade: Evidence = notice.reported ? .measured : .calculated
        evidence.observed = [InsightLine(label: notice.reported ? "Spent" : "Would cost", value: dollars(notice.money), grade: grade)]
        if let usual = notice.usual { evidence.calculated.append(InsightLine(label: "Usual for this hour", value: dollars(usual), grade: .calculated)) }
        evidence.calculated += notice.factors.map { InsightLine(label: $0.name.capitalizedFirst, value: String(format: "%.1f×", $0.factor), grade: .calculated) }
        evidence.inferred = notice.details.map { InsightLine(label: "Also", value: $0, grade: .inferred) }
        if let who = notice.who { evidence.observed.append(InsightLine(label: "Who", value: notice.name + ", " + who, grade: grade)) }
        if !notice.reported { evidence.missing.append("Real spend: these are local tokens priced at their cloud twin, not money paid.") }
        return Insight(id: "spend|" + notice.id, rule: "spend|" + notice.id, kind: "spend", state: "open", priority: notice.severity == .critical ? 2 : 1,
                       title: notice.title, summary: notice.text, model: "", engine: "Spend", server: notice.key, source: "anomaly",
                       opened: now, updated: now, resolved: nil, evidence: evidence)
    }
}

private extension String {
    /// "Longer prompts", from "longer prompts".
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
