import Foundation

// Insights: what Tokenmeter notices on its own, without controlling anything. Each model on each server learns
// its own normal from its finished requests (a like-for-like baseline), and a finding opens when it drifts
// from that normal for long enough, or when the engine itself reports something worth knowing (requests
// queuing). Insights notice; the Doctor investigates. A finding never states an inferred cause as fact: it
// lists what was observed, what was worked out, what is missing and what else could explain it.

/// How readily a drift from normal becomes a finding: Conservative finds less than Normal, Aggressive more.
/// Changing it re-runs the rules over the stored history. Facts the engine reports show at every level.
enum InsightSensitivity: String, Codable, CaseIterable, Identifiable {
    case conservative, normal, aggressive

    static let key = "insightSensitivity"
    var id: String { rawValue }

    var label: String {
        switch self {
        case .conservative: return "Conservative"
        case .normal: return "Normal"
        case .aggressive: return "Aggressive"
        }
    }

    /// How far from normal counts, as a share: 25%, 15% or 8%.
    var gap: Double {
        switch self {
        case .conservative: return 0.25
        case .normal: return 0.15
        case .aggressive: return 0.08
        }
    }

    /// How long it must last, in minutes, or over how many requests, whichever comes first.
    var lastsMinutes: Double {
        switch self {
        case .conservative: return 30
        case .normal: return 10
        case .aggressive: return 3
        }
    }

    var lastsRequests: Int {
        switch self {
        case .conservative: return 20
        case .normal: return 10
        case .aggressive: return 5
        }
    }

    /// The history a model needs before its normal is trusted: this many requests over this many days.
    var historyRequests: Int {
        switch self {
        case .conservative: return 50
        case .normal: return 30
        case .aggressive: return 15
        }
    }

    var historyDays: Double {
        switch self {
        case .conservative: return 5
        case .normal: return 3
        case .aggressive: return 1
        }
    }

    /// Which priorities send a notification: "high" only, or "worth knowing" too.
    var notifiesWorthKnowing: Bool { self == .aggressive }

    var summary: String {
        String(format: "%.0f%% from normal, lasting %.0f minutes or %d requests, after %d requests over %.0f day%@ of history.",
               gap * 100, lastsMinutes, lastsRequests, historyRequests, historyDays, historyDays == 1 ? "" : "s")
    }

    static var current: InsightSensitivity {
        Prefs.defaults.string(forKey: key).flatMap(InsightSensitivity.init(rawValue:)) ?? .normal
    }
}

/// One line of a finding's evidence, with how it is known.
struct InsightLine: Codable, Equatable {
    var label: String
    var value: String
    var grade: Evidence
}

/// Why Tokenmeter thinks what it thinks, in the order a person should read it.
struct InsightEvidence: Codable, Equatable {
    /// What the engine or the machine reported.
    var observed: [InsightLine] = []
    /// What Tokenmeter worked out from that, exactly.
    var calculated: [InsightLine] = []
    /// What Tokenmeter judges, and so could be wrong: the likely contributing factor.
    var inferred: [InsightLine] = []
    /// What would help but isn't known.
    var missing: [String] = []
    /// Other things that would explain the same figures.
    var alternatives: [String] = []
    /// When the newest figure behind it was taken.
    var asOf: Date
}

/// A finding: something that drifted from normal, or that the engine reports, with its whole life.
struct Insight: Codable, Equatable, Identifiable {
    /// This occurrence: the rule and when it opened, so a finding that comes back is a new one.
    var id: String
    /// The rule and its subject ("slower|localhost:8080|qwen3"): the same each time it fires.
    var rule: String
    /// "slower", "firstToken", "cache", "endings" or "queue".
    var kind: String
    /// "open", "resolved" or "normal" (the person said this is normal for it).
    var state: String
    /// 1 worth knowing, 2 high priority.
    var priority: Int
    var title: String
    /// One sentence on what changed, without guessing a cause.
    var summary: String
    var model: String
    var engine: String
    /// The server, as `UsageStore.serverKey` names it.
    var server: String
    /// "anomaly" for a drift from normal, "engine" for something the engine reports.
    var source: String
    var opened: Date
    var updated: Date
    var resolved: Date?
    var evidence: InsightEvidence
    /// The connected machine it was found on, by name; nil on this machine. Set where the fleet's findings are
    /// put together, never by the machine that found it.
    var machine: String? = nil
    /// What the finding's own button does, as the command palette names actions ("connect-agent:docker"); nil
    /// for a finding with nothing to do but look.
    var action: String? = nil

