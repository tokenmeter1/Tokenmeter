import Foundation

// A standard run as it is kept and shared: what was sent, what came back, the setup, whether the machine stayed
// quiet, and the signature. Every run is kept (stamped, Unofficial or stopped part way) in `bench-runs.json` until
// you delete it. The pure parts are here; the runner is `TuningLab.startBench` in BenchRunner.swift.

/// One quiet-machine check: before a run (it must hold to start, unless you run anyway) or during it.
struct BenchCheck: Codable, Equatable {
    var key: String
    var title: String
    var ok: Bool
    /// What was seen, for a check that failed or a figure worth showing ("54 °C", "31% of the processor").
    var detail: String?
}

struct BenchRun: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    /// "core-v2" and the full hash of the recipe it ran.
    var recipe: String
    var recipeHash: String
    var started: Date
    var finished: Date
    /// The server as `UsageStore.serverKey` names it. Kept on this machine only: an exported file has it empty.
    var server: String
    var engine: String
    var model: String
    /// The machine it was started from, when not the engine's own (shown in the history; never exported), and whether
    /// its times include a trip over the network.
    var ranFrom: String?
    var overNetwork: Bool
    var fingerprint: BenchFingerprint
    /// Each prompt size: asked, the words sent, and what the engine counted.
    var sizes: [BenchSize]
    /// "enforced" or "asked" (`BenchStop`).
    var stop: String
    /// The checks before the run, and what went wrong during it.
    var gate: [BenchCheck]
    var during: [String]
    /// Started with Run Anyway, before the machine was quiet.
    var anyway: Bool
    /// Why it stopped before the end, for a run stopped part way.
    var stopped: String?
    var results: [LabResult]
    /// Requests left out of the figures for writing less than the share of their answer the recipe asks, by step.
    var shortAnswers: [String: Int]
    /// The middle half (first and third quartile) of each figure, by "slot.key".
    var middle: [String: [Double]]
    /// The machine's draw before the run, which energy is counted above.
    var idleWatts: Double?
    var note: String?
    /// The Tokenmeter that ran it.
    var tokenmeter: String
    /// The Ed25519 public key of the installation that ran it and its signature over the exported run, in hex.
    var publicKey: String?
    var signature: String?
    /// For a saturation recipe: where total throughput stopped rising, in a sentence; the steps after it weren't run.
    var saturated: String? = nil

    /// A standard result: the recipe ran to the end on a quiet machine, every prompt was its size, and every step
    /// has figures. Anything else is Unofficial: kept and shown, never stamped.
    var official: Bool {
        stopped == nil && !anyway && gate.allSatisfy(\.ok) && during.isEmpty && sizes.allSatisfy(\.fits)
            && results.contains { !$0.figures.isEmpty } && results.allSatisfy { !$0.figures.isEmpty || $0.skipped }
    }

    /// Why it isn't stamped, in sentences; empty for a standard result.
    var unofficialBecause: [String] {
        var found: [String] = []
        if let stopped { found.append(stopped) }
        if anyway { found.append("Started with Run Anyway before the machine was quiet.") }
        for check in gate where !check.ok { found.append(check.title + (check.detail.map { ": \($0)" } ?? "") + ".") }
        found += during
        if sizes.contains(where: { !$0.fits }) { found.append("A prompt couldn't be fitted to its size on this model's tokenizer.") }
        if !results.isEmpty, results.contains(where: { $0.figures.isEmpty && !$0.skipped }) { found.append("A test has no figures.") }
        if !results.isEmpty, results.allSatisfy(\.skipped) { found.append("No test of this recipe fits this server's context.") }
        return found
    }

    /// "Standard · core-v2" or "Unofficial · core-v2".
    var stamp: String { (official ? "Standard" : "Unofficial") + " · " + recipe }

    func figure(_ slot: String, _ key: String) -> LabFigure? {
        results.first { $0.slot == slot }?.figures.first { $0.key == key }
    }

    /// The figure the history lists: the best throughput for a saturation run, writing speed for the recipes that
    /// write, else the first one there is.
    var headline: LabFigure? {
        if recipe.hasPrefix("saturation-") {
            return results.compactMap { $0.figures.first { $0.key == "throughput" } }.max { $0.median < $1.median }
                ?? figure("reply", "writeSpeed")
        }
        return figure("reply", "writeSpeed") ?? results.first { $0.test == .reply }?.figures.first { $0.key == "writeSpeed" }
            ?? figure("atOnce-4", "throughput") ?? results.first?.figures.first
    }

    /// What a step skipped for not fitting the server's context says, at its start.
    static let skippedPrefix = "Skipped:"
}

