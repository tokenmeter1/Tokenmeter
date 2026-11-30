import Foundation

/// One hour of one key's use of one model on one server: its requests and tokens, the dollars the engine said
/// they cost (Spent, reported by LiteLLM), and what the same tokens would cost at the cloud twin's price (Would
/// Cost, calculated), with the price used, so a later price change never rewrites an hour already kept.
struct SpendHour: Codable, Equatable, Sendable {
    /// The hour's start, in seconds since 1970.
    var hour: Double
    /// A LiteLLM key's alias, "key " and a fingerprint, or the client's name; "Unidentified" when none is known.
    var key: String
    var model: String
    var server: String
    var requests = 0
    var prompt = 0
    var cached = 0
    var output = 0
    /// Dollars the engine reported; nil when it reports none.
    var spent: Double?
    /// Dollars at the cloud twin's price; nil without a twin, or when the engine reported real money.
    var wouldCost: Double?
    /// The OpenRouter model and its prices (dollars per million tokens) used for `wouldCost`.
    var price: SpendPrice?

    enum CodingKeys: String, CodingKey {
        case hour = "h", key = "k", model = "m", server = "s", requests = "n", prompt = "p", cached = "c", output = "o",
             spent = "sp", wouldCost = "wc", price = "pr"
    }
}

/// The cloud price an hour was costed at.
struct SpendPrice: Codable, Equatable, Sendable {
    var id: String
    var input: Double
    var cachedInput: Double?
    var output: Double

    init(_ model: CloudModel) {
        id = model.id
        input = model.input
        cachedInput = model.cachedInput
        output = model.output
    }

    func cost(prompt: Int, cached: Int, output tokens: Int) -> Double {
        let cached = min(max(0, cached), max(0, prompt))
        return (Double(max(0, prompt - cached)) * input + Double(cached) * (cachedInput ?? input) + Double(max(0, tokens)) * output) / 1_000_000
    }
}

/// A price OpenRouter changed for a model the ledger has used, noted when the daily fetch brings it.
struct SpendPriceChange: Codable, Equatable, Sendable {
    var time: Double
    var id: String
    var before: SpendPrice
    var after: SpendPrice

    /// "anthropic/claude-sonnet-5.5: $2.00 → $2.50 a million prompt tokens, $10.00 → $12.00 a million written".
    var text: String {
        var parts: [String] = []
        if before.input != after.input { parts.append("\(perMillion(before.input)) → \(perMillion(after.input)) a million prompt tokens") }
        if before.output != after.output { parts.append("\(perMillion(before.output)) → \(perMillion(after.output)) a million written") }
        if parts.isEmpty { parts.append("cached prompt price changed") }
        return id + ": " + parts.joined(separator: ", ")
    }
}

/// The hourly cost ledger: one row per hour, key, model and server, built from the request log once each hour
/// has closed and kept 90 days (spend-ledger.json). The hour still running is added up live. Spent and Would
/// Cost are kept apart and never added together: one is money an engine reported, the other a calculation.
@MainActor
final class SpendLedger {
    static let shared = SpendLedger()
    nonisolated static let keepDays = 90.0
    nonisolated static let namesKey = "spendKeyNames"
    /// An hour is closed this long after it ends, so late rows (LiteLLM's spend logs, joined proxy timings) count.
    nonisolated static let settle: TimeInterval = 300

    private(set) var hours: [SpendHour] = []
    /// Hours before this one (seconds since 1970) are in `hours`.
    private(set) var sealed: Double = 0
    private(set) var priceChanges: [SpendPriceChange] = []
    private var checkedPrices = Date.distantPast
    /// What the cost rules found when last judged (once a minute), and the severity said for each.
    private(set) var notices: [SpendNotice] = []
    private var said: [String: AlertSeverity] = [:]
    private var judged = Date.distantPast

    private struct Saved: Codable {
        var sealed: Double
        var hours: [SpendHour]
        var priceChanges: [SpendPriceChange]?
    }

    private static var url: URL { AppPaths.support.appendingPathComponent("spend-ledger.json") }