    /// "Qwen3-Coder-30B · llama.cpp · localhost:8080", and "· on spark" for another machine's.
    var subject: String { ([model, engine, server] + [machine.map { "on \($0)" } ?? ""]).filter { !$0.isEmpty }.joined(separator: " · ") }
    var isOpen: Bool { state == "open" }
}

/// A model whose normal isn't trusted yet, and how far it has got.
struct InsightLearning: Codable, Equatable, Identifiable {
    var model: String
    var engine: String
    var server: String
    var requests: Int
    var days: Double
    var needRequests: Int
    var needDays: Double
    /// The connected machine it is learning on, by name; nil on this machine.
    var machine: String? = nil
    var id: String { "\(machine ?? "")|\(server)|\(model)" }
}

enum Insights {
    /// What the rules look at.
    struct Input {
        var rows: [LoggedRequest]
        var servers: [StatusReport.Server]
        var now: Date
        var sensitivity: InsightSensitivity
        /// Rules the person marked normal: they need twice the gap before they open again.
        var widened: Set<String> = []
        /// What changed lately (restarts, new settings), handed to the findings as evidence.
        var changes: [Change] = []
        /// What Tokenmeter found about itself (see `FootprintRules`): facts, so they show at every level.
        var footprint: [FootprintRules.Finding] = []
        /// What the cost rules found (spikes, new keys, caps), with their factors as evidence.
        var spending: [Insight] = []
        /// Callers of an Engine Proxy that no agent's reporter names (see `UnnamedCallers`).
        var unnamed: [Insight] = []
    }

    struct Result: Equatable {
        var found: [Insight]
        var learning: [InsightLearning]
    }

    /// How far back a model's normal is drawn from.
    static let baselineDays: Double = 14
    /// Requests that finished longer ago than this are no longer "now".
    static let recentWindow: TimeInterval = 3_600

    /// The findings the history and the live servers show now, and the models still learning their normal.
    static func detect(_ input: Input) -> Result {
        var found: [Insight] = []
        var learning: [InsightLearning] = []
        let earliest = input.now.timeIntervalSince1970 - baselineDays * 86_400
        let rows = input.rows.filter { $0.time >= earliest && $0.time <= input.now.timeIntervalSince1970 + 60 }
        let groups = Dictionary(grouping: rows) { "\($0.server)|\($0.model)" }
        for key in groups.keys.sorted() {
            guard let group = groups[key], let first = group.first else { continue }
            let sorted = group.sorted { $0.time < $1.time }
            let split = recent(sorted, input)
            let history = Array(sorted[..<split])
            let now = Array(sorted[split...])
            let span = (history.last?.time ?? 0) - (history.first?.time ?? 0)
            let enoughHistory = history.count >= input.sensitivity.historyRequests && span >= input.sensitivity.historyDays * 86_400
            if !enoughHistory {
                learning.append(InsightLearning(model: first.model, engine: first.engine, server: first.server,
                                                requests: history.count, days: span / 86_400,
                                                needRequests: input.sensitivity.historyRequests, needDays: input.sensitivity.historyDays))
                continue
            }
            guard lasted(now, input) else { continue }
            if let insight = slower(history, now, first, input) { found.append(insight) }
            if let insight = firstToken(history, now, first, input) { found.append(insight) }
            if let insight = cache(history, now, first, input) { found.append(insight) }
            if let insight = endings(history, now, first, input) { found.append(insight) }
        }
        found += queuing(input)
        found += FootprintRules.insights(input.footprint, now: input.now)
        found += input.spending
        found += input.unnamed
        return Result(found: found, learning: learning)
    }

    /// Where "now" starts in a model's rows: the last `lastsRequests` rows, or every row in the last
    /// `lastsMinutes` if there are more, but only rows from the last hour.
    private static func recent(_ sorted: [LoggedRequest], _ input: Input) -> Int {
        let now = input.now.timeIntervalSince1970
        let hour = sorted.firstIndex { $0.time >= now - recentWindow } ?? sorted.count
        let byMinutes = sorted.firstIndex { $0.time >= now - input.sensitivity.lastsMinutes * 60 } ?? sorted.count
        let byCount = max(0, sorted.count - input.sensitivity.lastsRequests)
        return max(hour, min(byMinutes, byCount))
    }

