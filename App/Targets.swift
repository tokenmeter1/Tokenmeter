import Foundation

/// A target the user declares for a model or a server: "first token under 2 s for 95% of requests, over 7 days".
/// It is judged only on requests that already happened (the request log) and on Tokenmeter's own polling, so
/// it sends nothing to an engine. A target lives on the machine that serves the model, whose service judges it
/// and alerts with no window open.
struct ServiceTarget: Codable, Equatable, Identifiable, Sendable {
    enum Figure: String, Codable, CaseIterable, Sendable {
        /// Seconds to the first token: the client's wait where the Engine Proxy or an agent timed it, else the
        /// engine's own.
        case firstToken
        /// Tokens written per second.
        case writeSpeed
        /// Seconds for the whole request, as the client felt it where known.
        case wholeRequest
        /// Requests that didn't fail.
        case success
        /// The server answering Tokenmeter's polling.
        case up

        var title: String {
            switch self {
            case .firstToken: return "Time to First Token"
            case .writeSpeed: return "Writing Speed"
            case .wholeRequest: return "Whole Request"
            case .success: return "Successful Requests"
            case .up: return "Server Answering"
            }
        }

        /// Whether a request meets it by being at most the threshold (times) or at least (speed). Success and
        /// up have no threshold: a request succeeded or not, the server answered or not.
        var under: Bool { self == .firstToken || self == .wholeRequest }
        var hasThreshold: Bool { self == .firstToken || self == .writeSpeed || self == .wholeRequest }
        var unit: String { self == .writeSpeed ? "tok/s" : hasThreshold ? "s" : "" }
    }

    var id: String
    /// The server, as the request log names it ("localhost:8080").
    var server: String
    /// The model; nil for every model on the server.
    var model: String?
    var figure: Figure
    /// Seconds or tokens a second; nil for success and up.
    var threshold: Double?
    /// The share that must meet it, in percent: 95 means 95% of requests (or of the time, for up).
    var percent: Double
    /// The window it is judged over, in days.
    var days: Double = 7
    /// Whether it alerts when it burns its budget.
    var alert: Bool = true
    var created: Double

    /// "First token under 2 s for 95% of requests", "Server answering 99.5% of the time".
    var sentence: String {
        let share = Self.number(percent) + "%"
        switch figure {
        case .firstToken: return "First token under \(Self.number(threshold ?? 0)) s for \(share) of requests"
        case .writeSpeed: return "Writing at \(Self.number(threshold ?? 0)) tok/s or more for \(share) of requests"
        case .wholeRequest: return "Whole request under \(Self.number(threshold ?? 0)) s for \(share) of requests"
        case .success: return "\(share) of requests succeed"
        case .up: return (isAllServers ? "Every server answering " : "Server answering ") + "\(share) of the time"
        }
    }

    /// The server a target set for every server on its machine names ("All servers").
    static let allServers = "*"
    var isAllServers: Bool { server == Self.allServers }
    /// The server in words: "localhost:8080", or "every server".
    var serverName: String { isAllServers ? "every server" : server }

    /// Whom it is about: "qwen3.6-27b on localhost:8080", "every model on localhost:8080" or "every model on
    /// every server".
    var scope: String { (model ?? "every model") + " on " + serverName }

    static func number(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e9 ? String(Int(value)) : String(format: "%g", value)
    }

    /// The share that may miss: 5% for a 95% target.
    var budget: Double { max(0.0001, 1 - percent / 100) }