extension LabResult {
    /// A standard run's step left out because its prompt is larger than the server's context: kept, said, and no
    /// reason for the run to be Unofficial.
    var skipped: Bool { problem?.hasPrefix(BenchRun.skippedPrefix) == true }
}

extension BenchMath {
    /// Whether a saturation recipe stops after this step: total throughput (writing speed for one at a time) rose by
    /// less than `share` over the step before. Answers the sentence the run keeps, or nil to go on.
    static func saturated(_ results: [LabResult], share: Double) -> String? {
        func speed(_ result: LabResult) -> Double? {
            result.figures.first { $0.key == (result.test == .atOnce ? "throughput" : "writeSpeed") }?.median
        }
        let measured = results.filter { !$0.skipped && speed($0) != nil }
        guard measured.count >= 2, let now = speed(measured[measured.count - 1]), let before = speed(measured[measured.count - 2]),
              before > 0 else { return nil }
        let gain = now / before - 1
        guard gain < share else { return nil }
        let best = measured.max { (speed($0) ?? 0) < (speed($1) ?? 0) }!
        let name = { (r: LabResult) in r.test == .atOnce ? "\(r.together) at once" : "one at a time" }
        let percent = Int((gain * 100).rounded())
        return "Throughput stopped rising: \(name(measured[measured.count - 1])) gave \(percent >= 0 ? "+" : "")\(percent)% over \(name(measured[measured.count - 2])). "
            + "Best: \(name(best)), \(Int((speed(best) ?? 0).rounded()).formatted()) tok/s."
    }
}

/// The work of a standard run that needs no server: which figure decides a step's repeats, the middle half.
enum BenchMath {
    /// The figure each test's repeats are judged on.
    static func mainKey(_ test: LabTest) -> String {
        switch test {
        case .short, .warm: return "firstToken"
        case .cold: return "readSpeed"
        case .reply: return "writeSpeed"
        case .atOnce: return "throughput"
        }
    }

    /// The first and third quartile of each figure's values.
    static func middle(_ test: LabTest, _ samples: [LabSample]) -> [String: [Double]] {
        var found: [String: [Double]] = [:]
        for figure in LabMath.figures(test, samples) {
            let values = values(test, figure.key, samples)
            if let q1 = Stats.percentile(values, 0.25), let q3 = Stats.percentile(values, 0.75) { found[figure.key] = [q1, q3] }
        }
        return found
    }

    /// A figure's value for each sample that has one, worked out as `LabMath.figures` does.
    static func values(_ test: LabTest, _ key: String, _ samples: [LabSample]) -> [Double] {
        samples.filter { !$0.failed }.compactMap { sample in
            LabMath.figures(test, [sample]).first { $0.key == key }?.median
        }
    }

    /// Whether a step's repeats agree well enough: the middle half of its main figure no wider than `spread` of the
    /// median. Fewer than three values can't say, so they agree.
    static func settled(_ test: LabTest, _ samples: [LabSample], spread: Double) -> Bool {
        let values = values(test, mainKey(test), samples)
        guard values.count >= 3, let q1 = Stats.percentile(values, 0.25), let q3 = Stats.percentile(values, 0.75),
              let median = Stats.percentile(values, 0.5), median > 0 else { return true }
        return (q3 - q1) / median <= spread
    }
}

// MARK: - The quiet machine

enum BenchGate {
    /// Seconds the server must have had none of your requests, and how long Start When Quiet waits. Tests shorten them
    /// (`TOKENMETER_BENCH_IDLE`, `TOKENMETER_BENCH_WAIT`).
    static var idleSeconds: TimeInterval {
        ProcessInfo.processInfo.environment["TOKENMETER_BENCH_IDLE"].flatMap(Double.init).map { max(0, $0) } ?? 60
    }
    static var waitSeconds: TimeInterval {
        ProcessInfo.processInfo.environment["TOKENMETER_BENCH_WAIT"].flatMap(Double.init).map { max(0, $0) } ?? 600
    }
    /// The most the processor may be busy with other programs, in percent.
    static let otherCPU = 15.0