    /// Whether the rows from now cover long enough to call it lasting: the minutes, or the requests.
    private static func lasted(_ now: [LoggedRequest], _ input: Input) -> Bool {
        guard let first = now.first, let last = now.last else { return false }
        let requests = now.reduce(0) { $0 + $1.requests }
        let minutes = (input.now.timeIntervalSince1970 - first.time) / 60
        return requests >= input.sensitivity.lastsRequests
            || (minutes >= input.sensitivity.lastsMinutes && requests >= 3 && input.now.timeIntervalSince1970 - last.time < recentWindow)
    }

    private static func gap(_ id: String, _ input: Input) -> Double {
        input.sensitivity.gap * (input.widened.contains(id) ? 2 : 1)
    }

    private static func id(_ kind: String, _ row: LoggedRequest) -> String { "\(kind)|\(row.server)|\(row.model)" }

    private static func percent(_ value: Double) -> String { String(format: "%.0f%%", value * 100) }

    /// Writing speed well below this model's normal.
    private static func slower(_ history: [LoggedRequest], _ now: [LoggedRequest], _ row: LoggedRequest, _ input: Input) -> Insight? {
        let before = history.compactMap(\.writeSpeed).filter { $0 > 0.5 }
        let current = now.compactMap(\.writeSpeed).filter { $0 > 0.5 }
        guard before.count >= input.sensitivity.historyRequests / 2, current.count >= 3,
              let normal = Stats.percentile(before, 0.5), let low = Stats.percentile(before, 0.25),
              let high = Stats.percentile(before, 0.75), let median = Stats.percentile(current, 0.5), normal > 0 else { return nil }
        let id = self.id("slower", row)
        let drop = 1 - median / normal
        guard drop >= gap(id, input) else { return nil }
        var evidence = InsightEvidence(asOf: now.last?.date ?? input.now)
        let grade: Evidence = now.contains { $0.tokensPerSecond != nil || $0.perRequest == true } ? .measured : .averaged
        evidence.observed = [InsightLine(label: "Writing speed now (median of \(current.count) requests)", value: String(format: "%.1f tok/s", median), grade: grade)]
        evidence.calculated = [
            InsightLine(label: "Its normal (median of \(before.count) requests, \(days(history)))", value: String(format: "%.1f tok/s", normal), grade: .calculated),
            InsightLine(label: "Normal range (middle half)", value: String(format: "%.1f to %.1f tok/s", low, high), grade: .calculated),
            InsightLine(label: "Gap from normal", value: percent(drop), grade: .calculated),
        ]
        let longer = longerPrompts(history, now)
        let changed = changes(now, row, input)
        evidence.observed += changed.map(line)
        if let longer {
            evidence.inferred = [InsightLine(label: "Likely contributing factor", value: "Prompts are \(longer) longer than usual, and longer contexts write more slowly", grade: .inferred)]
        } else if let reset = changed.last(where: \.resets) {
            evidence.inferred = [InsightLine(label: "Likely contributing factor", value: "\(reset.title) at \(ChangeWatch.clock(reset.time)), just before it slowed", grade: .inferred)]
        }
        evidence.missing = machineMissing(input)
        evidence.alternatives = ["Another model or program sharing the machine", "The machine slowing down to cool off",
                                 "A different quantisation or settings after a reload"]
        return Insight(id: id, rule: id, kind: "slower", state: "open", priority: drop >= 2 * input.sensitivity.gap ? 2 : 1,
                       title: "Slower than its normal by \(percent(drop))",
                       summary: String(format: "Writing at %.1f tok/s, against %.1f tok/s it usually manages.", median, normal),
                       model: row.model, engine: row.engine, server: row.server, source: "anomaly",
                       opened: now.first?.date ?? input.now, updated: input.now, resolved: nil, evidence: evidence)
    }