    private init() {
        if let data = try? Data(contentsOf: Self.url), let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            hours = saved.hours
            sealed = saved.sealed
            priceChanges = saved.priceChanges ?? []
        }
    }

    // MARK: Keys

    /// The Engine Proxy's name for a key: "key " and the first 8 hex digits of the SHA-256 of the token the
    /// client sent (Authorization: Bearer …, or x-api-key). The key itself is never kept. Nil without one.
    nonisolated static func fingerprint(authorization: String?, apiKey: String?) -> String? {
        var token = (authorization ?? "").trimmingCharacters(in: .whitespaces)
        if token.lowercased() == "bearer" { token = "" }
        if token.lowercased().hasPrefix("bearer ") { token = String(token.dropFirst(7)).trimmingCharacters(in: .whitespaces) }
        if token.isEmpty { token = (apiKey ?? "").trimmingCharacters(in: .whitespaces) }
        guard !token.isEmpty else { return nil }
        let digest = MeshCrypto.sha256(Array(token.utf8)).prefix(4)
        return "key " + digest.map { String(format: "%02x", $0) }.joined()
    }

    /// The names the user gave keys ("key 3f9a2c1b" is "CI bot").
    var names: [String: String] { Prefs.defaults.dictionary(forKey: Self.namesKey) as? [String: String] ?? [:] }

    /// Names a key, or forgets its name when `name` is empty.
    func name(_ key: String, _ name: String) {
        var all = names
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        all[key] = name.isEmpty ? nil : String(name.prefix(40))
        Prefs.defaults.set(all, forKey: Self.namesKey)
        Prefs.defaults.synchronize()
    }

    /// What a key is shown as: its name, else itself.
    func title(_ key: String) -> String { names[key] ?? key }

    // MARK: Building

    /// The key a request is counted under.
    nonisolated static func key(_ row: LoggedRequest) -> String {
        if let key = row.key, !key.isEmpty { return key }
        if let client = row.client, !client.isEmpty, client != "—" { return client }
        return DayUsage.unidentified
    }

    /// The hours `rows` fall in, added up by key, model and server, costed at `price(model)`.
    nonisolated static func hours(_ rows: [LoggedRequest], from: Double, to: Double, price: (String) -> SpendPrice?) -> [SpendHour] {
        var found: [String: SpendHour] = [:]
        var order: [String] = []
        for row in rows where row.time >= from && row.time < to {
            let hour = (row.time / 3600).rounded(.down) * 3600
            let key = Self.key(row)
            let id = "\(hour)|\(key)|\(row.model)|\(row.server)"
            if found[id] == nil {
                found[id] = SpendHour(hour: hour, key: key, model: row.model, server: row.server)
                order.append(id)
            }
            var entry = found[id]!
            entry.requests += row.requests
            entry.prompt += row.prompt
            entry.cached += min(row.cached, row.prompt)
            entry.output += row.output
            if let spent = row.spent { entry.spent = (entry.spent ?? 0) + spent }
            found[id] = entry
        }
        return order.compactMap { id in
            guard var entry = found[id] else { return nil }
            // Real money reported: no calculation beside it. A local model an engine reports at $0 still gets one.
            if (entry.spent ?? 0) == 0, let price = price(entry.model) {
                entry.price = price
                entry.wouldCost = price.cost(prompt: entry.prompt, cached: entry.cached, output: entry.output)
            }
            return entry
        }
    }

    /// The cloud twin's price for a model, as the Usage page finds it.
    func price(_ model: String) -> SpendPrice? {
        guard model != "—", !model.isEmpty, let match = CloudPrices.shared.match(for: model) else { return nil }
        return SpendPrice(match.model)
    }

    /// Called by the alerts' loop: closes the hours that have settled, and fetches OpenRouter's prices once a day.
    func tick(now: Date = Date()) {
        let current = (now.timeIntervalSince1970 / 3600).rounded(.down) * 3600
        let closeBefore = ((now.timeIntervalSince1970 - Self.settle) / 3600).rounded(.down) * 3600
        let floor = current - Self.keepDays * 86_400
        if sealed < closeBefore {
            let from = max(sealed, floor)
            hours += Self.hours(RequestLogStore.shared.rows(since: from - 1), from: from, to: closeBefore, price: price)
            sealed = closeBefore
            hours.removeAll { $0.hour < floor }
            save()
        }
        if now.timeIntervalSince(checkedPrices) >= 3600 {
            checkedPrices = now
            Task { await CloudPrices.shared.refreshIfStale() }
        }
        if now.timeIntervalSince(judged) >= 60 { judge(now: now) }
    }

    /// Runs the cost rules on the last 29 days, and alerts on what they find: each notice once per severity,
    /// and the all clear when it is gone.
    func judge(now: Date = Date()) {
        judged = now
        let settings = SpendSettings.current
        let since = (now.timeIntervalSince1970 / 3600).rounded(.down) * 3600 - 29 * 86_400
        notices = SpendRules.judge(rows(since: since, now: now), settings: settings, names: names, now: now)
        let machine = StatusReport.machineName
        guard settings.alert else { said = [:]; return }
        for notice in notices where said[notice.id].map({ notice.severity > $0 }) ?? true {
            said[notice.id] = notice.severity
            AlertCenter.shared.deliver(SpendRules.alert(notice, machine: machine))
        }
        for (id, severity) in said where !notices.contains(where: { $0.id == id }) {
            said[id] = nil
            AlertCenter.shared.deliver(MonitorAlert(id: "spend:" + id, title: "Spending back to usual", body: "", severity: severity, resolved: true, machine: machine))
        }
    }

    /// The notices as Insights findings.
    func findings(now: Date = Date()) -> [Insight] { notices.map { SpendRules.insight($0, now: now) } }

    /// Changes the rules' settings: the spike factor and floor, the new-key floor, alerting, or one key's cap
    /// (0 removes it). Nil when taken, else why not.
    func change(factor: Double? = nil, floor: Double? = nil, newKey: Double? = nil, alert: Bool? = nil, cap: (key: String, dollars: Double)? = nil) -> String? {
        var settings = SpendSettings.current
        if let factor {
            guard (1.5...20).contains(factor) else { return "A spike is 1.5 to 20 times the usual (2, 3 or 5 are offered)." }
            settings.factor = factor
        }
        if let floor {
            guard floor >= 0, floor <= 10_000 else { return "The spike floor is $0 to $10,000." }
            settings.floor = floor
        }
        if let newKey {
            guard newKey >= 0, newKey <= 10_000 else { return "A new key's floor is $0 to $10,000." }
            settings.newKey = newKey
        }
        if let alert { settings.alert = alert }
        if let cap {
            guard !cap.key.isEmpty, cap.dollars >= 0, cap.dollars <= 1_000_000 else { return "A cap is a key and $0 (none) up to $1,000,000 a day." }
            settings.caps[cap.key] = cap.dollars > 0 ? cap.dollars : nil
        }
        settings.save()
        judge()
        return nil
    }

    /// Notes the prices OpenRouter changed for models the ledger has used in the last 30 days.
    func pricesChanged(from old: [CloudModel], to new: [CloudModel], now: Date = Date()) {
        let since = now.timeIntervalSince1970 - 30 * 86_400
        let used = Set(hours.filter { $0.hour >= since }.compactMap { $0.price?.id })
        guard !used.isEmpty else { return }
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for model in new where used.contains(model.id) {
            guard let was = before[model.id], was.input != model.input || was.output != model.output || was.cachedInput != model.cachedInput else { continue }
            priceChanges.append(SpendPriceChange(time: now.timeIntervalSince1970, id: model.id, before: SpendPrice(was), after: SpendPrice(model)))
        }
        priceChanges = Array(priceChanges.suffix(50))
        save()
    }

    /// Every hour from `since` on: the closed ones as kept, the open ones added up now.
    func rows(since: Double, now: Date = Date()) -> [SpendHour] {
        hours.filter { $0.hour >= since }
            + Self.hours(RequestLogStore.shared.rows(since: max(since, sealed) - 1), from: max(since, sealed), to: now.timeIntervalSince1970 + 1, price: price)
    }

    private func save() {
        guard !ServiceLink.isClient,
              let data = try? JSONEncoder().encode(Saved(sealed: sealed, hours: hours, priceChanges: priceChanges)) else { return }
        try? data.write(to: Self.url, options: .atomic)
    }

    #if TESTING
    func reset(hours: [SpendHour], sealed: Double) {
        self.hours = hours
        self.sealed = sealed
        priceChanges = []
    }
    #endif
}