    /// What must hold before a standard run: the machine the engine runs on (nil: it can't be read), the server, and
    /// your requests to it over the last `idleSeconds`.
    static func checks(_ machine: MachineStats?, server: ServerSnapshot, yours: Int) -> [BenchCheck] {
        var found: [BenchCheck] = []
        if let machine {
            if let battery = machine.info.battery {
                found.append(BenchCheck(key: "power", title: "Plugged in", ok: battery.pluggedIn, detail: battery.pluggedIn ? nil : "on battery"))
            }
            let state = machine.thermals.state
            let hot = machine.thermals.throttling == true || state == "serious" || state == "critical"
            let heat = (machine.thermals.cpu ?? machine.thermals.gpu).map { "\(Int($0.rounded())) °C" }
            found.append(BenchCheck(key: "cool", title: "Not slowing down to cool", ok: !hot, detail: hot ? "slowing down to cool" : heat))
            let pressure = machine.memory.pressure
            found.append(BenchCheck(key: "memory", title: "Memory pressure normal", ok: pressure < 2, detail: pressure < 2 ? nil : "memory pressure is up"))
            let other = MachineSample(machine).otherCPU ?? 0
            found.append(BenchCheck(key: "cpu", title: "Other programs under \(Int(otherCPU))% of the processor", ok: other < otherCPU,
                                    detail: "\(Int(other.rounded()))% now"))
        } else {
            found.append(BenchCheck(key: "machine", title: "The engine's machine can be read", ok: false,
                                    detail: "Tokenmeter can't read the machine this server runs on; add it to the mesh"))
        }
        let busy = server.activeRequests ?? 0
        let idle = busy == 0 && yours == 0
        let detail = busy > 0 ? "answering \(busy) request\(busy == 1 ? "" : "s")" : yours > 0 ? "\(yours) of your requests in the last minute" : nil
        found.append(BenchCheck(key: "idle", title: "Server idle", ok: idle, detail: detail))
        return found
    }
}

// MARK: - The result file

/// A standard run as a `.tmbench` file: the run with everything private taken out, the recipe it ran, and the
/// signature. Times are moved to midnight of the day so the file doesn't tell when in the day it ran.
struct BenchFile: Codable, Equatable {
    var format = "tokenmeter-bench"
    var version = 1
    var run: BenchRun
    var recipe: BenchRecipe?

    static let fileExtension = "tmbench"

    /// The run as it is shared: no server address, no machine it ran from, no note, errors reduced to what kind of
    /// error, times moved back to midnight (UTC) of its day.
    static func exported(_ run: BenchRun) -> BenchRun {
        var out = run
        out.server = ""
        out.ranFrom = nil
        out.note = nil
        let shift = run.started.timeIntervalSince1970.truncatingRemainder(dividingBy: 86_400)
        func move(_ date: Date) -> Date { date.addingTimeInterval(-shift) }
        out.started = move(run.started)
        out.finished = move(run.finished)
        for index in out.results.indices {
            if out.results[index].problem != nil { out.results[index].problem = "No figures." }
            for sample in out.results[index].samples.indices {
                out.results[index].samples[sample].start = move(out.results[index].samples[sample].start)
                if let error = out.results[index].samples[sample].error {
                    out.results[index].samples[sample].error = error.hasPrefix("Short answer") ? "Short answer." : "Failed."
                }
            }
        }
        out.gate = out.gate.map { check in
            var check = check
            if check.key == "cpu" || check.key == "machine" { check.detail = check.ok ? nil : check.detail.map { _ in "too busy" } }
            return check
        }
        return out
    }