    /// The first token taking well longer than this model's normal.
    private static func firstToken(_ history: [LoggedRequest], _ now: [LoggedRequest], _ row: LoggedRequest, _ input: Input) -> Insight? {
        let before = history.compactMap(\.firstToken).filter { $0 > 0 }
        let current = now.compactMap(\.firstToken).filter { $0 > 0 }
        guard before.count >= input.sensitivity.historyRequests / 2, current.count >= 3,
              let normal = Stats.percentile(before, 0.5), let median = Stats.percentile(current, 0.5), normal > 0 else { return nil }
        let id = self.id("firstToken", row)
        let rise = median / normal - 1
        guard rise >= gap(id, input), median - normal >= 0.05 else { return nil }
        var evidence = InsightEvidence(asOf: now.last?.date ?? input.now)
        let grade: Evidence = now.contains { $0.firstTokenMs != nil } ? .measured : now.contains { $0.outsideFirstTokenMs != nil } ? .timed : .inferred
        evidence.observed = [InsightLine(label: "First token now (median of \(current.count) requests)", value: seconds(median), grade: grade)]
        evidence.calculated = [
            InsightLine(label: "Its normal (median of \(before.count) requests, \(days(history)))", value: seconds(normal), grade: .calculated),
            InsightLine(label: "Gap from normal", value: "+" + percent(rise), grade: .calculated),
        ]
        let changed = changes(now, row, input)
        evidence.observed += changed.map(line)
        if let longer = longerPrompts(history, now) {
            evidence.inferred = [InsightLine(label: "Likely contributing factor", value: "Prompts are \(longer) longer than usual", grade: .inferred)]
        } else if let reset = changed.last(where: \.resets) {
            evidence.inferred = [InsightLine(label: "Likely contributing factor", value: "\(reset.title) at \(ChangeWatch.clock(reset.time)), which empties the prompt cache", grade: .inferred)]
        } else if now.contains(where: { ($0.queueMs ?? 0) > 0 }) {
            evidence.inferred = [InsightLine(label: "Likely contributing factor", value: "Requests waited in the queue before starting", grade: .inferred)]
        }
        if grade == .inferred { evidence.missing.append("The engine doesn't time the first token; this is the prompt time instead.") }
        evidence.missing += machineMissing(input)
        evidence.alternatives = ["Less of each prompt found in the prompt cache", "More requests arriving at once", "Another program using the machine"]
        return Insight(id: id, rule: id, kind: "firstToken", state: "open", priority: rise >= 2 * input.sensitivity.gap ? 2 : 1,
                       title: "First token time above normal by \(percent(rise))",
                       summary: "The first token takes \(seconds(median)), against \(seconds(normal)) usually.",
                       model: row.model, engine: row.engine, server: row.server, source: "anomaly",
                       opened: now.first?.date ?? input.now, updated: input.now, resolved: nil, evidence: evidence)
    }

    /// The prompt cache helping much less than it usually does.
    private static func cache(_ history: [LoggedRequest], _ now: [LoggedRequest], _ row: LoggedRequest, _ input: Input) -> Insight? {
        func share(_ rows: [LoggedRequest]) -> (share: Double, prompt: Int)? {
            let prompt = rows.reduce(0) { $0 + $1.prompt }, cached = rows.reduce(0) { $0 + $1.cached }
            return prompt > 0 ? (Double(cached) / Double(prompt), prompt) : nil
        }
        guard let before = share(history), let current = share(now), before.share >= 0.2 else { return nil }
        let id = self.id("cache", row)
        // A share is already a fraction, so the gap is in points of it, at least twice the speed rule's.
        let fall = before.share - current.share
        guard fall >= max(0.1, 2 * gap(id, input)) else { return nil }
        var evidence = InsightEvidence(asOf: now.last?.date ?? input.now)
        evidence.observed = [InsightLine(label: "Prompt tokens now, cached and not", value: "\(compactTokens(current.prompt)) tokens", grade: .measured)]
        evidence.calculated = [
            InsightLine(label: "Share from the cache now", value: percent(current.share), grade: .calculated),
            InsightLine(label: "Its normal share (\(days(history)))", value: percent(before.share), grade: .calculated),
        ]
        let changed = changes(now, row, input)
        evidence.observed += changed.map(line)
        if let reset = changed.last(where: \.resets) {
            evidence.inferred = [InsightLine(label: "Likely contributing factor", value: "\(reset.title) at \(ChangeWatch.clock(reset.time)), which empties the prompt cache", grade: .inferred)]
            evidence.alternatives = ["A new client or agent that sends different prompts"]
        } else {
            evidence.inferred = [InsightLine(label: "Likely contributing factor", value: "The start of each prompt changes between requests, or the cache was cleared", grade: .inferred)]
            evidence.alternatives = ["A new client or agent that sends different prompts", "A model reload, which empties the cache"]
            // Only a server whose start time Tokenmeter can read would show a restart; for the rest it is unknown.
            let watched = input.servers.contains { UsageStore.serverKey(host: $0.host, port: $0.port) == row.server && $0.startedAt != nil }
            if !watched { evidence.missing = ["Whether the engine restarted: it doesn't report when it started."] }
        }
        return Insight(id: id, rule: id, kind: "cache", state: "open", priority: current.share < 0.05 ? 2 : 1,
                       title: "The prompt cache stopped helping",
                       summary: "\(percent(current.share)) of prompt tokens come from the cache now, against \(percent(before.share)) usually.",
                       model: row.model, engine: row.engine, server: row.server, source: "anomaly",
                       opened: now.first?.date ?? input.now, updated: input.now, resolved: nil, evidence: evidence)
    }

