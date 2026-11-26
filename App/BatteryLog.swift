import Foundation
#if canImport(Combine)
import Combine
#endif

/// One stretch on battery: from the moment the machine was unplugged until it was plugged in again (or slept),
/// with what it drew from its own power meter and the tokens counted meanwhile. Nothing else: no requests, no
/// clients, no times of day beyond the stretch's own start and end.
struct BatterySession: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var start: Date
    var end: Date
    /// The battery's charge when it started and when it ended, 0 to 100.
    var startPercent: Double
    var endPercent: Double
    /// Watt-hours the power meter counted, and whether it gave any reading at all.
    var wattHours = 0.0
    var metered = false
    var requests = 0
    var prompt = 0
    var output = 0
    /// Tokens written by each model.
    var models: [String: Int] = [:]

    var seconds: Double { max(0, end.timeIntervalSince(start)) }
    /// Tokens written per watt-hour, where the meter counted enough to go by.
    var perWattHour: Double? { metered && wattHours > 0.01 && output > 0 ? Double(output) / wattHours : nil }
}

/// Keeps the machine's stretches on battery (`GET /battery`), for the On Battery share card. Fed by the machine
/// monitor's samples and the usage counter; only a machine with a battery ever has one.
@MainActor
final class BatteryLog {
    static let shared = BatteryLog()
    /// Finished stretches kept, newest last.
    nonisolated static let limit = 60
    /// A stretch shorter than this with nothing counted isn't kept.
    nonisolated static let shortest: TimeInterval = 60
    /// No sample for this long (the machine slept) closes the stretch at the last sample.
    nonisolated static let gap: TimeInterval = 300

    private(set) var sessions: [BatterySession] = []
    private(set) var open: BatterySession?
    private var lastSample: Date?
    private var loaded = false
    private var watching: Set<AnyCancellable> = []

    private struct Saved: Codable {
        var sessions: [BatterySession]
        var open: BatterySession?
    }

    private static var url: URL { AppPaths.support.appendingPathComponent("battery-sessions.json") }

    private init() {}

    /// The machine's battery as it was just read, and the joules its meter counted since the last sample.
    func sample(battery: MachineStats.Battery?, joules: Double?, at now: Date = Date()) {
        if !loaded { load(now: now) }
        defer { lastSample = now }
        if let last = lastSample, now.timeIntervalSince(last) > Self.gap, open != nil { close() }
        guard let battery, !battery.pluggedIn else {
            if open != nil { close() }
            return
        }
        if open == nil {
            open = BatterySession(start: now, end: now, startPercent: battery.percent, endPercent: battery.percent)
            save(within: 5)
            return
        }
        open?.end = now
        open?.endPercent = battery.percent
        if let joules, joules > 0 {
            open?.wattHours += joules / 3600
            open?.metered = true
        }
        save(within: 300)
    }

    /// Tokens counted while the machine is on battery.
    func counted(_ event: UsageEvent) {
        guard open != nil else { return }
        open?.requests += event.requests
        open?.prompt += event.prompt
        open?.output += event.output
        if !event.model.isEmpty { open?.models[event.model, default: 0] += event.output }
    }

    /// Every stretch, newest first, the open one first of all.
    func all() -> [BatterySession] {
        if !loaded { load(now: Date()) }
        return ([open].compactMap { $0 } + sessions.reversed())
    }

    private func close() {
        guard let session = open else { return }
        open = nil
        if session.seconds >= Self.shortest || session.output > 0 {
            sessions.append(session)
            if sessions.count > Self.limit { sessions.removeFirst(sessions.count - Self.limit) }
        }
        save(within: 5)
    }

    private func load(now: Date) {
        loaded = true
        UsageStore.shared.counted.receive(on: RunLoop.main).sink { [weak self] event in self?.counted(event) }.store(in: &watching)
        guard let data = try? Data(contentsOf: Self.url), let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        sessions = saved.sessions
        // A stretch still open when Tokenmeter stopped goes on only if it stopped a moment ago.
        if let left = saved.open {
            if now.timeIntervalSince(left.end) <= Self.gap { open = left; lastSample = left.end } else { open = left; close() }
        }
    }

    private func save(within seconds: TimeInterval) {
        Saver.shared.schedule(Self.url, within: seconds) { [weak self] in self.map { Saved(sessions: $0.sessions, open: $0.open) } }
    }
}