    static func canonical<T: Encodable>(_ value: T) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(value)) ?? Data()
    }

    /// What is signed: the exported run with the public key in it and no signature.
    static func signed(_ run: BenchRun) -> Data {
        var bare = run
        bare.signature = nil
        return canonical(bare)
    }

    /// The run signed by this installation's key: the public key and signature set on it.
    static func sign(_ run: BenchRun, seed: [UInt8]) -> BenchRun {
        var run = run
        run.publicKey = MeshCrypto.hex(Ed25519.publicKey(seed: seed))
        run.signature = MeshCrypto.hex(Ed25519.sign(Array(signed(exported(run))), seed: seed))
        return run
    }

    /// The file for a run kept here.
    static func file(_ run: BenchRun) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let file = BenchFile(run: exported(run), recipe: BenchRecipe.all.first { $0.id == run.recipe && $0.hash == run.recipeHash })
        return (try? encoder.encode(file)) ?? Data()
    }

    /// Whether a file's run carries a good signature: "valid", "unsigned" or "changed" (signed, but not as it is now).
    static func check(_ run: BenchRun) -> String {
        guard let key = run.publicKey.flatMap(BenchKey.bytes(hex:)), let signature = run.signature.flatMap(BenchKey.bytes(hex:)) else {
            return "unsigned"
        }
        return Ed25519.verify(signature, message: Array(signed(run)), publicKey: key) ? "valid" : "changed"
    }

    /// A file read back, or nil when it isn't one.
    static func read(_ data: Data) -> BenchFile? {
        guard data.count < 8_000_000, let file = try? JSONDecoder().decode(BenchFile.self, from: data), file.format == "tokenmeter-bench" else {
            return nil
        }
        return file
    }
}

// MARK: - Two runs compared

struct BenchComparison: Codable, Equatable {
    struct Row: Codable, Equatable {
        var slot: String
        var test: String
        var key: String
        var title: String
        var unit: String
        var higherIsBetter: Bool
        var a: Double?
        var b: Double?
        /// "2.3× slower", "3.0× less", "about the same", "can't compare".
        var words: String
        /// "better", "worse" or "same", for A.
        var side: String
    }

    var a: String
    var b: String
    var match: BenchMatch
    var sentence: String
    var rows: [Row]
    var setup: [BenchFingerprint.Row]

    /// Run A set beside run B, figure by figure, A's words ("A is 2.3× slower").
    static func make(_ a: BenchRun, _ b: BenchRun) -> BenchComparison {
        let match = BenchMatch.of(recipe: a.recipe + "·" + a.recipeHash, a.fingerprint, recipe: b.recipe + "·" + b.recipeHash, b.fingerprint)
        var rows: [Row] = []
        if match != .differentRecipe {
            for result in a.results {
                let other = b.results.first { $0.slot == result.slot }
                for figure in result.figures where match.shows(figure.key) && figure.key != "watts" {
                    let theirs = other?.figures.first { $0.key == figure.key }
                    let (words, side) = apart(figure.median, theirs?.median, higherIsBetter: figure.higherIsBetter, energy: energy(figure.key))
                    rows.append(Row(slot: result.slot, test: result.title, key: figure.key, title: figure.title, unit: figure.unit,
                                    higherIsBetter: figure.higherIsBetter, a: figure.median, b: theirs?.median, words: words, side: side))
                }
            }
        }
        return BenchComparison(a: a.id, b: b.id, match: match, sentence: match.sentence, rows: rows,
                               setup: BenchFingerprint.sideBySide(a.fingerprint, b.fingerprint))
    }

    static func energy(_ key: String) -> Bool { ["energy", "perToken", "watts"].contains(key) }

    /// How far A is from B: within 5% is about the same.
    static func apart(_ a: Double?, _ b: Double?, higherIsBetter: Bool, energy: Bool) -> (String, String) {
        guard let a, let b, a > 0, b > 0 else { return ("can't compare", "same") }
        let ratio = a / b
        if abs(ratio - 1) < 0.05 { return ("about the same", "same") }
        let better = higherIsBetter ? ratio > 1 : ratio < 1
        let times = max(ratio, 1 / ratio)
        let number = times >= 10 ? String(format: "%.0f×", times) : String(format: "%.1f×", times)
        if energy { return (number + (ratio < 1 ? " less" : " more"), better ? "better" : "worse") }
        return (number + (better ? " faster" : " slower"), better ? "better" : "worse")
    }
}
