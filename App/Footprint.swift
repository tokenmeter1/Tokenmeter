import Foundation

/// What Tokenmeter itself costs the machine it watches, shown in Settings and checked by Insights, so a leak or
/// a busy loop in Tokenmeter is found by Tokenmeter and not by the person running it.
struct Footprint: Codable, Equatable {
    /// Share of one processor core, as a mean over the last minute.
    var cpuPercent: Double
    var memoryMB: Double
    /// Files, sockets and pipes open now, and how many the system allows.
    var openFiles: Int
    var fileLimit: Int
    /// The slowest refresh of an engine in the last five minutes, and which engine.
    var slowestRefreshMs: Double?
    var slowestEngine: String?
    /// What looks off now, in words; empty when all is well.
    var notes: [String]
}

/// One reading of Tokenmeter's own process, kept once a minute.
struct FootprintSample: Equatable {
    var at: Date
    var cpuPercent: Double
    var memoryMB: Double
    var openFiles: Int
    var fileLimit: Int
    /// Whether a server was up or someone was watching meanwhile: work is expected then.
    var busy: Bool
}

enum FootprintRules {
    struct Finding: Equatable {
        /// "files", "memory" or "processor".
        var id: String
        var title: String
        var summary: String
        var priority: Int
        var lines: [InsightLine]
    }

    /// Open files count as many from this share of the limit.
    static let fileShare = 0.5
    /// Open files that climbed by this many within the window, and are still at the top, are a leak in the making.
    static let fileClimb = 200
    /// Memory that grew by this much, to at least half again what it was, is worth a look.
    static let memoryClimbMB = 300.0
    /// A mean above this share of a core over a quarter of an hour with nothing to do is too much.
    static let idlePercent = 5.0

    /// What the readings (oldest first, one a minute) show now.
    static func check(_ samples: [FootprintSample]) -> [Finding] {
        guard let last = samples.last else { return [] }
        var found: [Finding] = []

        let hour = samples.filter { last.at.timeIntervalSince($0.at) <= 3_600 }
        let limit = max(1, last.fileLimit)
        if Double(last.openFiles) >= Double(limit) * fileShare {
            found.append(Finding(id: "files", title: "Tokenmeter has many files open",
                                 summary: "It holds \(last.openFiles) of the \(limit) files the system lets it open. Past the limit it can no longer read the servers.",
                                 priority: 2, lines: [InsightLine(label: "Open files", value: "\(last.openFiles) of \(limit)", grade: .measured)]))
        } else if let first = hour.first, last.at.timeIntervalSince(first.at) >= 1_800,
                  last.openFiles - first.openFiles >= fileClimb, last.openFiles >= (hour.map(\.openFiles).max() ?? 0) * 95 / 100 {
            let minutes = Int(last.at.timeIntervalSince(first.at) / 60)
            found.append(Finding(id: "files", title: "Tokenmeter's open files keep climbing",
                                 summary: "They went from \(first.openFiles) to \(last.openFiles) in \(minutes) minutes and haven't come down.",
                                 priority: 1, lines: [InsightLine(label: "Open files", value: "\(first.openFiles) → \(last.openFiles)", grade: .measured),
                                                      InsightLine(label: "Allowed", value: "\(limit)", grade: .measured)]))
        }

        if let first = samples.first, last.at.timeIntervalSince(first.at) >= 7_200 {
            let early = samples.prefix(max(1, samples.count / 4)).map(\.memoryMB).sorted()
            let before = early[early.count / 2]
            if last.memoryMB - before >= memoryClimbMB, last.memoryMB >= before * 1.5 {
                found.append(Finding(id: "memory", title: "Tokenmeter's memory keeps growing",
                                     summary: "It uses \(Int(last.memoryMB)) MB now, up from \(Int(before)) MB \(Int(last.at.timeIntervalSince(first.at) / 3_600)) hours ago.",
                                     priority: 1, lines: [InsightLine(label: "Memory", value: "\(Int(before)) MB → \(Int(last.memoryMB)) MB", grade: .measured)]))
            }
        }

        let quarter = samples.filter { last.at.timeIntervalSince($0.at) <= 900 }
        if quarter.count >= 12, quarter.allSatisfy({ !$0.busy }) {
            let mean = quarter.map(\.cpuPercent).reduce(0, +) / Double(quarter.count)
            if mean >= idlePercent {
                found.append(Finding(id: "processor", title: "Tokenmeter is busy while nothing runs",
                                     summary: String(format: "It has used %.0f%% of a processor core for a quarter of an hour with no server up and nobody watching.", mean),
                                     priority: 1, lines: [InsightLine(label: "Processor, 15-minute mean", value: String(format: "%.1f%%", mean), grade: .measured)]))
            }
        }
        return found
    }