    /// The target `input` describes, or what is wrong with it.
    static func make(_ input: Input, id: String, now: Date) -> Result<ServiceTarget, TargetProblem> {
        guard let figure = Figure(rawValue: input.figure) else {
            return .failure(.init("The figure is firstToken, writeSpeed, wholeRequest, success or up."))
        }
        var server = input.server.trimmingCharacters(in: .whitespaces).lowercased()
        if server == "all" { server = allServers }
        guard server == allServers || (!server.isEmpty && server.contains(":")) else {
            return .failure(.init("Say the server as host:port, such as localhost:8080, or * for every server."))
        }
        let model = input.model?.trimmingCharacters(in: .whitespaces)
        guard let percent = input.percent, percent >= 50, percent < 100 else {
            return .failure(.init("The share is from 50 up to (not including) 100 percent, such as 95 or 99.5."))
        }
        var threshold: Double?
        if figure.hasThreshold {
            guard let value = input.threshold, value > 0, value < 100_000 else {
                return .failure(.init(figure == .writeSpeed ? "Say the speed in tokens a second, such as 25." : "Say the time in seconds, such as 2."))
            }
            threshold = value
        }
        let days = input.days ?? 7
        guard [1, 7, 30].contains(days) else { return .failure(.init("The window is 1, 7 or 30 days.")) }
        if figure == .up, let model, !model.isEmpty { return .failure(.init("Server answering is about the whole server, not one model.")) }
        return .success(ServiceTarget(id: id, server: server, model: model?.isEmpty == false ? model : nil, figure: figure, threshold: threshold,
                                      percent: percent, days: days, alert: input.alert ?? true, created: now.timeIntervalSince1970))
    }

    /// What a target is given (`POST /targets`, `tokenmeter targets add`).
    struct Input: Codable, Sendable {
        var server: String
        var model: String?
        var figure: String
        var threshold: Double?
        var percent: Double?
        var days: Double?
        var alert: Bool?
    }
}

struct TargetProblem: Error, Equatable {
    let text: String
    init(_ text: String) { self.text = text }
}

/// When a server answered Tokenmeter's polling and when not, as runs: kept a little longer than the longest
/// window, for the "Server answering" targets.
struct UptimeRuns: Codable, Equatable, Sendable {
    struct Run: Codable, Equatable, Sendable {
        var from: Double
        var to: Double
        var up: Bool
    }
    /// Gaps longer than this between two looks aren't counted either way (the service wasn't running).
    static let gap: TimeInterval = 90
    static let keep: TimeInterval = 31 * 86_400

    var runs: [Run] = []

    /// Notes that the server was (or wasn't) answering at `now`.
    mutating func note(up: Bool, now: Date) {
        let at = now.timeIntervalSince1970
        if var last = runs.last, at - last.to <= Self.gap, at >= last.to {
            if last.up == up {
                last.to = at
                runs[runs.count - 1] = last
                return
            }
            // The change happened somewhere between the two looks: split the difference.
            let middle = (last.to + at) / 2
            runs[runs.count - 1].to = middle
            runs.append(Run(from: middle, to: at, up: up))
        } else {
            runs.append(Run(from: at, to: at, up: up))
        }
        let cutoff = at - Self.keep
        if let first = runs.first, first.to < cutoff { runs.removeAll { $0.to < cutoff } }
    }

    /// Seconds watched and seconds answering between `from` and `to`.
    func seconds(from: Double, to: Double) -> (watched: Double, up: Double) {
        var watched = 0.0, up = 0.0
        for run in runs where run.to > from && run.from < to {
            let span = min(run.to, to) - max(run.from, from)
            guard span > 0 else { continue }
            watched += span
            if run.up { up += span }
        }
        return (watched, up)
    }
}

/// How a target stands: how much of its budget is left, how fast it is burning, and the latest misses.
struct TargetStatus: Codable, Equatable, Sendable {
    enum State: String, Codable, Sendable {
        /// No request (or no watching) in the window yet.
        case nothing
        /// Fewer than `TargetJudge.fewest` in the long window: too few to judge.
        case tooFew
        case ok
        /// Burning at least 14× over the last hour, and still over the last 5 minutes.
        case burningFast
        /// At least 3× over 6 hours, and still over the last 30 minutes.
        case burningSteadily
        /// The window's budget is spent: every miss from now breaks the target.
        case usedUp
    }

