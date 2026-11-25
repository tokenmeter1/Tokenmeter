import Foundation

/// This machine's energy in ten-second buckets, kept as long as the machine's history (`MachineHistoryLength`), so a
/// task's energy is told from the seconds it ran rather than from minute averages around it. Each bucket holds the
/// joules the power meter counted in it, the seconds it covered and what the meter covers (`MachineSample.meter`).
/// One line a bucket in `energy-ticks.txt` ("time joules seconds meter"), appended as each bucket closes.
final class EnergyTicks: @unchecked Sendable {
    static let shared = EnergyTicks()
    static let bucket: Double = 10

    struct Tick: Equatable {
        /// The bucket's start, in seconds since 1970.
        var time: Double
        var joules: Double
        var seconds: Double
        var meter: String
    }

    private let lock = NSLock()
    private var ticks: [Tick] = []
    private var open: Tick?
    private var loaded = false
    private var lastPrune = 0.0
    private let url: URL?
    private static let writer = DispatchQueue(label: "tokenmeter.energy.ticks", qos: .utility)

    init(url: URL? = AppPaths.support.appendingPathComponent("energy-ticks.txt")) {
        self.url = url
    }

    static var keepSeconds: Double { Double(MachineHistoryLength.days) * 86_400 }

    /// Adds what the meter counted over the `seconds` before `time`.
    func add(joules: Double, seconds: Double, at time: Date, meter: String?) {
        guard joules.isFinite, joules >= 0, seconds > 0, seconds < 120 else { return }
        lock.lock()
        defer { lock.unlock() }
        if !loaded { load() }
        let now = time.timeIntervalSince1970
        let start = (now / Self.bucket).rounded(.down) * Self.bucket
        var closed: Tick?
        if var current = open, current.time == start {
            current.joules += joules
            current.seconds += seconds
            open = current
        } else {
            closed = open
            open = Tick(time: start, joules: joules, seconds: seconds, meter: meter ?? "")
        }
        guard let closed else { return }
        ticks.append(closed)
        if now - lastPrune > 3600 {
            lastPrune = now
            let earliest = now - Self.keepSeconds
            if let first = ticks.first, first.time < earliest {
                ticks.removeAll { $0.time < earliest }
                write(all: ticks)
                return
            }
        }
        append(closed)
    }

    /// The buckets that overlap `from` to `to`, the open one included.
    func ticks(from: Date, to: Date) -> [Tick] {
        lock.lock()
        defer { lock.unlock() }
        if !loaded { load() }
        let a = from.timeIntervalSince1970 - Self.bucket, b = to.timeIntervalSince1970
        var low = 0, high = ticks.count
        while low < high {
            let middle = (low + high) / 2
            if ticks[middle].time < a { low = middle + 1 } else { high = middle }
        }
        var found: [Tick] = []
        var index = low
        while index < ticks.count, ticks[index].time <= b {
            found.append(ticks[index])
            index += 1
        }
        if let open, open.time >= a, open.time <= b { found.append(open) }
        return found
    }

    /// Joules above `idle` watts from `start` to `end`, each bucket counted for the part of it inside; nil when the
    /// buckets cover less than half of it.
    static func energy(_ ticks: [Tick], from start: Date, to end: Date, idle: Double) -> Double? {
        let a = start.timeIntervalSince1970, b = end.timeIntervalSince1970
        guard b > a else { return nil }
        var joules = 0.0, covered = 0.0
        for tick in ticks where tick.seconds > 0 {
            let overlap = min(b, tick.time + bucket) - max(a, tick.time)
            guard overlap > 0 else { continue }
            let share = overlap / bucket
            joules += tick.joules * share
            covered += min(overlap, tick.seconds * share)
        }
        guard covered >= (b - a) / 2 else { return nil }
        // The buckets' watts above idle, over the whole span.
        return max(0, joules / covered - idle) * (b - a)
    }

    // MARK: Saving

    private func load() {
        loaded = true
        guard let url, let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let earliest = Date().timeIntervalSince1970 - Self.keepSeconds
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ")
            guard parts.count >= 3, let time = Double(parts[0]), let joules = Double(parts[1]), let seconds = Double(parts[2]),
                  time >= earliest else { continue }
            if let last = ticks.last, last.time >= time { continue }
            ticks.append(Tick(time: time, joules: joules, seconds: seconds, meter: parts.count > 3 && parts[3] != "-" ? String(parts[3]) : ""))
        }
    }

    private static func line(_ tick: Tick) -> String {
        String(format: "%.0f %.1f %.1f %@\n", tick.time, tick.joules, tick.seconds, tick.meter.isEmpty ? "-" : tick.meter)
    }

    private func append(_ tick: Tick) {
        guard let url, !ServiceLink.isClient else { return }
        let data = Data(Self.line(tick).utf8)
        Self.writer.async {
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: url)
            }
        }
    }

    private func write(all: [Tick]) {
        guard let url, !ServiceLink.isClient else { return }
        let data = Data(all.map(Self.line).joined().utf8)
        Self.writer.async { try? data.write(to: url, options: .atomic) }
    }
}
