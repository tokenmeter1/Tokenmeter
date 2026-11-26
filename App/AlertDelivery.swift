import Foundation

/// The rate limit on alerts (Settings › Alerts › Rate Limit): at most `count` alerts every `minutes`, 1 every 2
/// minutes until changed. What comes faster is held, never dropped: when the window opens the held ones go out
/// as one summary. The same alert told again within ten minutes (two machines of the mesh both seeing a third one
/// stop answering) is sent once. Pure logic, no clock or system calls.
struct AlertThrottle {
    static let countKey = "alertRateCount"
    static let minutesKey = "alertRateMinutes"
    static let defaultCount = 1
    static let defaultMinutes = 2.0
    /// The same alert within this many seconds is a duplicate.
    static let duplicateWindow: TimeInterval = 600
    /// Held alerts beyond this many are summed up by count only.
    static let holdAtMost = 200

    struct Limit: Equatable, Sendable {
        var count: Int
        /// 0 sends every alert as it comes.
        var minutes: Double
        var window: TimeInterval { minutes * 60 }

        /// What is saved, kept within 1 to 60 alerts and 0 to 60 minutes.
        static func clamped(count: Int, minutes: Double) -> Limit {
            Limit(count: min(max(count, 1), 60), minutes: min(max(minutes, 0), 60))
        }

        /// "1 alert every 2 minutes", "3 alerts every 5 minutes", or "No limit".
        var text: String {
            guard minutes > 0 else { return "No limit" }
            let span = minutes == 1 ? "minute" : minutes == minutes.rounded() ? "\(Int(minutes)) minutes" : String(format: "%.1f minutes", minutes)
            return "\(count) alert\(count == 1 ? "" : "s") every \(span)"
        }
    }

    static var limit: Limit {
        let defaults = Prefs.defaults
        let count = defaults.object(forKey: countKey) == nil ? defaultCount : defaults.integer(forKey: countKey)
        let minutes = defaults.object(forKey: minutesKey) == nil ? defaultMinutes : defaults.double(forKey: minutesKey)
        return .clamped(count: count, minutes: minutes)
    }

    enum Outcome: String, Codable, Sendable {
        /// Goes out now.
        case send
        /// Waits for the window to open.
        case held
        /// Already told within ten minutes.
        case duplicate
        /// An all clear for an alert still held: neither goes out.
        case eased
    }

    private(set) var sent: [Date] = []
    private(set) var held: [MonitorAlert] = []
    private var seen: [String: Date] = [:]

    /// What makes two alerts the same one: the id and whether it is the all clear, and the machine it is about,
    /// except for a machine that stopped answering, which its peers tell by its name.
    static func key(_ alert: MonitorAlert) -> String {
        let place = alert.id.hasPrefix("offline:") ? "" : (alert.machine ?? "").lowercased()
        return "\(place)/\(alert.id)/\(alert.resolved)"
    }

    mutating func offer(_ alert: MonitorAlert, limit: Limit, now: Date) -> Outcome {
        seen = seen.filter { now.timeIntervalSince($0.value) < Self.duplicateWindow }
        let key = Self.key(alert)
        if seen[key] != nil { return .duplicate }
        seen[key] = now
        if alert.resolved, let index = held.firstIndex(where: { !$0.resolved && $0.id == alert.id && $0.machine == alert.machine }) {
            held.remove(at: index)
            return .eased
        }
        // An alert told again after its all clear is news again.
        if !alert.resolved { seen.removeValue(forKey: Self.key(MonitorAlert(id: alert.id, title: "", body: "", resolved: true, machine: alert.machine))) }
        else { seen.removeValue(forKey: Self.key(MonitorAlert(id: alert.id, title: "", body: "", machine: alert.machine))) }
        if room(limit: limit, now: now) {
            sent.append(now)
            return .send
        }
        held.append(alert)
        if held.count > Self.holdAtMost { held.removeFirst(held.count - Self.holdAtMost) }
        return .held
    }

    /// The held alerts once the window has room: the one alone, or a summary of them all.
    mutating func due(limit: Limit, now: Date) -> (alert: MonitorAlert, covers: [MonitorAlert])? {
        guard !held.isEmpty, room(limit: limit, now: now) else { return nil }
        let covers = held
        held = []
        sent.append(now)
        return (Self.summary(covers, now: now), covers)
    }

    private mutating func room(limit: Limit, now: Date) -> Bool {
        guard limit.minutes > 0 else { return true }
        sent.removeAll { now.timeIntervalSince($0) >= limit.window }
        return sent.count < limit.count
    }

    /// One alert standing for those held: "3 alerts held back" with a line each, as loud as the loudest of them.
    static func summary(_ alerts: [MonitorAlert], now: Date) -> MonitorAlert {
        if alerts.count == 1 { return alerts[0] }
        let lines = alerts.prefix(12).map { alert -> String in
            let place = alert.machine.map { " (\($0))" } ?? ""
            return "• " + (alert.resolved ? "Eased: " : "") + alert.title + place
        }
        let more = alerts.count > 12 ? ["… and \(alerts.count - 12) more."] : []
        let machines = Set(alerts.compactMap(\.machine))
        return MonitorAlert(id: "summary:\(Int(now.timeIntervalSince1970))", title: "\(alerts.count) alerts held back by the rate limit",
                            body: (lines + more).joined(separator: "\n"),
                            severity: alerts.map(\.severity).max() ?? .warning, resolved: alerts.allSatisfy(\.resolved),
                            machine: machines.count == 1 ? machines.first : nil)
    }
}