    /// The findings as Insights shows them: about Tokenmeter itself, on this machine.
    static func insights(_ findings: [Finding], now: Date) -> [Insight] {
        findings.map { finding in
            var evidence = InsightEvidence(asOf: now)
            evidence.observed = finding.lines
            evidence.alternatives = ["A page left open that asks for a lot", "An engine or agent Tokenmeter reads that misbehaves"]
            return Insight(id: "footprint|\(finding.id)", rule: "footprint|\(finding.id)", kind: "footprint", state: "open",
                           priority: finding.priority, title: finding.title, summary: finding.summary,
                           model: "", engine: "Tokenmeter", server: "tokenmeter", source: "anomaly",
                           opened: now, updated: now, resolved: nil, evidence: evidence)
        }
    }
}

/// Reads Tokenmeter's own process once a minute and keeps three hours of it.
@MainActor
final class SelfWatch {
    static let shared = SelfWatch()

    private(set) var samples: [FootprintSample] = []
    /// Processor seconds used so far and when that was read, to turn the total into a share.
    private var cpu: (seconds: Double, at: Date)?
    private var refreshes: [(at: Date, engine: String, seconds: Double)] = []
    private var busy = false

    /// The processor seconds this process has used: no file is read for it.
    nonisolated static func processorSeconds() -> Double {
        #if os(Windows)
        return WindowsCalls.ownProcessorSeconds()
        #else
        var usage = rusage()
        #if canImport(Glibc)
        getrusage(RUSAGE_SELF.rawValue, &usage)
        #else
        getrusage(RUSAGE_SELF, &usage)
        #endif
        return Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1e6
            + Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1e6
        #endif
    }

    /// Files, sockets and pipes open now. The listing itself holds one while it reads.
    nonisolated static func openFiles() -> Int {
        #if os(Windows)
        return 0
        #else
        return max(0, ((try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd"))?.count ?? 1) - 1)
        #endif
    }

    nonisolated static func fileLimit() -> Int {
        #if os(Windows)
        // Windows counts handles, with no limit that matters here.
        return 0
        #else
        var limit = rlimit()
        #if canImport(Glibc)
        guard getrlimit(Int32(RLIMIT_NOFILE.rawValue), &limit) == 0 else { return 0 }
        #else
        guard getrlimit(RLIMIT_NOFILE, &limit) == 0 else { return 0 }
        #endif
        return limit.rlim_cur > UInt64(Int32.max) ? Int(Int32.max) : Int(limit.rlim_cur)
        #endif
    }

    /// An engine's refresh took this long. The slowest of the last five minutes shows in Settings.
    func noteRefresh(engine: String, seconds: Double, now: Date = Date()) {
        if refreshes.count > 64 || (refreshes.first.map { now.timeIntervalSince($0.at) > 300 } ?? false) {
            refreshes = refreshes.filter { now.timeIntervalSince($0.at) <= 300 }
        }
        if let slowest = refreshes.max(by: { $0.seconds < $1.seconds }), slowest.seconds >= seconds, refreshes.count > 1 { return }
        refreshes.append((now, engine, seconds))
    }

    /// Called as the monitor samples: once a minute it keeps a reading.
    func tick(busy now: Bool, at date: Date = Date()) {
        busy = busy || now
        guard let cpu else { self.cpu = (Self.processorSeconds(), date); return }
        guard date.timeIntervalSince(cpu.at) >= 60 else { return }
        samples.append(read(at: date))
        if let first = samples.firstIndex(where: { date.timeIntervalSince($0.at) <= 3 * 3_600 }), first > 0 { samples.removeFirst(first) }
        busy = false
    }

    private func read(at date: Date) -> FootprintSample {
        let seconds = Self.processorSeconds()
        var percent = 0.0
        if let cpu, date.timeIntervalSince(cpu.at) > 0.5 { percent = max(0, seconds - cpu.seconds) / date.timeIntervalSince(cpu.at) * 100 }
        cpu = (seconds, date)
        let memory = (SystemProcess.stats(HostCalls.processID)?.memoryGB ?? 0) * 1024
        return FootprintSample(at: date, cpuPercent: percent, memoryMB: memory, openFiles: Self.openFiles(), fileLimit: Self.fileLimit(), busy: busy)
    }

    var findings: [FootprintRules.Finding] { FootprintRules.check(samples) }

    /// For Settings: the last minute's processor share (since launch until a minute has passed), the rest as it is now.
    func footprint(now: Date = Date()) -> Footprint {
        var percent = samples.last?.cpuPercent
        if percent == nil, let cpu, now.timeIntervalSince(cpu.at) > 1 {
            percent = max(0, Self.processorSeconds() - cpu.seconds) / now.timeIntervalSince(cpu.at) * 100
        }
        let slowest = refreshes.filter { now.timeIntervalSince($0.at) <= 300 }.max { $0.seconds < $1.seconds }
        return Footprint(cpuPercent: ((percent ?? 0) * 10).rounded() / 10,
                         memoryMB: ((SystemProcess.stats(HostCalls.processID)?.memoryGB ?? 0) * 1024).rounded(),
                         openFiles: Self.openFiles(), fileLimit: Self.fileLimit(),
                         slowestRefreshMs: slowest.map { ($0.seconds * 1000).rounded() }, slowestEngine: slowest?.engine,
                         notes: findings.map(\.title))
    }
}
