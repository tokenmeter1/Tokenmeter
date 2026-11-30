import Foundation

// Forecasts: what is likely to happen next, always as a prediction and never as a fact. A deadline forecast
// ("memory headroom may run out within 12 to 25 minutes") gives a range, says what it assumes and what it rests
// on, and is scored when its time comes, so the track record shows how far each kind can be trusted. A slow
// trend ("runs hotter for the same work") has no deadline and is never scored.

/// A point of a forecast's chart.
struct ForecastPoint: Codable, Equatable {
    var time: Date
    var value: Double
}

/// The chart beside a forecast: what was read, and the range it projects to.
struct ForecastChart: Codable, Equatable {
    /// "GB", "requests".
    var unit: String
    var points: [ForecastPoint]
    /// The line it is heading for, such as the memory there is; nil when there is none.
    var limit: Double?
    var limitLabel: String?
    /// The fast and slow ends of the projection, from the last reading on.
    var fast: [ForecastPoint] = []
    var slow: [ForecastPoint] = []
}

/// A gauge for how close it is now.
struct ForecastGauge: Codable, Equatable {
    var label: String
    /// "Approaching limit · 87%".
    var state: String
    var fraction: Double
    /// "Estimated memory budget consumed: 55.7 of 64 GB".
    var detail: String
}

struct Forecast: Codable, Equatable, Identifiable {
    /// This forecast: its key and when it was made.
    var id: String
    /// The kind and its subject ("memory|here"): one forecast of each is waiting to be scored at a time.
    var key: String
    /// "memory" or "queue" (deadlines), "thermal" or "slowing" (slow trends).
    var kind: String
    /// "deadline" or "trend".
    var family: String
    var title: String
    /// "This Mac · Memory".
    var subject: String
    var summary: String
    var made: Date
    /// The range: no sooner than, and no later than.
    var earliest: Date?
    var latest: Date?
    /// When it is checked against what happened; nil for a trend.
    var scoreAt: Date?
    var assumes: String
    var restsOn: String
    /// How it will be scored, or why a trend isn't.
    var scoring: String
    var alternatives: [String] = []
    var gauge: ForecastGauge?
    var chart: ForecastChart?
    /// What it was measured from when made, for the scoring: memory GB, swap GB, requests waiting.
    var start: Double?
    var startSwap: Double?
    /// nil while waiting; "held", "missed", or "unscored" when Tokenmeter wasn't watching at the time.
    var outcome: String?
    var scored: Date?
    /// The connected machine that made it, by name; nil on this machine.
    var machine: String? = nil

    var isDeadline: Bool { family == "deadline" }
}

/// How past forecasts of one kind turned out.
struct ForecastRecord: Codable, Equatable, Identifiable {
    var kind: String
    var label: String
    var held: Int
    var scored: Int
    /// "Notifies", "Low confidence, never notifies" or "Too few to judge yet".
    var note: String
    /// "green", "amber" or "grey".
    var tone: String
    /// The connected machine whose record it is, by name; nil on this machine.
    var machine: String? = nil
    var id: String { (machine ?? "") + "|" + kind }

    /// A kind needs this many scored, and this share held, before it may notify.
    static let fewest = 3
    static let share = 0.6
    var trusted: Bool { scored >= Self.fewest && Double(held) / Double(scored) >= Self.share }
}

/// Memory now and where it is heading: the Overview's Capacity outlook card, and the memory forecast's chart.
struct CapacityOutlook: Codable, Equatable {
    var gauge: ForecastGauge
    /// One sentence on where it is heading.
    var text: String
    var chart: ForecastChart
    /// The memory forecast it comes from, when there is one.
    var forecast: String?
    /// The connected machine it is about, by name; nil on this machine.
    var machine: String? = nil
}

/// What the Forecasts tab shows.
struct ForecastsReport: Codable, Equatable {
    /// Deadline forecasts still waiting, then slow trends.
    var forecasts: [Forecast]
    var record: [ForecastRecord]
    var outlook: CapacityOutlook?
    /// What isn't forecast because it can't be seen ("queue build-up on LM Studio and Ollama").
    var notForecast: [String]
    /// The connected machines' Capacity outlooks, each with its machine; left out by versions before it.
    var outlooks: [CapacityOutlook]? = nil
}

enum Forecasts {
    /// How far ahead a deadline forecast looks: past this, it says nothing.
    static let horizonMinutes: Double = 60
    /// How long the track record looks back.
    static let recordDays: Double = 30