    struct Miss: Codable, Equatable, Sendable {
        var time: Double
        /// The figure the request had (nil for a failure).
        var value: Double?
        var model: String
        var client: String?
    }

    var state: State
    /// Requests (or minutes watched, for up) judged in the window, and all the requests in scope, summed rows
    /// included: "judged on 412 of 520 requests".
    var judged: Int
    var inScope: Int
    var met: Int
    /// The share that met it, 0 to 1; nil with nothing judged.
    var share: Double?
    /// The budget left, 1 (untouched) down to 0 (spent) and below.
    var budgetLeft: Double?
    /// Burn rates: the share missing over each window divided by the share allowed. 1 spends the budget exactly
    /// by the window's end.
    var burn5m: Double?
    var burn30m: Double?
    var burn1h: Double?
    var burn6h: Double?
    var misses: [Miss]

    /// What the card says in one line.
    func text(_ target: ServiceTarget) -> String {
        switch state {
        case .nothing: return "Nothing to judge yet."
        case .tooFew:
            return target.figure == .up ? "Watched for \(judged) minutes: too few to judge (at least \(TargetJudge.fewest))."
                : "\(judged) request\(judged == 1 ? "" : "s") in the window: too few to judge (at least \(TargetJudge.fewest))."
        default:
            let left = Int(((budgetLeft ?? 0) * 100).rounded())
            let met = Int(((share ?? 0) * 1000).rounded()) / 10
            let what = target.figure == .up ? "of the time" : "of \(judged) request\(judged == 1 ? "" : "s")"
                + (inScope > judged ? " (judged on \(judged) of \(inScope); totals-only rows left out)" : "")
            var line = "Met for \(TargetSpell.percent(Double(met))) \(what). "
            switch state {
            case .burningFast: line += "Burning fast: \(TargetSpell.burn(burn1h)) over the last hour."
            case .burningSteadily: line += "Burning steadily: \(TargetSpell.burn(burn6h)) over 6 hours."
            case .usedUp: line += "The budget for the window is used up."
            default: line += "\(max(left, 0))% of the budget left."
            }
            return line
        }
    }
}

enum TargetSpell {
    static func percent(_ value: Double) -> String { (value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)) + "%" }
    static func burn(_ value: Double?) -> String { value.map { String(format: $0 >= 10 ? "%.0f×" : "%.1f×", $0) } ?? "–" }
}

/// Judges targets on the request log and the uptime runs. Pure: no clock, no store.
enum TargetJudge {
    /// A rule waits for this many requests (or minutes watched) in its long window.
    static let fewest = 20
    static let fastBurn = 14.0
    static let steadyBurn = 3.0

    /// The figure `row` had for `figure`, nil when the row doesn't say; for success, 1 or 0.
    static func value(_ row: LoggedRequest, _ figure: ServiceTarget.Figure) -> Double? {
        switch figure {
        case .firstToken:
            if let ms = row.outsideFirstTokenMs, ms > 0 { return ms / 1000 }
            if let ms = row.firstTokenMs, ms > 0 { return ms / 1000 }
            if let ms = row.prefillMs, ms > 0 { return ms / 1000 }
            return nil
        case .writeSpeed:
            return row.writeSpeed
        case .wholeRequest:
            if let ms = row.outsideTotalMs, ms > 0 { return ms / 1000 }
            if let ms = row.totalMs, ms > 0 { return ms / 1000 }
            if let prefill = row.prefillMs, let decode = row.decodeMs, prefill + decode > 0 { return (prefill + decode) / 1000 }
            return nil
        case .success:
            // A client that went away isn't the server failing: not judged.
            if row.stream?.end == "cancelled" { return nil }
            let failed = row.stream.map { $0.end == "error" || $0.end == "timeout" } ?? false
                || ["error", "failed", "abort"].contains((row.finish ?? "").lowercased())
            return failed ? 0 : 1
        case .up:
            return nil
        }
    }