    /// More requests cut off, aborted or failed than this model's normal (see `Endings`). High priority from a
    /// quarter of them, which is what the Insights alert speaks up for.
    private static func endings(_ history: [LoggedRequest], _ now: [LoggedRequest], _ row: LoggedRequest, _ input: Input) -> Insight? {
        var before = Endings(), current = Endings()
        history.forEach { before.add($0) }
        now.forEach { current.add($0) }
        guard before.known >= input.sensitivity.historyRequests / 2, current.known >= 5, current.troubled >= 3,
              let normal = before.share, let share = current.share else { return nil }
        let id = self.id("endings", row)
        // A share is already a fraction, so the gap is in points of it.
        let rise = share - normal
        guard rise >= max(0.05, gap(id, input)) else { return nil }
        var evidence = InsightEvidence(asOf: now.last?.date ?? input.now)
        evidence.observed = [InsightLine(label: "Requests now whose ending is known",
                                         value: "\(current.known): \(current.finished) finished, \(current.cut) cut off at the length limit, \(current.aborted) aborted, \(current.failed) failed",
                                         grade: .measured)]
        evidence.calculated = [
            InsightLine(label: "Share that didn't finish on their own, now", value: Endings.percent(share), grade: .calculated),
            InsightLine(label: "Its normal share (\(before.known) requests, \(days(history)))", value: Endings.percent(normal), grade: .calculated),
        ]
        let changed = changes(now, row, input)
        evidence.observed += changed.map(line)
        let most = max(current.cut, current.aborted, current.failed)
        let factor: String
        if most == current.cut {
            factor = "Answers reach the length limit (max_tokens) before the model is done: the limit is lower than before, or the answers are longer"
            evidence.alternatives = ["A model that no longer stops by itself after a change of template or settings", "A client that asks for longer answers than before"]
        } else if most == current.aborted {
            factor = "The client gives up before the answer is complete: its own timeout, or someone stopping it"
            evidence.alternatives = ["Answers that take longer than the client waits, on a slower or busier machine", "An agent that cancels requests it no longer needs"]
        } else {
            factor = "The engine answers with an error or runs out of time"
            evidence.alternatives = ["Prompts longer than the context the model was loaded with", "The machine short of memory", "A restart while requests were running"]
        }
        evidence.inferred = [InsightLine(label: "Likely contributing factor", value: factor, grade: .inferred)]
        if current.known < now.reduce(0, { $0 + max(1, $1.requests) }) {
            evidence.missing = ["How the other requests ended: no finish reason was reported for them."]
        }
        return Insight(id: id, rule: id, kind: "endings", state: "open", priority: share >= 0.25 ? 2 : 1,
                       title: "More requests end badly: \(Endings.percent(share))",
                       summary: "\(current.troubled) of the last \(current.known) requests were cut off, aborted or failed, against \(Endings.percent(normal)) usually.",
                       model: row.model, engine: row.engine, server: row.server, source: "anomaly",
                       opened: now.first?.date ?? input.now, updated: input.now, resolved: nil, evidence: evidence)
    }