    struct Fit: Equatable {
        /// Per minute.
        var slope: Double
        var intercept: Double
        var r2: Double
        /// The slope's standard error.
        var error: Double
    }

    /// A straight line through the points, with time in minutes from the first.
    static func fit(_ points: [ForecastPoint]) -> Fit? {
        guard points.count >= 3, let first = points.first?.time else { return nil }
        let xs = points.map { $0.time.timeIntervalSince(first) / 60 }, ys = points.map(\.value)
        let n = Double(points.count)
        let mx = xs.reduce(0, +) / n, my = ys.reduce(0, +) / n
        let sxx = xs.reduce(0) { $0 + ($1 - mx) * ($1 - mx) }
        guard sxx > 0 else { return nil }
        let sxy = zip(xs, ys).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) }
        let slope = sxy / sxx, intercept = my - slope * mx
        let residual = zip(xs, ys).reduce(0) { $0 + pow($1.1 - (intercept + slope * $1.0), 2) }
        let total = ys.reduce(0) { $0 + ($1 - my) * ($1 - my) }
        let r2 = total > 0 ? 1 - residual / total : 0
        let error = points.count > 2 ? sqrt(residual / (n - 2) / sxx) : 0
        return Fit(slope: slope, intercept: intercept, r2: r2, error: error)
    }

    static func clock(_ date: Date) -> String { ChangeWatch.clock(date) }

    static func gb(_ value: Double) -> String { String(format: "%.1f", value) }

    // MARK: Memory

    /// Memory in use over the last half hour, in GB, oldest first.
    static func memoryPoints(_ samples: [MachineSample], totalGB: Double, now: Date) -> [ForecastPoint] {
        samples.filter { now.timeIntervalSince($0.time) <= 1_800 && $0.time <= now.addingTimeInterval(60) }
            .compactMap { sample in sample.memory.map { ForecastPoint(time: sample.time, value: $0 / 100 * totalGB) } }
            .sorted { $0.time < $1.time }
    }

    /// Where memory is heading, and a forecast when the headroom may run out within the hour.
    static func memory(_ samples: [MachineSample], totalGB: Double, machine: String, now: Date) -> (outlook: CapacityOutlook?, forecast: Forecast?) {
        let points = memoryPoints(samples, totalGB: totalGB, now: now)
        guard totalGB > 0, let last = points.last else { return (nil, nil) }
        let used = last.value, free = max(0, totalGB - used), fraction = min(1, used / totalGB)
        let percent = Int((fraction * 100).rounded())
        let gauge = ForecastGauge(label: "Memory headroom", state: fraction >= 0.85 ? "Approaching limit · \(percent)%" : "In use · \(percent)%",
                                  fraction: fraction, detail: "Estimated memory budget consumed: \(gb(used)) of \(gb(totalGB)) GB")
        var chart = ForecastChart(unit: "GB", points: points, limit: totalGB, limitLabel: "\(Int(totalGB.rounded())) GB limit")
        let span = (last.time.timeIntervalSince(points.first?.time ?? last.time)) / 60
        guard points.count >= 10, span >= 10, let line = fit(points) else {
            let text = points.count < 10 ? "Learning how memory moves: a reading a minute, ten needed." : "Steady, with \(gb(free)) GB free."
            return (CapacityOutlook(gauge: gauge, text: text, chart: chart), nil)
        }
        let growing = line.slope > 0.02 && line.r2 >= 0.6
        guard growing, free > 0 else {
            let text = line.slope < -0.02 && line.r2 >= 0.6 ? "Falling over the last \(Int(span)) minutes, with \(gb(free)) GB free."
                : "Steady over the last \(Int(span)) minutes, with \(gb(free)) GB free."
            return (CapacityOutlook(gauge: gauge, text: text, chart: chart), nil)
        }
        let spread = max(line.error * 2, line.slope * 0.2)
        let fast = line.slope + spread, slow = max(line.slope - spread, line.slope / 3)
        let soonest = max(1, (free / fast).rounded(.down)), latest = max(soonest + 1, (free / slow).rounded(.up))
        chart.fast = [last, ForecastPoint(time: last.time.addingTimeInterval(soonest * 60), value: totalGB)]
        chart.slow = [last, ForecastPoint(time: last.time.addingTimeInterval(latest * 60), value: totalGB)]
        let hourly = line.slope * 60
        guard soonest <= horizonMinutes else {
            let text = "Growing about \(gb(hourly)) GB an hour; at this rate the limit is more than an hour away."
            return (CapacityOutlook(gauge: gauge, text: text, chart: chart), nil)
        }
        let summary = "Based on recent memory growth, the available headroom may become insufficient within \(Int(soonest)) to \(Int(latest)) minutes if the current workload continues."
        let scoreAt = now.addingTimeInterval(latest * 60)
        let key = "memory|\(machine)"
        let forecast = Forecast(id: "\(key)@\(Int(now.timeIntervalSince1970))", key: key, kind: "memory", family: "deadline",
                                title: "Memory headroom may run out", subject: "\(machine == "here" ? StatusReport.machineName : machine) · Memory",
                                summary: summary, made: now, earliest: now.addingTimeInterval(soonest * 60), latest: scoreAt, scoreAt: scoreAt,
                                assumes: "The current workload continues and no model is unloaded.",
                                restsOn: "\(Int(span.rounded())) minutes of steady growth, one memory reading a minute.",
                                scoring: "At \(clock(scoreAt)), against what memory pressure and swap actually did.",
                                alternatives: ["A model loading or a long context filling, which stops by itself",
                                               "Files the system keeps in memory and would give back when asked"],
                                gauge: gauge, chart: chart, start: used, startSwap: samples.last?.swap)
        let outlook = CapacityOutlook(gauge: gauge, text: summary, chart: chart, forecast: forecast.id)
        return (outlook, forecast)
    }

    /// Whether a memory forecast held: memory nearly full, pressure raised, or swap grew, before its time was up.
    static func scoreMemory(_ forecast: Forecast, samples: [MachineSample]) -> String {
        guard let end = forecast.scoreAt else { return "unscored" }
        let window = samples.filter { $0.time >= forecast.made && $0.time <= end.addingTimeInterval(300) }
        guard window.count >= 3 else { return "unscored" }
        let swapStart = forecast.startSwap ?? window.first?.swap ?? 0
        let held = window.contains { ($0.memory ?? 0) >= 95 || ($0.pressure ?? 0) >= 2 || (($0.swap ?? 0) - swapStart) >= 0.25 }
        return held ? "held" : "missed"
    }

    // MARK: Queue

    /// One reading of a server's queue.
    struct QueueSample: Codable, Equatable {
        var time: Date
        var server: String
        var engine: String
        var model: String
        var waiting: Int
    }

    /// A queue that keeps growing, with how many may be waiting in ten minutes.
    static func queue(_ samples: [QueueSample], now: Date) -> [Forecast] {
        let groups = Dictionary(grouping: samples.filter { now.timeIntervalSince($0.time) <= 600 }) { "\($0.server)|\($0.model)" }
        return groups.keys.sorted().compactMap { name in
            guard let rows = groups[name]?.sorted(by: { $0.time < $1.time }), let first = rows.first, let last = rows.last,
                  rows.count >= 8, last.time.timeIntervalSince(first.time) >= 180, last.waiting >= 2 else { return nil }
            let points = rows.map { ForecastPoint(time: $0.time, value: Double($0.waiting)) }
            guard let line = fit(points), line.slope >= 0.1, line.r2 >= 0.5 else { return nil }
            let spread = max(line.error * 2, line.slope * 0.25)
            let low = max(last.waiting + 1, Int((Double(last.waiting) + max(0, line.slope - spread) * 10).rounded()))
            let high = max(low + 1, Int((Double(last.waiting) + (line.slope + spread) * 10).rounded()))
            let scoreAt = now.addingTimeInterval(600)
            let key = "queue|\(last.server)|\(last.model)"
            var chart = ForecastChart(unit: "requests", points: points)
            chart.fast = [points[points.count - 1], ForecastPoint(time: scoreAt, value: Double(high))]
            chart.slow = [points[points.count - 1], ForecastPoint(time: scoreAt, value: Double(low))]
            let minutes = Int((last.time.timeIntervalSince(first.time) / 60).rounded())
            return Forecast(id: "\(key)@\(Int(now.timeIntervalSince1970))", key: key, kind: "queue", family: "deadline",
                            title: "Requests may keep queuing up", subject: [last.model, last.engine, last.server].filter { !$0.isEmpty }.joined(separator: " · "),
                            summary: "\(last.waiting) requests wait now. At this rate, about \(low) to \(high) will be waiting in 10 minutes.",
                            made: now, earliest: scoreAt, latest: scoreAt, scoreAt: scoreAt,
                            assumes: "Requests keep arriving as they have and nothing frees a slot sooner.",
                            restsOn: "\(minutes) minutes of the engine's own count of waiting requests, a reading every 15 seconds.",
                            scoring: "At \(clock(scoreAt)), against how many requests the engine says are waiting.",
                            alternatives: ["A burst from one client that ends by itself", "Long requests that finish together and free their slots"],
                            chart: chart, start: Double(last.waiting))
        }
    }

    /// Whether a queue forecast held: more waiting at its time than when it was made.
    static func scoreQueue(_ forecast: Forecast, samples: [QueueSample]) -> String {
        guard let end = forecast.scoreAt, let start = forecast.start else { return "unscored" }
        let parts = forecast.key.split(separator: "|", maxSplits: 2).map(String.init)
        guard parts.count == 3 else { return "unscored" }
        let near = samples.filter { $0.server == parts[1] && $0.model == parts[2] && abs($0.time.timeIntervalSince(end)) <= 60 }
        guard let reading = near.min(by: { abs($0.time.timeIntervalSince(end)) < abs($1.time.timeIntervalSince(end)) }) else { return "unscored" }
        return Double(reading.waiting) >= start + 1 ? "held" : "missed"
    }

    // MARK: Slow trends

    /// The machine running hotter for the same power than at the start of its history.
    static func thermal(_ minutes: [MachineSample], machine: String, now: Date) -> Forecast? {
        let rows = minutes.filter { ($0.watts ?? 0) > 5 && hottest($0) != nil }
        guard let oldest = rows.first?.time, now.timeIntervalSince(oldest) >= 7 * 86_400 else { return nil }
        let recent = rows.filter { now.timeIntervalSince($0.time) <= 2 * 86_400 }
        let old = rows.filter { $0.time.timeIntervalSince(oldest) <= 2 * 86_400 }
        guard let power = Stats.percentile(recent.compactMap(\.watts), 0.5), power > 5 else { return nil }
        func alike(_ set: [MachineSample]) -> [MachineSample] { set.filter { abs(($0.watts ?? 0) - power) <= power * 0.15 } }
        let now2 = alike(recent), then = alike(old)
        guard now2.count >= 60, then.count >= 60, let hot = Stats.percentile(now2.compactMap(hottest), 0.5),
              let before = Stats.percentile(then.compactMap(hottest), 0.5) else { return nil }
        let rise = hot - before
        func share(_ set: [MachineSample]) -> Double { let t = set.compactMap(\.throttled); return t.isEmpty ? 0 : t.reduce(0, +) / Double(t.count) }
        let throttledNow = share(now2), throttledThen = share(then)
        guard rise >= 4 || throttledNow - throttledThen >= 0.02 else { return nil }
        let days = Int((now.timeIntervalSince(oldest) / 86_400).rounded())
        let name = machine == "here" ? StatusReport.machineName : machine
        var summary = String(format: "At about %.0f W, the hottest sensor reads %.0f °C %@ than %d days ago", power, abs(rise), rise >= 0 ? "higher" : "lower", days)
        if throttledNow - throttledThen >= 0.01 {
            summary += String(format: ", and time spent throttled rose from %.0f%% to %.0f%%", throttledThen * 100, throttledNow * 100)
        }
        summary += "."
        let key = "thermal|\(machine)"
        return Forecast(id: "\(key)@trend", key: key, kind: "thermal", family: "trend", title: "\(name) runs hotter for the same work",
                        subject: "\(name) · Heat · over \(days) days", summary: summary, made: now,
                        assumes: "Work at the same power heats the machine the same way, so a difference is the machine's.",
                        restsOn: "\(now2.count) minutes now and \(then.count) minutes \(days) days ago at \(Int(power.rounded())) W ± 15%.",
                        scoring: "A trend, not a deadline: it isn't scored.",
                        alternatives: ["A warmer room", "Dust in the fans or vents", "A different mix of work at the same power"])
    }

    static func hottest(_ sample: MachineSample) -> Double? {
        [sample.cpuTemp, sample.gpuTemp].compactMap { $0 }.max()
    }

    /// A model writing more slowly than at the start of its history, for like-for-like prompts.
    static func slowing(_ rows: [LoggedRequest], open: Set<String>, now: Date) -> [Forecast] {
        let earliest = now.timeIntervalSince1970 - 14 * 86_400
        let groups = Dictionary(grouping: rows.filter { $0.time >= earliest }) { "\($0.server)|\($0.model)" }
        return groups.keys.sorted().compactMap { name in
            guard let group = groups[name]?.sorted(by: { $0.time < $1.time }), let first = group.first, let last = group.last,
                  last.time - first.time >= 7 * 86_400, !open.contains("slower|\(name)") else { return nil }
            let old = group.filter { $0.time - first.time <= 4 * 86_400 }, recent = group.filter { last.time - $0.time <= 4 * 86_400 }
            let before = old.compactMap(\.writeSpeed).filter { $0 > 0.5 }, after = recent.compactMap(\.writeSpeed).filter { $0 > 0.5 }
            guard before.count >= 15, after.count >= 15, let speedThen = Stats.percentile(before, 0.5), let speedNow = Stats.percentile(after, 0.5),
                  speedThen > 0 else { return nil }
            // Only like for like: prompts of about the same length then and now.
            func prompt(_ set: [LoggedRequest]) -> Double? { Stats.percentile(set.map { Double($0.prompt) / Double(max(1, $0.requests)) }, 0.5) }
            guard let p0 = prompt(old), let p1 = prompt(recent), p0 > 0, p1 / p0 <= 1.3, p1 / p0 >= 0.77 else { return nil }
            let drop = 1 - speedNow / speedThen
            guard drop >= 0.1 else { return nil }
            let days = Int(((last.time - first.time) / 86_400).rounded())
            let key = "slowing|\(name)"
            return Forecast(id: "\(key)@trend", key: key, kind: "slowing", family: "trend",
                            title: String(format: "Writes %.0f%% slower than %d days ago", drop * 100, days),
                            subject: [last.model, last.engine, last.server].joined(separator: " · ") + " · over \(days) days",
                            summary: String(format: "%.1f tok/s now, against %.1f tok/s %d days ago, for prompts of about the same length.", speedNow, speedThen, days),
                            made: now, assumes: "Requests then and now are alike, since their prompts are about the same length.",
                            restsOn: "\(before.count) requests then and \(after.count) now.",
                            scoring: "A trend, not a deadline: it isn't scored.",
                            alternatives: ["Longer answers now, which write more slowly as the context grows", "Other programs sharing the machine",
                                           "Different settings or a different build of the engine"])
        }
    }

    // MARK: Track record

    static func label(_ kind: String) -> String {
        switch kind {
        case "memory": return "Memory headroom"
        case "queue": return "Queue building up"
        default: return kind
        }
    }

    /// How each kind of deadline forecast has done over the last 30 days.
    static func record(_ forecasts: [Forecast], now: Date) -> [ForecastRecord] {
        let since = now.addingTimeInterval(-recordDays * 86_400)
        let made = forecasts.filter { $0.isDeadline && $0.made >= since }
        let kinds = ["memory", "queue"].filter { kind in made.contains { $0.kind == kind } }
        return kinds.map { kind in
            let scored = made.filter { $0.kind == kind && ($0.outcome == "held" || $0.outcome == "missed") }
            let held = scored.filter { $0.outcome == "held" }.count
            var row = ForecastRecord(kind: kind, label: label(kind), held: held, scored: scored.count, note: "", tone: "grey")
            if scored.count < ForecastRecord.fewest { row.note = "Too few to judge yet" }
            else if row.trusted { row.note = "Notifies"; row.tone = "green" }
            else { row.note = "Low confidence, never notifies"; row.tone = "amber" }
            return row
        }
    }
}