    static func meets(_ value: Double, _ target: ServiceTarget) -> Bool {
        switch target.figure {
        case .success: return value >= 1
        case .writeSpeed: return value >= (target.threshold ?? 0)
        default: return value <= (target.threshold ?? .infinity)
        }
    }

    /// Whether `row` is one request with its own figures, about `target`'s server and model.
    static func inScope(_ row: LoggedRequest, _ target: ServiceTarget) -> Bool {
        (target.isAllServers || row.server.lowercased() == target.server) && (target.model == nil || row.model.lowercased() == target.model?.lowercased())
    }

    static func judgeable(_ row: LoggedRequest) -> Bool { row.requests == 1 && (row.perRequest == true || row.outsideBy != nil) }

    static func judge(_ target: ServiceTarget, rows: [LoggedRequest], uptime: UptimeRuns?, now: Date) -> TargetStatus {
        let end = now.timeIntervalSince1970
        let start = end - target.days * 86_400
        if target.figure == .up { return judgeUp(target, uptime ?? UptimeRuns(), start: start, end: end) }
        // Every request in the window, and those that can be judged with their outcome.
        var inScope = 0
        var judged: [(time: Double, met: Bool, row: LoggedRequest, value: Double)] = []
        for row in rows where row.time >= start && row.time <= end && Self.inScope(row, target) {
            inScope += row.requests
            guard judgeable(row), let value = value(row, target.figure) else { continue }
            judged.append((row.time, meets(value, target), row, value))
        }
        guard !judged.isEmpty else { return TargetStatus(state: .nothing, judged: 0, inScope: inScope, met: 0, misses: []) }
        let met = judged.filter(\.met).count
        func burn(_ seconds: TimeInterval) -> (Double?, Int) {
            let recent = judged.filter { $0.time > end - seconds }
            guard !recent.isEmpty else { return (nil, 0) }
            let missing = Double(recent.filter { !$0.met }.count) / Double(recent.count)
            return (missing / target.budget, recent.count)
        }
        let (b5, _) = burn(300), (b30, _) = burn(1800), (b1h, n1h) = burn(3600), (b6h, n6h) = burn(21_600)
        let share = Double(met) / Double(judged.count)
        let left = 1 - (1 - share) / target.budget
        let misses = judged.filter { !$0.met }.suffix(5).reversed().map {
            TargetStatus.Miss(time: $0.time, value: target.figure == .success ? nil : $0.value, model: $0.row.model, client: $0.row.client)
        }
        let state = Self.state(judged: judged.count, left: left, burn5m: b5, burn30m: b30, burn1h: b1h, judged1h: n1h, burn6h: b6h, judged6h: n6h)
        return TargetStatus(state: state, judged: judged.count, inScope: inScope, met: met, share: share, budgetLeft: left,
                            burn5m: b5, burn30m: b30, burn1h: b1h, burn6h: b6h, misses: Array(misses))
    }

    /// The rules, in order of how loud they are. Each long window needs `fewest` to judge; the short window
    /// confirms it is still happening, so the alert clears soon after things recover.
    static func state(judged: Int, left: Double, burn5m: Double?, burn30m: Double?, burn1h: Double?, judged1h: Int,
                      burn6h: Double?, judged6h: Int) -> TargetStatus.State {
        if judged1h >= fewest, (burn1h ?? 0) >= fastBurn, (burn5m ?? 0) >= fastBurn { return .burningFast }
        if judged6h >= fewest, (burn6h ?? 0) >= steadyBurn, (burn30m ?? 0) >= steadyBurn { return .burningSteadily }
        guard judged >= fewest else { return .tooFew }
        return left <= 0 ? .usedUp : .ok
    }