    /// Requests waiting for a free slot, as the engine reports: a fact, so it shows at every level.
    private static func queuing(_ input: Input) -> [Insight] {
        input.servers.filter { $0.isUp && ($0.deferredRequests ?? 0) > 0 }.map { server in
            let key = UsageStore.serverKey(host: server.host, port: server.port)
            let waiting = server.deferredRequests ?? 0
            var evidence = InsightEvidence(asOf: input.now)
            evidence.observed = [InsightLine(label: "Requests waiting", value: "\(waiting)", grade: .measured)]
            if let slots = server.slots, let active = server.activeRequests {
                evidence.observed.append(InsightLine(label: "Slots busy", value: "\(min(active, slots)) of \(slots)", grade: .measured))
            }
            if let wait = server.extras?.queueWait {
                evidence.observed.append(InsightLine(label: "Typical wait before starting", value: seconds(wait), grade: .calculated))
            }
            if server.slots == nil { evidence.missing.append("The engine doesn't say how many requests it serves at once.") }
            evidence.alternatives = ["A burst that will clear by itself", "A client sending many requests in parallel"]
            let slots = server.slots.map { s in " · \(min(server.activeRequests ?? 0, s)) of \(s) slots busy" } ?? ""
            return Insight(id: "queue|\(key)|\(server.model)", rule: "queue|\(key)|\(server.model)", kind: "queue", state: "open", priority: waiting >= 3 ? 2 : 1,
                           title: "Requests are queuing\(slots)",
                           summary: "\(waiting) request\(waiting == 1 ? " is" : "s are") waiting for a free slot.",
                           model: server.model, engine: server.engine, server: key, source: "engine",
                           opened: input.now, updated: input.now, resolved: nil, evidence: evidence)
        }
    }

    /// "40%" when the prompts now are clearly longer than usual.
    private static func longerPrompts(_ history: [LoggedRequest], _ now: [LoggedRequest]) -> String? {
        let before = history.map { Double($0.prompt) / Double(max(1, $0.requests)) }.filter { $0 > 0 }
        let current = now.map { Double($0.prompt) / Double(max(1, $0.requests)) }.filter { $0 > 0 }
        guard let normal = Stats.percentile(before, 0.5), let median = Stats.percentile(current, 0.5), normal > 0,
              median / normal >= 1.3 else { return nil }
        return percent(median / normal - 1)
    }

    /// What changed on this model's server shortly before or while it drifted: from an hour before the
    /// recent requests began. Oldest first.
    private static func changes(_ now: [LoggedRequest], _ row: LoggedRequest, _ input: Input) -> [Change] {
        let since = (now.first?.time ?? input.now.timeIntervalSince1970) - recentWindow
        return input.changes.filter { change in
            change.server == row.server && change.kind != "firstModel" && change.time.timeIntervalSince1970 >= since
                && (change.model.isEmpty || change.model == row.model || change.kind == "model")
        }.sorted { $0.time < $1.time }
    }

    private static func line(_ change: Change) -> InsightLine {
        InsightLine(label: change.title, value: "at " + ChangeWatch.clock(change.time), grade: change.grade)
    }

    private static func machineMissing(_ input: Input) -> [String] {
        input.servers.isEmpty ? ["No live reading of the server, so nothing about its slots or queue right now."] : []
    }

    private static func days(_ rows: [LoggedRequest]) -> String {
        guard let first = rows.first, let last = rows.last else { return "no history" }
        let days = Int(((last.time - first.time) / 86_400).rounded())
        return days <= 1 ? "the last day" : "the last \(days) days"
    }

    static func seconds(_ value: Double) -> String {
        value < 1 ? String(format: "%.0f ms", value * 1000) : String(format: "%.2f s", value)
    }
}

// MARK: - The findings over time

/// Every finding with its life: open while the rule holds, resolved when it stops, or marked normal by the
/// person, which keeps it out of the way and widens that rule for the subject. With the changes seen between
/// readings, kept in `insights.json` for as long as the History setting says (90 days unless changed).
@MainActor final class InsightStore {
    static let shared = InsightStore()
    static let every: TimeInterval = 30
    /// How often the engines and machines are compared for changes.
    static let watchEvery: UInt64 = 15
    nonisolated static var keepDays: Double { Double(InsightRetention.days) }

    private(set) var insights: [Insight] = []
    private(set) var learning: [InsightLearning] = []
    private(set) var changes: [Change] = []
    private var watch = ChangeWatch()
    private var at = Date.distantPast
    /// When the sensitivity last changed, so the next look re-runs the rules at once.
    private var sensitivity = InsightSensitivity.current
    private var task: Task<Void, Never>?

    private static var url: URL { AppPaths.support.appendingPathComponent("insights.json") }

    private struct Saved: Codable {
        var insights: [Insight]
        /// Left out by versions before change detection.
        var changes: [Change]?
        var watch: ChangeWatch?
    }