// MARK: - Forecasts over time

/// Every deadline forecast made, kept for the track record in `forecasts.json` for 30 days, with the recent
/// queue readings it needs. One forecast of each kind and subject waits at a time: a forecast isn't moved
/// once made, so it can be scored fairly.
@MainActor final class ForecastStore {
    static let shared = ForecastStore()
    private(set) var forecasts: [Forecast] = []
    private(set) var outlook: CapacityOutlook?
    private var queue: [Forecasts.QueueSample] = []
    private var trends: [Forecast] = []
    private var trendsAt = Date.distantPast
    private var notForecast: [String] = []

    private static var url: URL { AppPaths.support.appendingPathComponent("forecasts.json") }

    private struct Saved: Codable {
        var forecasts: [Forecast]
    }

    private init() {
        if let data = try? Data(contentsOf: Self.url), let saved = try? StatusReport.decoder.decode(Saved.self, from: data) {
            forecasts = saved.forecasts
        }
    }

    /// Reads the servers and the machine, makes what is new, and scores what is due.
    func observe(now: Date = Date()) {
        let servers = EngineMonitor.shared.servers.map(StatusReport.server).filter(\.isUp)
        for server in servers {
            guard let waiting = server.deferredRequests else { continue }
            queue.append(Forecasts.QueueSample(time: now, server: UsageStore.serverKey(host: server.host, port: server.port),
                                               engine: server.engine, model: server.model, waiting: waiting))
        }
        queue.removeAll { now.timeIntervalSince($0.time) > 1_800 }
        let blind = Set(servers.filter { $0.deferredRequests == nil }.map(\.engine))
        notForecast = blind.isEmpty ? [] : ["queue build-up on \(Self.list(blind.sorted())), because their queues are not visible"]

        let machine = MachineMonitor.shared
        let samples = machine.history.minutes.filter { now.timeIntervalSince($0.time) <= 1_800 } + (machine.history.recent.last.map { [$0] } ?? [])
        let total = machine.current?.memory.totalGB ?? 0
        let memory = Forecasts.memory(samples, totalGB: total, machine: "here", now: now)
        outlook = memory.outlook
        let made = (memory.forecast.map { [$0] } ?? []) + Forecasts.queue(queue, now: now)
        var changed = false
        for forecast in made where !forecasts.contains(where: { $0.key == forecast.key && $0.outcome == nil }) {
            forecasts.append(forecast)
            changed = true
        }
        for index in forecasts.indices where forecasts[index].outcome == nil {
            guard let due = forecasts[index].scoreAt, now >= due.addingTimeInterval(forecasts[index].kind == "memory" ? 300 : 60) else { continue }
            forecasts[index].outcome = forecasts[index].kind == "memory"
                ? Forecasts.scoreMemory(forecasts[index], samples: machine.history.minutes)
                : Forecasts.scoreQueue(forecasts[index], samples: queue)
            forecasts[index].scored = now
            changed = true
        }
        let before = forecasts.count
        forecasts.removeAll { now.timeIntervalSince($0.made) > Forecasts.recordDays * 86_400 }
        if changed || forecasts.count != before { save() }

        // Slow trends move slowly: worked out again every ten minutes.
        if now.timeIntervalSince(trendsAt) >= 600 {
            trendsAt = now
            let open = Set(InsightStore.shared.insights.filter(\.isOpen).map(\.rule))
            trends = (Forecasts.thermal(machine.history.minutes, machine: "here", now: now).map { [$0] } ?? [])
                + Forecasts.slowing(RequestLogStore.shared.rows(since: now.timeIntervalSince1970 - 14 * 86_400), open: open, now: now)
        }
    }