    /// "Server answering": judged by the minute on the uptime runs.
    static func judgeUp(_ target: ServiceTarget, _ uptime: UptimeRuns, start: Double, end: Double) -> TargetStatus {
        let whole = uptime.seconds(from: start, to: end)
        guard whole.watched >= 60 else { return TargetStatus(state: .nothing, judged: 0, inScope: 0, met: 0, misses: []) }
        func burn(_ seconds: TimeInterval) -> (Double?, Int) {
            let part = uptime.seconds(from: end - seconds, to: end)
            guard part.watched > 0 else { return (nil, 0) }
            return ((1 - part.up / part.watched) / target.budget, Int(part.watched / 60))
        }
        let (b5, _) = burn(300), (b30, _) = burn(1800), (b1h, n1h) = burn(3600), (b6h, n6h) = burn(21_600)
        let share = whole.up / whole.watched
        let left = 1 - (1 - share) / target.budget
        let minutes = Int(whole.watched / 60)
        let downs = uptime.runs.filter { !$0.up && $0.to > start }.suffix(5).reversed()
            .map { TargetStatus.Miss(time: $0.from, value: ($0.to - $0.from) / 60, model: "", client: nil) }
        let state = Self.state(judged: minutes, left: left, burn5m: b5, burn30m: b30, burn1h: b1h, judged1h: n1h, burn6h: b6h, judged6h: n6h)
        return TargetStatus(state: state, judged: minutes, inScope: minutes, met: Int(whole.up / 60), share: share, budgetLeft: left,
                            burn5m: b5, burn30m: b30, burn1h: b1h, burn6h: b6h, misses: Array(downs))
    }

    /// The alert a target's state calls for: Critical when burning fast, Warning when burning steadily or used
    /// up; nil when it is within its budget (or can't be judged).
    static func alert(_ target: ServiceTarget, _ status: TargetStatus, machine: String) -> MonitorAlert? {
        let title: String, severity: AlertSeverity
        switch status.state {
        case .burningFast: title = "Target burning fast: \(target.model ?? target.serverName)"; severity = .critical
        case .burningSteadily: title = "Target burning steadily: \(target.model ?? target.serverName)"; severity = .warning
        case .usedUp: title = "Target's budget used up: \(target.model ?? target.serverName)"; severity = .warning
        default: return nil
        }
        var body = target.sentence + " (" + target.scope + "). " + status.text(target)
        if let miss = status.misses.first {
            let value = miss.value.map { target.figure == .up ? String(format: "down %.0f min", $0) : ServiceTarget.number($0) + " " + target.figure.unit }
            body += " Latest miss: " + (value ?? "failed") + (miss.client.map { " for \($0)" } ?? "") + "."
        }
        return MonitorAlert(id: "target:\(target.id)", title: title, body: body, severity: severity, machine: machine)
    }

    /// Check Against Last Week: the target replayed over each of the last `days` days of logged requests (or
    /// uptime), before it is saved. Only reads the log.
    struct Replay: Codable, Equatable, Sendable {
        struct Day: Codable, Equatable, Sendable {
            /// The day's start, in seconds since 1970 (this machine's midnight).
            var day: Double
            var judged: Int
            var met: Int
            /// Whether the day met the target; nil with nothing to judge.
            var ok: Bool?
        }
        var days: [Day]
        /// The hour with the most misses, and how many of how many missed.
        var worstHour: Double?
        var worstMissed: Int
        var worstOf: Int
        var sentence: String
    }