/// Which machine of the mesh sends the alerts: the first one, by name, that this machine reaches (itself always
/// counts). Every machine works it out the same way from the same list, so they agree; when the sender stops
/// answering, the next one on the list takes over by itself.
enum AlertSender {
    struct Candidate: Equatable, Sendable {
        var id: String
        var name: String
        /// Where it is reached ("host:port"); nil for this machine.
        var address: String?
        var reachable: Bool
    }

    static func order(_ candidates: [Candidate]) -> [Candidate] {
        candidates.sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
    }

    /// The machines to try, in order, up to and including this one: those ahead of it that it reaches.
    static func tries(_ candidates: [Candidate], me: String) -> [Candidate] {
        var result: [Candidate] = []
        for candidate in order(candidates) {
            if candidate.id == me { result.append(candidate); break }
            if candidate.reachable, candidate.address != nil { result.append(candidate) }
        }
        return result
    }
}

/// What one channel said about one alert: nil when it took it.
struct ChannelResult: Codable, Equatable, Sendable {
    var channel: String
    var problem: String?
}

/// One alert as the log keeps it: what it said, what happened to it, and what each channel answered.
struct AlertLogEntry: Codable, Equatable, Sendable, Identifiable {
    enum Outcome: String, Codable, Sendable {
        /// Sent to the channels, whose answers are in `channels`.
        case sent
        /// Held by the rate limit, then sent in a summary.
        case held, summed
        /// Already told within ten minutes.
        case duplicate
        /// Eased before it was sent, so neither it nor its all clear went out.
        case eased
        /// Handed to the mesh's sender, named in `to`.
        case handed
        /// No channel is set, so only this desktop showed it.
        case local
    }

    var id: Int
    var time: Double
    var alert: MonitorAlert
    var outcome: Outcome
    var to: String?
    var channels: [ChannelResult]

    /// "Sent to ntfy", "Handed to studio", "Held by the rate limit" …
    var outcomeText: String {
        switch outcome {
        case .sent:
            let failed = channels.filter { $0.problem != nil }
            if channels.isEmpty { return "Sent" }
            if failed.isEmpty { return "Sent to " + channels.map(\.channel).joined(separator: ", ") }
            return failed.map { "\($0.channel): \($0.problem ?? "")" }.joined(separator: "; ")
        case .held: return "Held by the rate limit"
        case .summed: return "Sent in a summary"
        case .duplicate: return "Already told"
        case .eased: return "Eased before it was sent"
        case .handed: return "Handed to \(to ?? "the sender")"
        case .local: return "No channel set: this desktop only"
        }
    }
}

/// The last 30 days of alerts (`GET /alerts/log`, `tokenmeter alerts log`, Settings › Alerts › Recent Alerts),
/// kept in alerts-log.json beside the other files.
@MainActor
final class AlertLog {
    static let shared = AlertLog()
    static let keepDays = 30.0
    static let keepAtMost = 2000

    private(set) var entries: [AlertLogEntry]
    private var next: Int

    private static var url: URL { AppPaths.support.appendingPathComponent("alerts-log.json") }

    private init() {
        let saved = (try? Data(contentsOf: Self.url)).flatMap { try? JSONDecoder().decode([AlertLogEntry].self, from: $0) } ?? []
        entries = saved
        next = (saved.map(\.id).max() ?? 0) + 1
    }

    @discardableResult
    func add(_ alert: MonitorAlert, _ outcome: AlertLogEntry.Outcome, to: String? = nil, now: Date = Date()) -> Int {
        let id = next
        next += 1
        entries.append(AlertLogEntry(id: id, time: now.timeIntervalSince1970, alert: alert, outcome: outcome, to: to, channels: []))
        let cutoff = now.timeIntervalSince1970 - Self.keepDays * 86_400
        entries.removeAll { $0.time < cutoff }
        if entries.count > Self.keepAtMost { entries.removeFirst(entries.count - Self.keepAtMost) }
        save()
        return id
    }

    func update(_ id: Int, outcome: AlertLogEntry.Outcome? = nil, channels: [ChannelResult]? = nil) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        if let outcome { entries[index].outcome = outcome }
        if let channels { entries[index].channels = channels }
        save()
    }

    /// The newest first.
    func recent(_ limit: Int = 200) -> [AlertLogEntry] { Array(entries.suffix(limit).reversed()) }

    private func save() {
        guard !ServiceLink.isClient, let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: Self.url, options: .atomic)
    }
}

/// The places alerts go besides this desktop. ntfy for now (App/PhoneAlerts.swift).
enum AlertChannels {
    /// Whether any channel is set, so a machine of the mesh with none hands its alerts on rather than taking them.
    @MainActor static var any: Bool { !(Prefs.defaults.string(forKey: PhoneAlerts.urlKey) ?? "").isEmpty }

    /// Names of the channels set, for Settings and the command.
    @MainActor static var names: [String] { any ? ["ntfy"] : [] }

    /// Sends `alert` to every channel set and says what each answered.
    @MainActor static func send(_ alert: MonitorAlert) async -> [ChannelResult] {
        var results: [ChannelResult] = []
        if any { results.append(ChannelResult(channel: "ntfy", problem: await PhoneAlerts.deliver(alert))) }
        return results
    }
}