    /// What the Forecasts tab and the Capacity outlook card show.
    func report(now: Date = Date()) -> ForecastsReport {
        let waiting = forecasts.filter { $0.outcome == nil && ($0.scoreAt ?? now) > now }.sorted { $0.made > $1.made }
        return ForecastsReport(forecasts: waiting + trends, record: Forecasts.record(forecasts, now: now), outlook: outlook, notForecast: notForecast)
    }

    private func save() {
        // The app showing the background service's figures leaves its files to the service.
        guard !ServiceLink.isClient else { return }
        guard let data = try? StatusReport.encode(Saved(forecasts: forecasts)) else { return }
        try? data.write(to: Self.url, options: .atomic)
    }

    nonisolated static func list(_ names: [String]) -> String {
        names.count <= 1 ? names.joined() : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }
}

// MARK: Shown from the background service

extension ForecastStore: MirroredStore {
    struct Mirror: Codable {
        var forecasts: [Forecast]
        var trends: [Forecast]
        var outlook: CapacityOutlook?
        var notForecast: [String]
    }

    func mirror(since: Double?) -> Mirror { Mirror(forecasts: forecasts, trends: trends, outlook: outlook, notForecast: notForecast) }

    func adopt(_ mirror: Mirror) -> Double? {
        forecasts = mirror.forecasts
        trends = mirror.trends
        outlook = mirror.outlook
        notForecast = mirror.notForecast
        return nil
    }
}