    static func replay(_ target: ServiceTarget, rows: [LoggedRequest], uptime: UptimeRuns?, now: Date, days count: Int = 7,
                       calendar: Calendar = .current) -> Replay {
        let today = calendar.startOfDay(for: now)
        var days: [Replay.Day] = []
        var hours: [Double: (missed: Int, of: Int)] = [:]
        for back in stride(from: count - 1, through: 0, by: -1) {
            guard let start = calendar.date(byAdding: .day, value: -back, to: today),
                  let end = calendar.date(byAdding: .day, value: 1, to: start) else { continue }
            let from = start.timeIntervalSince1970, to = min(end, now).timeIntervalSince1970
            var judged = 0, met = 0
            if target.figure == .up {
                let part = (uptime ?? UptimeRuns()).seconds(from: from, to: to)
                judged = Int(part.watched / 60)
                met = Int(part.up / 60)
                for run in (uptime?.runs ?? []) where !run.up && run.to > from && run.from < to {
                    let hour = floor(run.from / 3600) * 3600
                    hours[hour, default: (0, 60)].missed += Int(((min(run.to, to) - max(run.from, from)) / 60).rounded())
                }
            } else {
                for row in rows where row.time >= from && row.time < to && inScope(row, target) && judgeable(row) {
                    guard let value = value(row, target.figure) else { continue }
                    judged += 1
                    let good = meets(value, target)
                    if good { met += 1 }
                    let hour = floor(row.time / 3600) * 3600
                    hours[hour, default: (0, 0)].of += 1
                    if !good { hours[hour, default: (0, 0)].missed += 1 }
                }
            }
            let ok: Bool? = judged == 0 ? nil : Double(met) / Double(judged) >= target.percent / 100
            days.append(Replay.Day(day: from, judged: judged, met: met, ok: ok))
        }
        let worst = hours.filter { $0.value.missed > 0 }.max { ($0.value.missed, $1.key) < ($1.value.missed, $0.key) }
        let judgedDays = days.filter { $0.ok != nil }
        var sentence: String
        if judgedDays.isEmpty {
            sentence = "Nothing in the last \(count) days to check it against."
        } else {
            let good = judgedDays.filter { $0.ok == true }.count
            sentence = "Would have met it on \(good) of \(judgedDays.count) day\(judgedDays.count == 1 ? "" : "s") with " + (target.figure == .up ? "watching" : "requests")
            if let worst {
                let format = DateFormatter()
                format.calendar = calendar
                format.timeZone = calendar.timeZone
                format.locale = Locale(identifier: "en_US_POSIX")
                format.dateFormat = "EEEE HH:00"
                let what = target.figure == .up ? "down \(worst.value.missed) min" : "\(worst.value.missed) of \(worst.value.of) missed"
                sentence += "; missed most on \(format.string(from: Date(timeIntervalSince1970: worst.key))) (\(what))"
            }
            sentence += "."
        }
        return Replay(days: days, worstHour: worst?.key, worstMissed: worst?.value.missed ?? 0, worstOf: worst?.value.of ?? 0, sentence: sentence)
    }

    /// Start From Normal: the 95th percentile of what the requests had over the window, plus 25% (minus, for a
    /// speed), rounded to a number one would write; nil with fewer than `fewest` requests.
    static func suggestion(_ figure: ServiceTarget.Figure, server: String, model: String?, rows: [LoggedRequest], now: Date, days: Double = 7) -> Double? {
        guard figure.hasThreshold else { return nil }
        let probe = ServiceTarget(id: "", server: server.lowercased(), model: model, figure: figure, threshold: nil, percent: 95, days: days, created: 0)
        let start = now.timeIntervalSince1970 - days * 86_400
        let values = rows.filter { $0.time >= start && inScope($0, probe) && judgeable($0) }.compactMap { value($0, figure) }.sorted()
        guard values.count >= fewest else { return nil }
        let at = figure == .writeSpeed ? values[Int(Double(values.count - 1) * 0.05)] * 0.75 : values[Int(Double(values.count - 1) * 0.95)] * 1.25
        return round(at)
    }

    /// A number one would write: 2 significant figures.
    static func round(_ value: Double) -> Double {
        guard value > 0 else { return value }
        let digits = 1 - Int(floor(log10(value)))
        let scale = pow(10, Double(abs(digits)))
        return digits >= 0 ? (value * scale).rounded() / scale : (value / scale).rounded() * scale
    }
}