/// The cost ledger as `GET /spend` answers it: the last hours' spend by key or by model, Spent and Would Cost
/// side by side, and the hours one by one.
struct SpendAnswer: Codable, Equatable {
    struct Row: Codable, Equatable, Identifiable {
        /// The key's name, or the model.
        var name: String
        /// The key as kept (a fingerprint or alias), when the rows are by key.
        var key: String?
        var requests: Int
        var prompt: Int
        var cached: Int
        var output: Int
        var spent: Double?
        var wouldCost: Double?
        /// By key: the models it used, most tokens first. By model: the keys that used it.
        var with: [String]
        var id: String { key ?? name }
    }

    struct Hour: Codable, Equatable {
        var hour: Double
        var spent: Double?
        var wouldCost: Double?
    }

    var machine: String
    var hours: Int
    var by: String
    var rows: [Row]
    var spent: Double?
    var wouldCost: Double?
    var hourly: [Hour]
    /// Where Would Cost's prices come from.
    var priced: String
    var priceChanges: [String]
    /// What the cost rules found now: spikes with their factors, new keys spending, caps reached.
    var notices: [SpendNotice] = []
    /// The rules' settings, caps included.
    var settings: SpendSettings?

    /// Adds `hours` up, `by` "key" or "model".
    static func make(_ hours: [SpendHour], span: Int, by: String, names: [String: String], machine: String, priced: String,
                     changes: [SpendPriceChange], now: Date) -> SpendAnswer {
        let byModel = by == "model"
        var rows: [String: Row] = [:]
        var tokens: [String: [String: Int]] = [:]
        var hourly: [Double: Hour] = [:]
        func add(_ a: Double?, _ b: Double?) -> Double? { a == nil && b == nil ? nil : (a ?? 0) + (b ?? 0) }
        for entry in hours {
            let id = byModel ? entry.model : entry.key
            var row = rows[id] ?? Row(name: byModel ? entry.model : names[entry.key] ?? entry.key, key: byModel ? nil : entry.key,
                                      requests: 0, prompt: 0, cached: 0, output: 0, with: [])
            row.requests += entry.requests
            row.prompt += entry.prompt
            row.cached += entry.cached
            row.output += entry.output
            row.spent = add(row.spent, entry.spent)
            row.wouldCost = add(row.wouldCost, entry.wouldCost)
            rows[id] = row
            let other = byModel ? names[entry.key] ?? entry.key : entry.model
            tokens[id, default: [:]][other, default: 0] += entry.prompt + entry.output
            var hour = hourly[entry.hour] ?? Hour(hour: entry.hour)
            hour.spent = add(hour.spent, entry.spent)
            hour.wouldCost = add(hour.wouldCost, entry.wouldCost)
            hourly[entry.hour] = hour
        }
        for (id, counts) in tokens { rows[id]?.with = counts.sorted { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }.map(\.key) }
        // Most money first (reported, then calculated), then most tokens.
        let sorted = rows.values.sorted {
            let a = ($0.spent ?? 0, $0.wouldCost ?? 0, $0.prompt + $0.output), b = ($1.spent ?? 0, $1.wouldCost ?? 0, $1.prompt + $1.output)
            return a != b ? a > b : $0.name < $1.name
        }
        let since = now.timeIntervalSince1970 - Double(span) * 3600
        return SpendAnswer(machine: machine, hours: span, by: byModel ? "model" : "key", rows: sorted,
                           spent: sorted.reduce(nil) { add($0, $1.spent) }, wouldCost: sorted.reduce(nil) { add($0, $1.wouldCost) },
                           hourly: hourly.values.sorted { $0.hour < $1.hour }, priced: priced,
                           priceChanges: changes.filter { $0.time >= since - 7 * 86_400 }.map(\.text))
    }

}

extension SpendAnswer {
    /// This machine's ledger over the last `span` hours.
    @MainActor init(span: Int, by: String, now: Date = Date()) {
        let ledger = SpendLedger.shared
        let since = (now.timeIntervalSince1970 / 3600).rounded(.down) * 3600 - Double(max(1, span) - 1) * 3600
        let prices = CloudPrices.shared
        let priced = prices.updated.map { "Would Cost uses OpenRouter's prices of \($0.formatted(date: .abbreviated, time: .omitted)) for each model's cloud twin." }
            ?? "Would Cost uses built-in list prices until OpenRouter's are fetched."
        self = Self.make(ledger.rows(since: since, now: now), span: max(1, span), by: by, names: ledger.names, machine: StatusReport.machineName,
                         priced: priced, changes: ledger.priceChanges, now: now)
        notices = ledger.notices
        settings = SpendSettings.current
    }
}