    private init() {
        if let data = try? Data(contentsOf: Self.url), let saved = try? StatusReport.decoder.decode(Saved.self, from: data) {
            insights = saved.insights
            changes = saved.changes ?? []
            watch = saved.watch ?? ChangeWatch()
        }
    }

    /// Watches from launch, so changes and findings are recorded while no page is open.
    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.observe()
                _ = self?.current()
                ForecastStore.shared.observe()
                try? await Task.sleep(nanoseconds: Self.watchEvery * 1_000_000_000)
            }
        }
    }

    /// Compares the engines and machines with the last reading and keeps what changed.
    func observe(now: Date = Date()) {
        let servers = EngineMonitor.shared.servers.map(StatusReport.server)
        // The same look feeds "Will it fit?": what each loaded model holds in memory (App/ModelsPage.swift).
        ModelFootprintStore.shared.note(servers, now: now)
        let peers = FleetStore.shared.peers.map { ChangeWatch.Peer(address: $0.address, name: $0.report?.host ?? $0.address,
                                                                    online: $0.isOnline, problem: $0.problem) }
        let known = watch.seeded ? [] : RequestLogStore.shared.models()
        let before = watch
        let found = watch.observe(servers: servers, peers: peers, knownModels: known, now: now)
        guard !found.isEmpty || watch != before else { return }
        changes = Self.trim(changes + found, now: now)
        if !found.isEmpty { at = .distantPast }
        save(within: Saver.interval)
    }

    /// Looks again when it is time (or the sensitivity changed), and answers with every finding, newest first.
    func current(now: Date = Date()) -> [Insight] {
        // Shown from the background service, which runs the rules and keeps each finding's life.
        if ServiceLink.isClient { return insights }
        let level = InsightSensitivity.current
        if now.timeIntervalSince(at) >= Self.every || level != sensitivity {
            at = now
            sensitivity = level
            let earliest = now.timeIntervalSince1970 - Insights.baselineDays * 86_400
            let result = Insights.detect(Insights.Input(rows: RequestLogStore.shared.rows(since: earliest),
                                                        servers: EngineMonitor.shared.servers.map(StatusReport.server),
                                                        now: now, sensitivity: level, widened: widened, changes: changes,
                                                        footprint: SelfWatch.shared.findings, spending: SpendLedger.shared.findings(now: now),
                                                        unnamed: ProxyStore.shared.unnamed(now: now)))
            apply(result.found, now: now)
            learning = result.learning
        }
        return insights
    }

    /// The History tab: every finding's moments and every change, within the kept days.
    func history(now: Date = Date()) -> InsightsHistory {
        let all = current(now: now)
        let since = now.addingTimeInterval(-Self.keepDays * 86_400)
        return InsightsHistory(days: InsightRetention.days, choices: InsightRetention.choices,
                               events: InsightsHistory.events(insights: all, changes: changes, since: since))
    }

    /// Keeps history for this many days from now on, and forgets what is older at once.
    func setRetention(_ days: Int, now: Date = Date()) -> Bool {
        guard InsightRetention.choices.contains(days) else { return false }
        if ServiceLink.isClient { return ServiceMirror.change("POST", "/insights/retention", json: ["days": days], refresh: ["insights"]) == nil }
        Prefs.defaults.set(days, forKey: InsightRetention.key)
        insights = Self.merge(insights, insights.filter(\.isOpen), now: now)
        changes = Self.trim(changes, now: now)
        save()
        return true
    }

    /// The changes newer than `keepDays`, oldest first.
    nonisolated static func trim(_ changes: [Change], now: Date) -> [Change] {
        let earliest = now.addingTimeInterval(-keepDays * 86_400)
        return changes.filter { $0.time >= earliest }.sorted { $0.time < $1.time }
    }

    /// The rules the person marked normal at some point: they need twice the gap now.
    private var widened: Set<String> { Set(insights.filter { $0.state == "normal" }.map(\.rule)) }

    /// Opens what is new, updates what goes on, resolves what stopped, and forgets what is past `keepDays`.
    func apply(_ found: [Insight], now: Date) {
        insights = Self.merge(insights, found, now: now)
        save(within: Saver.interval)
    }

    /// The lifecycle on its own, for the tests: the findings so far and what the rules find now.
    nonisolated static func merge(_ old: [Insight], _ found: [Insight], now: Date) -> [Insight] {
        var result = old
        let current = Dictionary(found.map { ($0.rule, $0) }, uniquingKeysWith: { a, _ in a })
        for index in result.indices where result[index].isOpen {
            if let fresh = current[result[index].rule] {
                let (id, opened) = (result[index].id, result[index].opened)
                result[index] = fresh
                result[index].id = id
                result[index].opened = opened
            } else {
                result[index].state = "resolved"
                result[index].resolved = now
                result[index].updated = now
            }
        }
        for var insight in found where !result.contains(where: { $0.rule == insight.rule && $0.isOpen }) {
            insight.id = "\(insight.rule)@\(Int(insight.opened.timeIntervalSince1970))"
            if result.contains(where: { $0.id == insight.id }) { insight.id += "-\(Int(now.timeIntervalSince1970))" }
            result.append(insight)
        }
        let earliest = now.addingTimeInterval(-keepDays * 86_400)
        return result.filter { ($0.resolved ?? $0.updated) >= earliest }.sorted { $0.updated > $1.updated }
    }

    /// The person says this is normal for it: it leaves the open list, and its rule needs twice the gap from
    /// now on, so it opens again only on a clearly bigger drift.
    func markNormal(_ id: String, now: Date = Date()) -> Bool {
        if ServiceLink.isClient { return ServiceMirror.change("POST", "/insights/normal", json: ["id": id], refresh: ["insights"]) == nil }
        guard let index = insights.firstIndex(where: { $0.id == id && $0.isOpen }) else { return false }
        insights[index].state = "normal"
        insights[index].updated = now
        insights[index].resolved = now
        at = .distantPast
        save()
        return true
    }

    /// On disk within `seconds`, encoded and written off the main thread.
    private func save(within seconds: TimeInterval = 5) {
        Saver.shared.schedule(Self.url, within: seconds, encode: { try? StatusReport.encode($0) }) { [weak self] in
            self.map { Saved(insights: $0.insights, changes: $0.changes, watch: $0.watch) }
        }
    }
}

/// What `GET /insights` answers, and the apps show.
struct InsightsReport: Codable, Equatable {
    var sensitivity: InsightSensitivity
    var open: [Insight]
    /// Resolved and marked normal in the last day, newest first.
    var recent: [Insight]
    var learning: [InsightLearning]
    /// What the Doctor finds now, for the "Investigate" link: by subject (model or server).
    var doctor: [DoctorFinding]
    /// What is likely to happen next, the track record, and the Capacity outlook; left out by versions before it.
    var forecasts: ForecastsReport?
    /// The connected machines' findings and forecasts, from those that share their usage history; and the names
    /// of the ones that answer but don't share. Left out by versions before it.
    var fleet: [FleetInsights]?
    var notSharing: [String]?
    /// "3 need attention · Requests are queuing · Qwen3 (localhost:8080)" for the Monitor and the tray; nil when none.
    var headline: String?

    /// This machine's and every connected machine's that shares them, as the apps show it.
    @MainActor static func current(now: Date = Date()) -> InsightsReport {
        FleetMerge.report(local(now: now), fleet: FleetStore.shared.fleetInsights)
    }

    /// This machine's own findings and forecasts only: what it shares with the others.
    @MainActor static func local(now: Date = Date()) -> InsightsReport {
        let all = InsightStore.shared.current(now: now)
        let day = now.addingTimeInterval(-86_400)
        return InsightsReport(sensitivity: .current,
                              open: all.filter(\.isOpen).sorted { ($0.priority, $0.updated) > ($1.priority, $1.updated) },
                              recent: all.filter { !$0.isOpen && ($0.resolved ?? $0.updated) >= day },
                              learning: InsightStore.shared.learning,
                              doctor: DoctorStore.shared.findings,
                              forecasts: ForecastStore.shared.report(now: now),
                              fleet: nil,
                              notSharing: FleetStore.shared.notSharing,
                              headline: InsightOutlet.headline(all.filter(\.isOpen)))
    }
}

// MARK: Shown from the background service

extension InsightStore: MirroredStore {
    struct Mirror: Codable {
        var insights: [Insight]
        var learning: [InsightLearning]
        var changes: [Change]
    }

    func mirror(since: Double?) -> Mirror { Mirror(insights: insights, learning: learning, changes: changes) }

    func adopt(_ mirror: Mirror) -> Double? {
        insights = mirror.insights
        learning = mirror.learning
        changes = mirror.changes
        return nil
    }
}
