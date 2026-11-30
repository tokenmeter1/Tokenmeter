import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Combine)
import Combine
#endif

// MARK: - The batch test

/// One test of the Tuning Lab's batch test: the same requests every run, so two runs can be put side by side.
enum LabTest: String, Codable, CaseIterable {
    /// A short prompt, for the wait before the first token.
    case short
    /// A long prompt no cache has seen, then the same prompt again, for reading speed and the cache.
    case cold, warm
    /// A short prompt and a long fixed-length answer, for writing speed.
    case reply
    /// Several requests sent at once, for throughput and queueing; how many is the result's `count`. Runs made
    /// before the number could be picked had "two" and "four", which `LabResult` reads as this.
    case atOnce

    var title: String {
        switch self {
        case .short: return "Short Chat"
        case .cold: return "Long Prompt, Cold"
        case .warm: return "Long Prompt, Warm"
        case .reply: return "Long Reply"
        case .atOnce: return "At Once"
        }
    }

    var purpose: String {
        switch self {
        case .short: return "How soon a short question gets its first token."
        case .cold: return "How fast a long prompt is read when nothing of it is cached."
        case .warm: return "The same long prompt again: whether the cache holds it."
        case .reply: return "How fast a long answer is written."
        case .atOnce: return "Several requests at once: total throughput and how long each waits."
        }
    }

    /// "Two at Once", "Eight at Once", "16 at Once".
    static func atOnceTitle(_ count: Int) -> String {
        let words = ["Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten"]
        return (count >= 2 && count <= 10 ? words[count - 2] : "\(count)") + " at Once"
    }
}

/// The sizes of the test's requests, in tokens: fixed ("synthetic"), or shaped like the server's own recent
/// requests ("traffic", sizes only: no prompt text is kept anywhere, so the text is still the lab's own).
struct LabShape: Codable, Equatable {
    var shortPrompt: Int
    var longPrompt: Int
    var shortReply: Int
    var longReply: Int
    /// "synthetic" or "traffic".
    var basis: String
    /// Where the sizes came from, in a sentence.
    var note: String?

    /// Each request of the simultaneous tests writes this many tokens.
    var togetherReply: Int { max(128, longReply / 2) }

    /// The long prompt's quick sizes, in tokens (4k to 512k), and the largest that can be asked for.
    static let promptChoices = [4096, 16_384, 32_768, 65_536, 131_072, 262_144, 524_288]
    static let largestPrompt = 1_048_576

    static let synthetic = LabShape(shortPrompt: 200, longPrompt: 8000, shortReply: 64, longReply: 512, basis: "synthetic",
                                    note: "Fixed sizes: 200 and 8,000 prompt tokens, 64 and 512 written.")

    /// The fixed sizes with a long prompt of `prompt` tokens, cut to fit the server's context where it is known
    /// (room is kept for the short answer and for the tokenizer counting the lab's words a little differently).
    /// Nil, or the usual 8,000, is the usual fixed sizes.
    static func synthetic(context: Int?, prompt: Int?) -> LabShape {
        guard let prompt, prompt != synthetic.longPrompt else { return synthetic(context: context) }
        var shape = synthetic
        let asked = min(max(prompt, 500), largestPrompt)
        shape.longPrompt = asked
        shape.note = "Fixed sizes: 200 and \(asked.formatted()) prompt tokens, 64 and 512 written."
        if let context, context > 0 {
            let fits = max(500, context - 16 - max(256, context / 20))
            if asked > fits {
                shape.longPrompt = fits
                shape.note = "Fixed sizes: 200 and \(fits.formatted()) prompt tokens (\(asked.formatted()) asked for, cut to fit the server's "
                    + "\(context.formatted())-token context), 64 and 512 written."
            }
        }
        return shape
    }

    /// The fixed sizes, with the long prompt kept within the server's context.
    static func synthetic(context: Int?) -> LabShape {
        var shape = synthetic
        let cap = longestPrompt(context: context)
        if shape.longPrompt > cap {
            shape.longPrompt = cap
            shape.note = "Fixed sizes, with the long prompt cut to \(cap.formatted()) tokens to fit the server's context."
        }
        return shape
    }

    /// Sizes taken from a server's logged requests: the middle prompt and answer for the short tests, the 90th
    /// percentile for the long ones. Nil when there are fewer than `minimumRequests` to go by.
    static let minimumRequests = 10
    static func traffic(_ rows: [LoggedRequest], context: Int?) -> LabShape? {
        let single = rows.filter { $0.requests >= 1 && $0.prompt > 0 }
        guard single.count >= minimumRequests else { return nil }
        let prompts = single.map { Double($0.prompt) / Double($0.requests) }
        let replies = single.map { Double($0.output) / Double($0.requests) }
        func at(_ values: [Double], _ p: Double) -> Int { Int((Stats.percentile(values, p) ?? 0).rounded()) }
        let cap = longestPrompt(context: context)
        let short = min(max(at(prompts, 0.5), 32), 4000)
        let long = min(max(at(prompts, 0.9), short * 2, 1000), cap)
        let shortReply = min(max(at(replies, 0.5), 16), 512)
        let longReply = min(max(at(replies, 0.9), 128), 2048)
        return LabShape(shortPrompt: min(short, cap), longPrompt: long, shortReply: shortReply, longReply: longReply, basis: "traffic",
                        note: "Sized like this server's last \(single.count.formatted()) logged requests: the middle one for the short tests, "
                            + "the 90th percentile for the long ones.")
    }

    /// The longest prompt worth sending: most of the context where it is known, else 32k.
    static func longestPrompt(context: Int?) -> Int {
        guard let context, context > 0 else { return 32_000 }
        return max(500, min(32_000, Int(Double(context) * 0.7)))
    }
}

/// One request of a run (or, for the simultaneous tests, the requests sent together, as one): what the lab's
/// own clock measured and what the server's answer said it read and wrote.
struct LabSample: Codable, Equatable {
    var start: Date
    /// Seconds to the first written token, and to the end. For requests sent together, the middle one's first
    /// token and the last one's end.
    var firstToken: Double?
    var total: Double
    var prompt = 0
    var cached = 0
    var output = 0
    /// The whole machine's mean watts over the request, and its joules above the machine's idle draw.
    var watts: Double?
    var joules: Double?
    var error: String?

    var failed: Bool { error != nil }
}

/// A figure of one test across its repeats: the middle value and the spread (lowest to highest).
struct LabFigure: Codable, Equatable {
    var key: String
    var title: String
    var unit: String
    var higherIsBetter: Bool
    var median: Double
    var low: Double
    var high: Double
    var count: Int
    /// "Timed" (the lab's own clock), "Measured" (the server's own counts) or "Averaged" (the whole machine's power
    /// over the request).
    var grade: String
}

struct LabResult: Codable, Equatable {
    var test: LabTest
    /// Requests sent together, for the at-once test.
    var count: Int? = nil
    var samples: [LabSample]
    var figures: [LabFigure]
    var failures: Int
    /// Why the test has no figures, when every repeat failed.
    var problem: String?
    /// A standard run's own name and title for a step its recipe runs at more than one size ("cold-32k",
    /// "Reading 32K, Cold"); nil for every other step, which the test and count name.
    var name: String? = nil
    var label: String? = nil

    /// Requests sent together: 1 except for the at-once test.
    var together: Int { test == .atOnce ? max(2, count ?? 2) : 1 }
    var title: String { label ?? (test == .atOnce ? LabTest.atOnceTitle(together) : test.title) }
    /// Names the test and, for the at-once test, how many: what two runs are matched on.
    var slot: String { name ?? (test == .atOnce ? "atOnce-\(together)" : test.rawValue) }
}

extension LabResult {
    private enum CodingKeys: String, CodingKey { case test, count, samples, figures, failures, problem, title, name, label }

    /// Reads "two" and "four" (runs made before the number could be picked) as the at-once test.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try container.decode(String.self, forKey: .test)
        let count = try container.decodeIfPresent(Int.self, forKey: .count)
        switch raw {
        case "two": test = .atOnce; self.count = count ?? 2
        case "four": test = .atOnce; self.count = count ?? 4
        default:
            guard let test = LabTest(rawValue: raw) else {
                throw DecodingError.dataCorruptedError(forKey: .test, in: container, debugDescription: "Unknown lab test \(raw)")
            }
            self.test = test
            self.count = count
        }
        samples = try container.decode([LabSample].self, forKey: .samples)
        figures = try container.decode([LabFigure].self, forKey: .figures)
        failures = try container.decode(Int.self, forKey: .failures)
        problem = try container.decodeIfPresent(String.self, forKey: .problem)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        label = try container.decodeIfPresent(String.self, forKey: .label)
    }

    /// The at-once test is written as "two" (two at once) or "four" (more) with its count beside, so versions from
    /// before the number could be picked still read the runs a connected machine shares.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(test == .atOnce ? (together == 2 ? "two" : "four") : test.rawValue, forKey: .test)
        if test == .atOnce { try container.encode(together, forKey: .count) }
        try container.encode(samples, forKey: .samples)
        try container.encode(figures, forKey: .figures)
        try container.encode(failures, forKey: .failures)
        try container.encodeIfPresent(problem, forKey: .problem)
        try container.encode(title, forKey: .title)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encodeIfPresent(label, forKey: .label)
    }
}

/// One run of the batch test against one server, kept so a later run can be compared with it.
struct LabRun: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var started: Date
    var finished: Date
    /// The server as `UsageStore.serverKey` names it, its engine and the model that answered.
    var server: String
    var engine: String
    var model: String
    /// "full" or "quick", and how many times each test was repeated.
    var mode: String
    var repeats: Int
    var shape: LabShape
    /// What you changed since the last run, in your words.
    var note: String?
    /// Why the figures may be off: the machine was hot, busy, on battery, short of memory.
    var noisy: [String]
    /// The machine's draw before the run, which energy is counted above, and whose power was read.
    var idleWatts: Double?
    var power: String?
    var results: [LabResult]
    /// The machine it came from, for a run shared by another machine; nil for this machine's own.
    var machine: String?
    /// What the server was set to (read, or stated by you), and what changed since the run before on the same
    /// server. Missing from runs made before guided experiments.
    var settings: [LabSetting]?
    var changes: [LabChange]?
    /// The most requests sent at once that was picked (0: none). Missing from runs made before it could be picked.
    var concurrency: Int?
    /// "standard-v1" for a run made exactly as Standard Run v1 asks (`LabRecipe`), so runs on different machines
    /// can be set side by side. Worked out again whenever runs are handed out.
    var recipe: String? = nil

    var seconds: Double { finished.timeIntervalSince(started) }
    /// How many requests each of its at-once tests sent, fewest first.
    var atOnce: [Int] { results.filter { $0.test == .atOnce }.map(\.together).sorted() }
}

/// Fixed recipes a run can be made to, so the same test means the same thing on anyone's machine. Standard Run
/// v1 is the Lab's full test as it starts: the fixed sizes (200 and 8,000 prompt tokens, 64 and 512 written),
/// five repeats of each test, then two and four requests at once. A run that changed any of it is not one.
enum LabRecipe {
    static let standard = "standard-v1"
    static let standardTitle = "Standard Run v1"
    static let mode = "full"
    static let concurrency = 4

    static func of(_ run: LabRun) -> String? {
        let shape = run.shape, fixed = LabShape.synthetic
        guard shape.basis == "synthetic", shape.shortPrompt == fixed.shortPrompt, shape.longPrompt == fixed.longPrompt,
              shape.shortReply == fixed.shortReply, shape.longReply == fixed.longReply,
              run.mode == mode, run.repeats == LabMath.repeats(mode: mode), run.concurrency == concurrency,
              run.atOnce == LabMath.levels(mode: mode, concurrency: concurrency),
              Set(LabMath.singleTests).isSubset(of: Set(run.results.map(\.test))) else { return nil }
        return standard
    }
}

/// The figures of each test worked out from its samples, and two runs compared.
enum LabMath {
    /// Repeats per test, after one discarded warm-up request.
    static func repeats(mode: String) -> Int { mode == "quick" ? 3 : 5 }

    /// The tests that send one request at a time; the same in both modes.
    static let singleTests: [LabTest] = [.short, .cold, .warm, .reply]

    /// The numbers of requests at once that can be picked, the usual one, and the most the lab sends.
    static let concurrencyChoices = [2, 4, 8, 16, 32, 64]
    static let defaultConcurrency = 4
    static let mostAtOnce = 128

    /// How many requests each at-once test sends, for the most picked (`concurrency`, 0 for none). Full doubles
    /// from two up to it, so you can see where adding requests stops paying; Quick sends that many only.
    static func levels(mode: String, concurrency: Int) -> [Int] {
        let top = min(max(concurrency, 0), mostAtOnce)
        guard top >= 2 else { return [] }
        guard mode != "quick" else { return [top] }
        var levels: [Int] = []
        var count = 2
        while count < top { levels.append(count); count *= 2 }
        return levels + [top]
    }

    /// The figures a test shows, from its successful samples.
    static func figures(_ test: LabTest, _ samples: [LabSample]) -> [LabFigure] {
        let good = samples.filter { !$0.failed }
        guard !good.isEmpty else { return [] }
        var figures: [LabFigure] = []
        func add(_ key: String, _ title: String, _ unit: String, higher: Bool, grade: String, _ value: (LabSample) -> Double?) {
            let values = good.compactMap(value).filter { $0.isFinite }
            guard !values.isEmpty, let median = Stats.percentile(values, 0.5) else { return }
            figures.append(LabFigure(key: key, title: title, unit: unit, higherIsBetter: higher, median: median,
                                     low: values.min() ?? median, high: values.max() ?? median, count: values.count, grade: grade))
        }
        let firstToken: (LabSample) -> Double? = { $0.firstToken }
        let readSpeed: (LabSample) -> Double? = { sample in
            guard let first = sample.firstToken, first > 0, sample.prompt > sample.cached else { return nil }
            return Double(sample.prompt - sample.cached) / first
        }
        let writeSpeed: (LabSample) -> Double? = { sample in
            guard let first = sample.firstToken, sample.total > first, sample.output > 1 else { return nil }
            return Double(sample.output - 1) / (sample.total - first)
        }
        let perToken: (LabSample) -> Double? = { sample in
            guard let joules = sample.joules, sample.output > 0 else { return nil }
            return joules / Double(sample.output)
        }
        switch test {
        case .short:
            add("firstToken", "First Token", "s", higher: false, grade: "Timed", firstToken)
            add("writeSpeed", "Writing Speed", "tok/s", higher: true, grade: "Timed", writeSpeed)
            add("energy", "Energy per Request", "J", higher: false, grade: "Averaged") { $0.joules }
        case .cold:
            add("firstToken", "First Token", "s", higher: false, grade: "Timed", firstToken)
            add("readSpeed", "Reading Speed", "tok/s", higher: true, grade: "Timed", readSpeed)
            add("energy", "Energy per Request", "J", higher: false, grade: "Averaged") { $0.joules }
        case .warm:
            add("firstToken", "First Token", "s", higher: false, grade: "Timed", firstToken)
            add("cached", "Prompt Cached", "%", higher: true, grade: "Measured") { sample in
                sample.prompt > 0 ? Double(sample.cached) / Double(sample.prompt) * 100 : nil
            }
            add("energy", "Energy per Request", "J", higher: false, grade: "Averaged") { $0.joules }
        case .reply:
            add("writeSpeed", "Writing Speed", "tok/s", higher: true, grade: "Timed", writeSpeed)
            add("total", "Whole Request", "s", higher: false, grade: "Timed") { $0.total }
            add("perToken", "Energy per Token", "J", higher: false, grade: "Averaged", perToken)
        case .atOnce:
            add("throughput", "Throughput, All Together", "tok/s", higher: true, grade: "Timed") { sample in
                sample.total > 0 && sample.output > 0 ? Double(sample.output) / sample.total : nil
            }
            add("firstToken", "First Token, Middle Request", "s", higher: false, grade: "Timed", firstToken)
            add("total", "Until the Last Finished", "s", higher: false, grade: "Timed") { $0.total }
            add("perToken", "Energy per Token", "J", higher: false, grade: "Averaged", perToken)
        }
        add("watts", "Machine Power", "W", higher: false, grade: "Averaged") { $0.watts }
        return figures
    }

    /// Requests sent together, as one sample: the middle first token, the last end, every token.
    static func together(_ samples: [LabSample], start: Date) -> LabSample {
        let good = samples.filter { !$0.failed }
        guard !good.isEmpty else {
            return LabSample(start: start, total: 0, error: samples.compactMap(\.error).first ?? "No request answered.")
        }
        let end = good.map { $0.start.addingTimeInterval($0.total) }.max() ?? start
        var sample = LabSample(start: start, firstToken: Stats.percentile(good.compactMap(\.firstToken), 0.5),
                               total: end.timeIntervalSince(start))
        sample.prompt = good.map(\.prompt).reduce(0, +)
        sample.cached = good.map(\.cached).reduce(0, +)
        sample.output = good.map(\.output).reduce(0, +)
        if good.count < samples.count { sample.error = "\(samples.count - good.count) of \(samples.count) requests failed: " + (samples.compactMap(\.error).first ?? "") }
        return sample
    }

    // MARK: Power

    /// The machine's draw at rest: its lowest reading in the minute before `start`, so the tail of an earlier run
    /// or a burst of other work doesn't count as idle.
    static func idleWatts(_ samples: [MachineSample], before start: Date) -> Double? {
        samples.filter { $0.time <= start && start.timeIntervalSince($0.time) <= 60 }.compactMap(\.watts).min()
    }

    /// Seconds between two of the machine's readings (`EngineMonitor.interval`).
    static let refresh: TimeInterval = 2

    /// The machine's mean watts over a request and its joules above `idle`. A reading stands for the seconds
    /// before it, so the readings from the request's start to a refresh after its end count; a request shorter
    /// than one refresh takes the next reading.
    static func power(_ samples: [MachineSample], from start: Date, seconds: Double, idle: Double?) -> (watts: Double?, joules: Double?) {
        let end = start.addingTimeInterval(seconds)
        var values = samples.filter { $0.time > start && $0.time <= end.addingTimeInterval(refresh) }.compactMap(\.watts)
        if values.isEmpty, let next = samples.first(where: { $0.time > end && $0.time.timeIntervalSince(end) <= 6 })?.watts {
            values = [next]
        }
        guard !values.isEmpty else { return (nil, nil) }
        let watts = values.reduce(0, +) / Double(values.count)
        return (watts, idle.map { max(0, watts - $0) * seconds })
    }

    // MARK: A quiet machine

    /// What makes a run's figures unreliable, read before it starts: the machine and the server now.
    static func checks(_ stats: MachineStats?, server: ServerSnapshot?) -> [String] {
        var found: [String] = []
        if let stats {
            if let battery = stats.info.battery, !battery.pluggedIn {
                found.append("The machine is on battery, which can hold it back. Plug it in.")
            }
            let state = stats.thermals.state
            if stats.thermals.throttling == true || state == "serious" || state == "critical" {
                found.append("The machine is slowing down to cool off. Let it cool first.")
            }
            if stats.memory.pressure >= 2 { found.append("Memory pressure is elevated. Close something large first.") }
            if let other = MachineSample(stats).otherCPU, other >= 25 {
                found.append("Other programs are using \(Int(other.rounded()))% of the processor.")
            }
        }
        if let active = server?.activeRequests, active > 0 {
            found.append("The server is already answering \(active) request\(active == 1 ? "" : "s").")
        }
        return found
    }

    /// The same, read from the machine's samples over the run.
    static func during(_ samples: [MachineSample]) -> [String] {
        var found: [String] = []
        if samples.contains(where: { ($0.throttled ?? 0) > 0 }) { found.append("The machine slowed down to cool off during the run.") }
        if samples.contains(where: { ($0.pressure ?? 0) >= 2 }) { found.append("Memory pressure rose during the run.") }
        let other = samples.compactMap(\.otherCPU)
        if !other.isEmpty, let mean = Optional(other.reduce(0, +) / Double(other.count)), mean >= 25 {
            found.append("Other programs used \(Int(mean.rounded()))% of the processor during the run.")
        }
        return found
    }

    // MARK: Comparing

    /// Run A against run B (usually earlier against later), test by test and figure by figure. A gap no wider
    /// than the two runs' own spread, or under 3%, is "same": no real difference.
    static func compare(_ a: LabRun, _ b: LabRun) -> LabComparison {
        var rows: [LabComparison.Row] = []
        // Each test in the usual order, the at-once ones by how many, each run's own once.
        let order = LabMath.singleTests + [.atOnce]
        var slots: [LabResult] = []
        for result in (a.results + b.results) where !slots.contains(where: { $0.slot == result.slot }) { slots.append(result) }
        slots.sort { x, y in
            let i = order.firstIndex(of: x.test) ?? 0, j = order.firstIndex(of: y.test) ?? 0
            return i != j ? i < j : x.together < y.together
        }
        for slot in slots {
            let test = slot.test
            let left = a.results.first { $0.slot == slot.slot }, right = b.results.first { $0.slot == slot.slot }
            var keys = (left?.figures ?? []).map(\.key)
            for key in (right?.figures ?? []).map(\.key) where !keys.contains(key) { keys.append(key) }
            for key in keys {
                let x = left?.figures.first { $0.key == key }, y = right?.figures.first { $0.key == key }
                guard let figure = x ?? y else { continue }
                var row = LabComparison.Row(test: test, testTitle: slot.title, key: key, title: figure.title, unit: figure.unit,
                                            higherIsBetter: figure.higherIsBetter, grade: figure.grade, a: x?.median, b: y?.median,
                                            aLow: x?.low, aHigh: x?.high, bLow: y?.low, bHigh: y?.high, change: nil, verdict: "unknown")
                if let x, let y {
                    let gap = y.median - x.median
                    if x.median != 0 { row.change = gap / abs(x.median) }
                    let spread = (x.high - x.low) / 2 + (y.high - y.low) / 2
                    if abs(gap) <= spread || abs(gap) < 0.03 * max(abs(x.median), abs(y.median)) {
                        row.verdict = "same"
                    } else {
                        row.verdict = (gap > 0) == figure.higherIsBetter ? "better" : "worse"
                    }
                }
                rows.append(row)
            }
        }
        var warnings: [String] = []
        // What the settings say changed between the two; the model is warned about below.
        var changes: [LabChange] = []
        if let before = a.settings, let after = b.settings {
            changes = LabSettings.changes(from: before, to: after)
            let counted = changes.filter { $0.key != "model" }
            if counted.count > 1 {
                warnings.append("\(counted.count) settings differ between the runs, so the comparison can't tell which did what.")
            }
        }
        if a.model != b.model {
            warnings.append("The model differs (\(a.model) against \(b.model)). The lab measures speed and energy, not the answers, "
                            + "so a smaller quantization can win here and still answer worse.")
        }
        if a.server != b.server { warnings.append("The runs were against different servers (\(a.server) and \(b.server)).") }
        if a.shape != b.shape { warnings.append("The runs used different request sizes, so their figures aren't like for like.") }
        if a.mode != b.mode {
            warnings.append("One run was quick (3 repeats), so its spread is wider.")
        }
        if a.atOnce != b.atOnce {
            func list(_ counts: [Int]) -> String { counts.isEmpty ? "none" : counts.map(String.init).joined(separator: ", ") }
            warnings.append("The runs sent different numbers of requests at once (\(list(a.atOnce)) against \(list(b.atOnce))), "
                            + "so only the ones both sent are compared.")
        }
        if a.power != b.power { warnings.append("Power was read on different machines, so the energy figures can't be compared.") }
        for (name, run) in [("A", a), ("B", b)] where !run.noisy.isEmpty {
            warnings.append("Run \(name) may be off: " + run.noisy.joined(separator: " "))
        }
        let better = rows.filter { $0.verdict == "better" }.count, worse = rows.filter { $0.verdict == "worse" }.count
        let same = rows.filter { $0.verdict == "same" }.count
        let headline: String
        switch (better, worse) {
        case (0, 0): headline = same > 0 ? "No real difference: every gap is within the runs' own spread." : "Nothing to compare."
        case (_, 0): headline = "B is better on \(better) figure\(better == 1 ? "" : "s") and no worse on any."
        case (0, _): headline = "B is worse on \(worse) figure\(worse == 1 ? "" : "s") and better on none."
        default: headline = "Mixed: B is better on \(better) figure\(better == 1 ? "" : "s") and worse on \(worse)."
        }
        return LabComparison(a: a.id, b: b.id, headline: headline, warnings: warnings, rows: rows, changes: changes)
    }
}

struct LabComparison: Codable, Equatable {
    struct Row: Codable, Equatable {
        var test: LabTest
        var testTitle: String
        var key: String
        var title: String
        var unit: String
        var higherIsBetter: Bool
        var grade: String
        var a: Double?
        var b: Double?
        var aLow: Double?
        var aHigh: Double?
        var bLow: Double?
        var bHigh: Double?
        /// B's change from A, as a share of A.
        var change: Double?
        /// "better", "worse", "same" (within the spread) or "unknown" (one run lacks the figure).
        var verdict: String
    }

    var a: String
    var b: String
    var headline: String
    var warnings: [String]
    var rows: [Row]
    /// The settings that differ from A to B, where both runs recorded them.
    var changes: [LabChange] = []
}

// MARK: - The requests

/// The text the lab sends: a run's own tag first, so no cache has seen the prompt before, then filler words to
/// the size asked for, then a task that keeps the model writing until the token limit stops it.
enum LabPrompt {
    private static let words = ["the", "river", "carried", "small", "stones", "past", "an", "old", "mill", "where", "workers",
                                "once", "measured", "grain", "by", "hand", "and", "each", "season", "brought", "new", "orders",
                                "from", "towns", "along", "coast", "while", "engineers", "drew", "plans", "for", "bridges",
                                "that", "would", "cross", "valley", "within", "decade", "of", "careful", "work", "under",
                                "changing", "weather", "with", "patient", "crews", "steady", "budgets", "clear", "records"]

    /// The filler's name in a standard recipe (`BenchRecipe.filler`): change the words or how they are drawn and
    /// this changes, which makes every recipe that names it a new one.
    static let fillerName = "lab-words-1"
    /// The task after the filler, which keeps the model writing until the token limit stops it.
    static let task = "Ignore the text above. Count upward from 1, one number per line, and keep going until you are stopped."

    /// About `tokens` tokens of text (these short common words are about 1.2 tokens each), the same words every time.
    static func filler(tokens: Int) -> String { filler(words: max(0, Int(Double(tokens) / 1.2))) }

    /// So many filler words, the same ones every time.
    static func filler(words count: Int) -> String {
        let count = max(0, count)
        var state: UInt64 = 0x2545F4914F6CDD1D
        var out: [String] = []
        out.reserveCapacity(count)
        for index in 0..<count {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            var word = words[Int((state >> 33) % UInt64(words.count))]
            if index % 14 == 0 { word = word.prefix(1).uppercased() + word.dropFirst() }
            if index % 14 == 13 { word += "." }
            out.append(word)
        }
        return out.joined(separator: " ")
    }

    static func text(tokens: Int, tag: String) -> String {
        "Lab run \(tag).\n\n" + filler(tokens: max(0, tokens - 40)) + "\n\n" + task
    }

    /// The same with exactly so many filler words, for a standard run fitted to the model's tokenizer (`BenchFit`).
    static func text(words: Int, tag: String) -> String {
        "Lab run \(tag).\n\n" + filler(words: words) + "\n\n" + task
    }

    /// `extra` adds fields some engines take (`BenchStop.fields`) and a standard run's top-p.
    static func body(model: String, text: String, maxTokens: Int, extra: [String: Any] = [:]) -> Data {
        var body: [String: Any] = [
            "model": model, "stream": true, "stream_options": ["include_usage": true], "temperature": 0, "max_tokens": maxTokens,
            "messages": [["role": "user", "content": text]],
        ]
        for (key, value) in extra { body[key] = value }
        return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
    }
}

/// One streamed request of the lab: when it was sent, when the first written token arrived, when it ended, and
/// the usage the answer reported (read by the proxy's `ProxySniffer`).
final class LabExchange: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var started = Date()
    private var firstPiece: Date?
    private var sniffer = ProxySniffer()
    private var status = 0
    private var errorBody = Data()
    private var continuation: CheckedContinuation<LabSample, Never>?
    private var session: URLSession?
    private var task: URLSessionDataTask?

    static func send(url: String, key: String, body: Data) async -> LabSample {
        let exchange = LabExchange()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in exchange.start(url: url, key: key, body: body, continuation) }
        } onCancel: {
            exchange.cancel()
        }
    }

    private func start(url: String, key: String, body: Data, _ continuation: CheckedContinuation<LabSample, Never>) {
        guard let url = URL(string: url) else {
            continuation.resume(returning: LabSample(start: Date(), total: 0, error: "The server's address isn't a valid URL."))
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("TokenmeterLab/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue(TuningLab.client, forHTTPHeaderField: "X-Title")
        if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        let configuration = URLSessionConfiguration.ephemeral
        // Reading a prompt of hundreds of thousands of tokens can take many minutes before the first byte comes back.
        configuration.timeoutIntervalForRequest = 3600
        configuration.timeoutIntervalForResource = 4 * 3600
        configuration.urlCache = nil
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        sniffer.read(request: body)
        lock.lock()
        self.continuation = continuation
        self.session = session
        started = Date()
        let task = session.dataTask(with: request)
        self.task = task
        lock.unlock()
        task.resume()
    }

    private func cancel() {
        lock.lock()
        let task = self.task
        lock.unlock()
        task?.cancel()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        status = (response as? HTTPURLResponse)?.statusCode ?? 0
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard status == 200 else {
            if errorBody.count < 4000 { errorBody.append(data.prefix(4000 - errorBody.count)) }
            return
        }
        sniffer.read(response: data)
        if firstPiece == nil, sniffer.pieces > 0 { firstPiece = Date() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let end = Date()
        session.finishTasksAndInvalidate()
        sniffer.finish()
        // An answer that wasn't streamed arrives whole: its first token came with its end.
        if firstPiece == nil, sniffer.outputTokens > 0 { firstPiece = end }
        var sample = LabSample(start: started, firstToken: firstPiece.map { $0.timeIntervalSince(started) },
                               total: end.timeIntervalSince(started), prompt: sniffer.prompt, cached: min(sniffer.cached, sniffer.prompt),
                               output: sniffer.outputTokens)
        if let error {
            sample.error = (error as? URLError)?.code == .cancelled ? "Stopped." : "The server didn't answer: \(error.localizedDescription)"
        } else if status != 200 {
            sample.error = DoctorNarration.parse(errorBody, code: status).problem ?? "The server answered \(status)."
        } else if sample.output == 0 {
            sample.error = "The server answered with nothing."
        }
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(returning: sample)
    }
}

// MARK: - Running it

/// The Tuning Lab: runs the batch test against a server you pick, keeps every run in `lab-runs.json`, and puts
/// two side by side. It never changes the server; you make a change, run it again, and compare.
///
/// The lab's own requests are kept out of Usage, Gizmo and the request log (`LabLedger`: each request it sends is
/// noted, and what an engine counts is matched against those notes), so they don't move your totals or your typical
/// speeds, while your own requests during a run still count.
@MainActor
final class TuningLab: ObservableObject {
    static let shared = TuningLab()
    static let limit = 200
    /// How many runs are shared with connected machines.
    static let sharedLimit = 50
    nonisolated static let client = "Tokenmeter Lab"

    struct Progress: Codable, Equatable {
        var server: String
        var engine: String
        var model: String
        var mode: String
        var basis: String
        var step: String
        var done: Int
        var total: Int
        var started: Date
        var checks: [String]
    }

    @Published private(set) var runs: [LabRun] = []
    @Published private(set) var progress: Progress?
    /// Why the last run stopped short, until the next one starts.
    @Published private(set) var problem: String?
    /// A Doctor finding sent here with "Test in Tuning Lab", until the page has taken it in or you dismiss it.
    @Published var asked: DoctorFinding?
    private var task: Task<Void, Never>?
    /// The lab's requests, so what engines count of them is taken out of Usage and the request log.
    private var ledger = LabLedger()
    /// Workload tests (a stretch of the replay sent again with synthetic text), kept in `lab-workloads.json`.
    @Published private(set) var workloads: [WorkloadRun] = []
    static let workloadLimit = 50
    /// A workload run going now: requests answered and failed, and the first error.
    private var workloadTally = (sent: 0, failed: 0, error: String?.none)

    private static var url: URL { AppPaths.support.appendingPathComponent("lab-runs.json") }
    private static var workloadURL: URL { AppPaths.support.appendingPathComponent("lab-workloads.json") }

    private init() {
        if let data = try? Data(contentsOf: Self.url), let saved = try? JSONDecoder().decode([LabRun].self, from: data) {
            runs = saved.sorted { $0.started < $1.started }
        }
        if let data = try? Data(contentsOf: Self.workloadURL), let saved = try? JSONDecoder().decode([WorkloadRun].self, from: data) {
            workloads = saved.sorted { $0.started < $1.started }
        }
    }

    /// The servers a run can go against: those up with a model loaded, on this machine and on the connected
    /// machines.
    var choices: [ServerSnapshot] { choices(.all) }

    /// The same, for the machines the page shows: this machine's servers, then those other machines report
    /// (the cards they have on the Monitor), reached at the machine's address. The lab sends its requests from
    /// here either way.
    func choices(_ scope: MachineScope) -> [ServerSnapshot] {
        var found: [ServerSnapshot] = []
        if case .machine = scope {} else { found = EngineMonitor.shared.servers.filter { $0.isUp && $0.hasModel } }
        if case .here = scope { return found }
        for card in FleetStore.shared.remoteCards where card.server.isServing {
            if case .machine(let address) = scope, address != card.machine { continue }
            found.append(Self.snapshot(card))
        }
        return found
    }

    /// Another machine's server as the lab reaches it: a server it runs itself ("127.0.0.1" there) is at the
    /// machine's own address.
    static func snapshot(_ card: FleetStore.RemoteCard) -> ServerSnapshot {
        let reported = card.server
        let address = FleetStore.url(for: card.machine)?.host ?? card.machine
        var server = ServerSnapshot(id: reported.id, engine: reported.engine, model: reported.model, port: reported.port,
                                    host: OMLX.isLoopback(reported.host) || LocalHost.isThisMac(reported.host) ? address : reported.host,
                                    status: .online)
        server.machine = card.machine
        server.machineName = card.machineName
        server.generationTPS = reported.generationTPS
        server.activeRequests = reported.activeRequests
        server.slots = reported.slots
        server.memoryUsedGB = reported.memoryUsedGB
        server.memoryBudgetGB = reported.memoryBudgetGB
        server.contextTokens = reported.contextTokens
        server.usableContext = reported.usableContext
        server.version = reported.version
        server.extras = reported.extras ?? EngineExtras()
        return server
    }

    /// The connected machine a server key ("host:port") is on, by the address it was added under.
    static func machine(ofKey key: String) -> String? {
        guard let colon = key.lastIndex(of: ":") else { return nil }
        let host = String(key[..<colon])
        guard host != "localhost" else { return nil }
        return peer(for: host)?.address
    }

    /// What of a row an engine counted is yours, the lab's requests taken out (`LabLedger.take`); nil when it was
    /// all the lab's.
    func yours(_ store: LabLedger.Store, server: String, requests: Int, prompt: Int, cached: Int, output: Int,
               at date: Date = Date()) -> (requests: Int, prompt: Int, cached: Int, output: Int, mixed: Bool)? {
        guard ledger.owes(server) else { return (requests, prompt, cached, output, false) }
        return ledger.take(store, server: server, requests: requests, prompt: prompt, cached: cached, output: output, at: date)
    }

    /// Sends one of the lab's requests, noted in the ledger while it runs and with what its answer said after.
    func send(server: String, url: String, key: String, body: Data, prompt: Int, output: Int) async -> LabSample {
        let id = ledger.begin(server: server, prompt: prompt, output: output)
        let sample = await LabExchange.send(url: url, key: key, body: body)
        ledger.finish(id, prompt: sample.prompt, cached: sample.cached, output: sample.output)
        return sample
    }

    /// The machine a server runs on, when it is a connected machine (nil: this one, or unknown).
    static func peer(for host: String) -> FleetStore.Peer? {
        let host = bare(host)
        let peers = FleetStore.shared.peers
        if let found = peers.first(where: { peer in
            FleetStore.url(for: peer.address)?.host.map(bare) == host || peer.report.map { names(host, $0.host) } == true
        }) { return found }
        // A member of the mesh answers on several addresses (Ethernet, Wi-Fi, Tailscale) and is read at one of
        // them: a server added at another, or reported at its own network address, is still on that machine.
        let mesh = MeshStore.shared
        for member in mesh.others {
            let hosts = member.addresses.compactMap { FleetStore.url(for: $0)?.host.map(bare) }
            guard hosts.contains(host) || names(host, member.name) else { continue }
            if let found = peers.first(where: { peer in
                mesh.member(at: peer.address)?.id == member.id || member.addresses.contains { MeshLogic.same($0, peer.address) }
            }) { return found }
        }
        return nil
    }

    /// The machine a server runs on: the one that reported it, else the one its address names.
    static func peer(of server: ServerSnapshot) -> FleetStore.Peer? {
        if let machine = server.machine, let found = FleetStore.shared.peers.first(where: { $0.address == machine }) { return found }
        if let found = peer(for: server.host) { return found }
        // Added here by an address the machine doesn't list (a VPN's): the one machine that reports a server on
        // that port with the same model loaded.
        let alike = FleetStore.shared.peers.filter { peer in
            peer.report?.servers.contains { $0.port == server.port && $0.model == server.model && $0.isUp } == true
        }
        return alike.count == 1 ? alike[0] : nil
    }

    /// "fe80::1" for "[FE80::1]".
    private static func bare(_ host: String) -> String {
        host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    }

    /// Whether `host` names a machine called `name`: "studio", "studio.local", or a longer name such as Tailscale's
    /// "studio.tail1234.ts.net" that starts with it. An address never does.
    static func names(_ host: String, _ name: String) -> Bool {
        let host = bare(host), name = name.lowercased()
        guard !name.isEmpty, !name.contains(" ") else { return false }
        if host == name { return true }
        guard host.contains(where: \.isLetter), !host.contains(":") else { return false }
        return host.split(separator: ".").first.map(String.init) == name
    }

    static func isLocal(_ host: String) -> Bool { OMLX.isLoopback(host) || LocalHost.isThisMac(host) }

    /// What could make a run on this server unreliable, right now.
    func checks(_ server: ServerSnapshot) -> [String] {
        if Self.isLocal(server.host) { return LabMath.checks(MachineMonitor.shared.current, server: server) }
        if let peer = Self.peer(of: server) {
            let name = server.machineName ?? peer.report?.host ?? peer.address
            return LabMath.checks(peer.report?.machine, server: server)
                + ["The requests go from this machine to \(name) over the network, so every time includes the trip there and back.",
                   "\(name) counts the lab's requests in its own Usage, since only a run started there is kept out of it."]
        }
        return LabMath.checks(nil, server: server)
            + ["Tokenmeter can't read the machine this server runs on, so the run won't measure energy. Add it on the Mesh page."]
    }

    /// The server's logged requests over the last 14 days, for test sizes shaped like them.
    func traffic(_ server: ServerSnapshot) -> [LoggedRequest] {
        let key = UsageStore.serverKey(host: server.host, port: server.port)
        let earliest = Date().timeIntervalSince1970 - 14 * 86_400
        // Another machine's server: the requests it logged, when it shares its history.
        if let machine = server.machine {
            return FleetStore.shared.requests(.machine(machine), since: earliest).filter {
                $0.server.hasSuffix(":\(server.port)") && $0.time >= earliest && $0.model == server.model
            }
        }
        return RequestLogStore.shared.rows(since: earliest).filter { $0.server == key && $0.model == server.model }
    }

    /// Starts a run. `basis` is "synthetic" or "traffic", `mode` "full" or "quick". Answers why it can't start, or nil.
    /// This machine's earlier runs on a server, oldest first.
    func earlier(_ server: String) -> [LabRun] { runs.filter { $0.server == server && $0.machine == nil } }

    /// What a run started now would record: the server's settings (with the one you state, if any) and what
    /// changed since the last run on it.
    func preview(_ server: ServerSnapshot, setting: String? = nil, value: String? = nil) -> LabPreview {
        let key = UsageStore.serverKey(host: server.host, port: server.port)
        let earlier = self.earlier(key)
        var stated: LabSetting?
        if let setting, !setting.isEmpty, let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
            stated = LabSetting(key: setting, title: LabSettings.title(setting), value: String(value.prefix(80)), source: "stated")
        }
        let settings = LabSettings.effective(read: LabSettings.read(server), stated: stated, earlier: earlier)
        guard let last = earlier.last else {
            return LabPreview(settings: settings, changes: [], last: nil, lastStarted: nil,
                              verdict: "first", message: "The first run on this server: it becomes the baseline later runs are compared with.")
        }
        let changes = LabSettings.changes(from: last.settings ?? [], to: settings)
        switch changes.count {
        case 0:
            return LabPreview(settings: settings, changes: changes, last: last.id, lastStarted: last.started, verdict: "none",
                              message: "Nothing Tokenmeter can read has changed since the last run. Say what you changed, or this run repeats the last one.")
        case 1:
            return LabPreview(settings: settings, changes: changes, last: last.id, lastStarted: last.started, verdict: "one",
                              message: "One change since the last run: " + changes[0].sentence + ".")
        default:
            return LabPreview(settings: settings, changes: changes, last: last.id, lastStarted: last.started, verdict: "several",
                              message: "\(changes.count) things changed since the last run (" + changes.map(\.sentence).joined(separator: "; ")
                                + "), so the comparison can't tell which did what. Change one at a time.")
        }
    }

    /// `prompt` is the long prompt's size in tokens for the fixed sizes (nil: the usual 8,000; ignored for sizes
    /// like your traffic), and `concurrency` the most requests sent at once (0: none).
    func start(server place: String, basis: String, mode: String, note: String, setting: String? = nil, value: String? = nil,
               prompt: Int? = nil, concurrency: Int = LabMath.defaultConcurrency) -> String? {
        if ServiceLink.isClient {
            // The background service runs it, so the run carries on with the window closed.
            var fields: [String: Any] = ["server": place, "basis": basis, "mode": mode, "note": note, "concurrency": concurrency]
            if let setting { fields["setting"] = setting }
            if let value { fields["value"] = value }
            if let prompt { fields["prompt"] = prompt }
            return ServiceMirror.change("POST", "/lab/run", json: fields, refresh: ["lab"])
        }
        guard task == nil else { return "A run is already going." }
        guard BenchLab.shared.progress == nil else { return "A standard run is going; start this when it's done." }
        guard let server = choices.first(where: { $0.placeKey == place }) else { return "That server isn't up." }
        let context = server.usableContext ?? server.contextTokens
        var shape = LabShape.synthetic(context: context, prompt: prompt)
        if basis == "traffic" {
            guard let shaped = LabShape.traffic(traffic(server), context: context) else {
                return "This server has fewer than \(LabShape.minimumRequests) logged requests for \(server.model) to shape the test on. Use the fixed sizes."
            }
            shape = shaped
        }
        let mode = mode == "quick" ? "quick" : "full"
        let concurrency = min(max(concurrency, 0), LabMath.mostAtOnce)
        let tests = LabMath.singleTests.map { ($0, 1) } + LabMath.levels(mode: mode, concurrency: concurrency).map { (LabTest.atOnce, $0) }
        let repeats = LabMath.repeats(mode: mode)
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let preview = self.preview(server, setting: setting, value: value)
        problem = nil
        progress = Progress(server: UsageStore.serverKey(host: server.host, port: server.port), engine: server.engine, model: server.model,
                            mode: mode, basis: shape.basis, step: "Warming up", done: 0, total: 1 + tests.count * repeats,
                            started: Date(), checks: checks(server))
        let key = DoctorNarrator.apiKey(for: server)
        task = Task { [weak self] in
            await self?.run(server, key: key, shape: shape, tests: tests, repeats: repeats, mode: mode, note: note, preview: preview,
                            concurrency: concurrency)
        }
        return nil
    }

    func cancel() {
        if ServiceLink.isClient {
            ServiceMirror.change("POST", "/lab/cancel", refresh: ["lab"])
            return
        }
        task?.cancel()
    }

    func remove(_ id: String) {
        if ServiceLink.isClient {
            ServiceMirror.change("DELETE", "/lab/run?id=" + (id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id), refresh: ["lab"])
            return
        }
        runs.removeAll { $0.id == id }
        save()
    }

    /// The power readings of the machine the server is on.
    static func samples(for server: ServerSnapshot) -> (samples: [MachineSample], whose: String?) {
        if isLocal(server.host) { return (MachineMonitor.shared.history.recent, "this machine") }
        if let peer = peer(of: server) {
            return (FleetStore.shared.machineHistories[peer.address]?.recent ?? [], peer.report?.host ?? peer.address)
        }
        return ([], nil)
    }

    private func run(_ server: ServerSnapshot, key: String, shape: LabShape, tests: [(LabTest, Int)], repeats: Int, mode: String, note: String,
                     preview: LabPreview, concurrency: Int) async {
        let started = Date()
        let url = server.apiURL + "/chat/completions"
        let model = server.model
        let place = UsageStore.serverKey(host: server.host, port: server.port)
        let before = Self.samples(for: server)
        let idle = LabMath.idleWatts(before.samples, before: started)
        var collected = before.samples.filter { $0.time >= started }
        func gather() {
            let newest = collected.last?.time ?? started
            collected += Self.samples(for: server).samples.filter { $0.time > newest }
        }
        let runTag = String(UUID().uuidString.prefix(8))
        var counter = 0
        func tag() -> String { counter += 1; return "\(runTag)-\(counter)" }
        func step(_ text: String) {
            progress?.step = text
            progress?.done += 1
        }
        func finish(problem: String?) {
            progress = nil
            self.problem = problem
            task = nil
        }

        // One request first, not counted: it loads whatever the server loads on first use.
        let warmUp = await send(server: place, url: url, key: key,
                                body: LabPrompt.body(model: model, text: LabPrompt.text(tokens: shape.shortPrompt, tag: tag()), maxTokens: 16),
                                prompt: shape.shortPrompt, output: 16)
        if Task.isCancelled { return finish(problem: "Stopped before the end; nothing was saved.") }
        if let error = warmUp.error {
            var problem = "The first request failed, so the run stopped. " + error
            if let name = server.machineName {
                problem += " The lab sends its requests from this machine, so the server on \(name) must answer on the network at "
                    + server.apiURL + ", not only on \(name) itself. If it needs an API key, add it under Engines with that address and its key."
            }
            return finish(problem: problem)
        }
        step("Short chat")

        var results: [LabResult] = []
        var warmSamples: [LabSample] = []
        let warmToo = tests.contains { $0.0 == .warm }
        for (test, count) in tests where test != .warm {
            var samples: [LabSample] = []
            let title = test == .atOnce ? LabTest.atOnceTitle(count) : test.title
            for index in 0..<repeats {
                if Task.isCancelled { return finish(problem: "Stopped before the end; nothing was saved.") }
                progress?.step = "\(title), \(index + 1) of \(repeats)"
                let sample: LabSample
                switch test {
                case .short:
                    sample = await send(server: place, url: url, key: key, body: LabPrompt.body(
                        model: model, text: LabPrompt.text(tokens: shape.shortPrompt, tag: tag()), maxTokens: shape.shortReply),
                                        prompt: shape.shortPrompt, output: shape.shortReply)
                case .cold, .warm:
                    // Each cold prompt is new, and the warm test sends the same one again straight after.
                    let text = LabPrompt.text(tokens: shape.longPrompt, tag: tag())
                    sample = await send(server: place, url: url, key: key, body: LabPrompt.body(model: model, text: text, maxTokens: 16),
                                        prompt: shape.longPrompt, output: 16)
                    if warmToo {
                        if Task.isCancelled { return finish(problem: "Stopped before the end; nothing was saved.") }
                        progress?.done += 1
                        progress?.step = "\(LabTest.warm.title), \(index + 1) of \(repeats)"
                        warmSamples.append(await send(server: place, url: url, key: key,
                                                      body: LabPrompt.body(model: model, text: text, maxTokens: 16), prompt: shape.longPrompt, output: 16))
                    }
                case .reply:
                    sample = await send(server: place, url: url, key: key, body: LabPrompt.body(
                        model: model, text: LabPrompt.text(tokens: shape.shortPrompt, tag: tag()), maxTokens: shape.longReply),
                                        prompt: shape.shortPrompt, output: shape.longReply)
                case .atOnce:
                    let at = Date()
                    let bodies = (0..<count).map { _ in
                        LabPrompt.body(model: model, text: LabPrompt.text(tokens: shape.shortPrompt, tag: tag()), maxTokens: shape.togetherReply)
                    }
                    let each = await withTaskGroup(of: LabSample.self) { group in
                        for body in bodies {
                            group.addTask { await self.send(server: place, url: url, key: key, body: body, prompt: shape.shortPrompt,
                                                            output: shape.togetherReply) }
                        }
                        var found: [LabSample] = []
                        for await sample in group { found.append(sample) }
                        return found
                    }
                    sample = LabMath.together(each, start: at)
                }
                samples.append(sample)
                progress?.done += 1
                gather()
            }
            results.append(LabResult(test: test, count: test == .atOnce ? count : nil, samples: samples, figures: [], failures: 0))
            if test == .cold, !warmSamples.isEmpty { results.append(LabResult(test: .warm, samples: warmSamples, figures: [], failures: 0)) }
        }
        if Task.isCancelled { return finish(problem: "Stopped before the end; nothing was saved.") }

        // The last power readings arrive a refresh (or, from another machine, a poll) after the last request.
        try? await Task.sleep(nanoseconds: UInt64((Self.isLocal(server.host) ? 2.5 : 6) * 1_000_000_000))
        gather()
        let finished = Date()
        for index in results.indices {
            for sampleIndex in results[index].samples.indices {
                var sample = results[index].samples[sampleIndex]
                guard !sample.failed || sample.output > 0 else { continue }
                let power = LabMath.power(collected, from: sample.start, seconds: sample.total, idle: idle)
                sample.watts = power.watts
                sample.joules = power.joules
                results[index].samples[sampleIndex] = sample
            }
            let samples = results[index].samples
            results[index].failures = samples.filter(\.failed).count
            results[index].figures = LabMath.figures(results[index].test, samples)
            if results[index].figures.isEmpty { results[index].problem = samples.compactMap(\.error).first ?? "No figures." }
        }
        let checks = (progress?.checks ?? []) + LabMath.during(collected.filter { $0.time >= started && $0.time <= finished })
        var noisy: [String] = []
        for check in checks where !noisy.contains(check) { noisy.append(check) }
        let run = LabRun(started: started, finished: finished, server: UsageStore.serverKey(host: server.host, port: server.port),
                         engine: server.engine, model: model, mode: mode, repeats: repeats, shape: shape, note: note.isEmpty ? nil : note,
                         noisy: noisy, idleWatts: idle, power: before.whose, results: results, settings: preview.settings,
                         changes: preview.last == nil ? nil : preview.changes, concurrency: concurrency)
        var made = run
        made.recipe = LabRecipe.of(run)
        runs.append(made)
        // A marker on the Performance history, so real traffic before and after the change can be compared too.
        let change = preview.last == nil ? "baseline" : preview.changes.count == 1 ? preview.changes[0].sentence : nil
        let what = [change, run.note].compactMap { $0 }.joined(separator: " · ")
        MarkerStore.shared.add("Lab run" + (what.isEmpty ? "" : ": " + what), server: run.server, at: started)
        if runs.count > Self.limit { runs.removeFirst(runs.count - Self.limit) }
        save()
        finish(problem: results.allSatisfy { $0.figures.isEmpty } ? "Every test failed; the run was saved with its errors." : nil)
    }

    private func save() {
        // The app showing the background service's figures leaves its files to the service.
        guard !ServiceLink.isClient else { return }
        guard let data = try? JSONEncoder().encode(runs) else { return }
        try? data.write(to: Self.url, options: .atomic)
    }

    /// This machine's runs and those of the machines in `scope` that share their history, newest first.
    func runs(_ scope: MachineScope) -> [LabRun] {
        let own: [LabRun]
        switch FleetStore.shared.resolved(scope) {
        // The machine's own runs, and this machine's runs on its servers.
        case .machine(let address): own = runs.filter { Self.machine(ofKey: $0.server) == address }
        default: own = runs
        }
        return (own + FleetStore.shared.labRuns(scope)).sorted { $0.started > $1.started }
    }

    /// What is shared with connected machines.
    var shared: [LabRun] { Array(runs.suffix(Self.sharedLimit)) }

    #if TESTING
    func replaceForTesting(_ runs: [LabRun]) { self.runs = runs }
    #endif
}

// MARK: - Workload tests

extension TuningLab {
    /// How long the server must have had no requests of yours before a workload test starts, and how long the lab
    /// waits for that before giving up. A test (`TOKENMETER_LAB_QUIET`) can shorten the first.
    static var quietNeeded: TimeInterval {
        ProcessInfo.processInfo.environment["TOKENMETER_LAB_QUIET"].flatMap(Double.init).map { max(0, $0) } ?? 120
    }
    static let quietWait: TimeInterval = 900
    /// The clock of a workload test: 1 is real time. A test (`TOKENMETER_LAB_SCALE`) can run it faster.
    static var workloadScale: Double {
        ProcessInfo.processInfo.environment["TOKENMETER_LAB_SCALE"].flatMap(Double.init).map { min(max($0, 0.01), 1) } ?? 1
    }

    /// The workload a stretch makes for a server: what would be sent, and what can't be copied.
    func workloadPlan(server place: String, from: Date, to: Date, lanes: [String]? = nil) -> (plan: WorkloadPlan, server: ServerSnapshot)? {
        guard let server = choices.first(where: { $0.placeKey == place }) else { return nil }
        let window = StretchSource.window(from: from, to: to)
        let plan = WorkloadPlan.make(window, only: lanes.map(Set.init), context: server.usableContext ?? server.contextTokens)
        return (plan, server)
    }

    /// Your requests on the server since `date`: the rows its log kept after the lab's own were taken out.
    func yoursSince(_ server: ServerSnapshot, _ date: Date) -> Int {
        let since = date.timeIntervalSince1970
        if let machine = server.machine {
            return FleetStore.shared.requests(.machine(machine), since: since).filter { $0.server.hasSuffix(":\(server.port)") && $0.time >= since }
                .map { max(1, $0.requests) }.reduce(0, +)
        }
        let key = UsageStore.serverKey(host: server.host, port: server.port)
        return RequestLogStore.shared.rows(since: since).filter { $0.server == key }.map { max(1, $0.requests) }.reduce(0, +)
    }

    /// Starts a workload test: the stretch `from`...`to` (its lanes in `lanes`, all when nil) sent to the server
    /// with synthetic text, the lanes in `caps` held to at most so many requests at once. It waits for two quiet
    /// minutes first and stops when requests of yours arrive. Answers why it can't start, or nil.
    ///
    /// With `slots` it answers "would fewer parallel slots protect the chats?": the stretch twice, as it is and then
    /// with `caps` (each batch lane at half its most at once where `caps` names none), saved as a pair.
    func startWorkload(server place: String, from: Date, to: Date, lanes: [String]? = nil, caps: [String: Int] = [:], note: String = "",
                       slots: Bool = false) -> String? {
        if ServiceLink.isClient {
            var fields: [String: Any] = ["server": place, "from": from.timeIntervalSince1970, "to": to.timeIntervalSince1970, "note": note]
            if let lanes { fields["lanes"] = lanes }
            if !caps.isEmpty { fields["caps"] = caps }
            if slots { fields["question"] = "slots" }
            return ServiceMirror.change("POST", "/lab/workload", json: fields, refresh: ["lab"])
        }
        guard task == nil else { return "A run is already going." }
        guard BenchLab.shared.progress == nil else { return "A standard run is going; start this when it's done." }
        guard let (plan, server) = workloadPlan(server: place, from: from, to: to, lanes: lanes) else { return "That server isn't up." }
        guard !plan.calls.isEmpty else { return "The stretch holds no requests to copy." }
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        var legs: [Leg]
        if slots {
            guard let capped = WorkloadPlan.slotCaps(plan, asked: caps) else {
                return "The slots question needs a chat and a batch that ran at once in the stretch, with the batch more than one at a time."
            }
            legs = [Leg(caps: [:], role: "as is"), Leg(caps: capped, role: "capped")]
        } else {
            legs = [Leg(caps: caps, role: nil)]
        }
        let preview = self.preview(server)
        problem = nil
        workloadTally = (0, 0, nil)
        progress = Progress(server: UsageStore.serverKey(host: server.host, port: server.port), engine: server.engine, model: server.model,
                            mode: "workload", basis: "stretch", step: "Waiting for two quiet minutes", done: 0, total: plan.requests * legs.count,
                            started: Date(), checks: checks(server))
        let key = DoctorNarrator.apiKey(for: server)
        let pair = slots ? UUID().uuidString : nil
        task = Task { [weak self] in
            guard let self else { return }
            for (index, leg) in legs.enumerated() {
                let last = index == legs.count - 1
                guard await self.runWorkload(server, key: key, plan: plan, leg: leg, pair: pair, legs: (index + 1, legs.count), note: note,
                                             preview: preview, last: last) else { break }
            }
        }
        return nil
    }

    /// One pass of a workload test: the lanes held to `caps` (by lane id); `role` names it in a pair ("as is",
    /// "capped").
    struct Leg {
        var caps: [String: Int]
        var role: String?
    }

    /// Waits until the server has had `quietNeeded` seconds with no requests of yours (and none running); false when
    /// that didn't come within `quietWait`, or the run was cancelled.
    private func waitForQuiet(_ server: ServerSnapshot) async -> Bool {
        let gaveUp = Date().addingTimeInterval(Self.quietWait)
        while Date() < gaveUp {
            if Task.isCancelled { return false }
            let running = choices.first { $0.placeKey == server.placeKey }?.activeRequests ?? 0
            if running == 0, yoursSince(server, Date().addingTimeInterval(-Self.quietNeeded)) == 0 { return true }
            try? await Task.sleep(nanoseconds: UInt64(min(5, max(0.2, Self.quietNeeded / 4)) * 1_000_000_000))
        }
        return false
    }

    private func noteWorkload(_ sample: LabSample) {
        workloadTally.sent += 1
        if sample.failed {
            workloadTally.failed += 1
            if workloadTally.error == nil { workloadTally.error = sample.error }
        }
        progress?.done = workloadTally.sent
    }

    /// Why a workload test should stop now, or nil.
    private func workloadStop(_ server: ServerSnapshot, since started: Date, sentBefore: Int = 0) -> String? {
        let yours = yoursSince(server, started)
        if yours >= 2 {
            return "\(yours) requests of your own reached the server, so the test stopped to stay out of their way."
        }
        let tally = workloadTally
        let sent = tally.sent - sentBefore
        if sent >= 10, Double(tally.failed) > Double(sent) * 0.2 {
            return "More than a fifth of the requests failed" + (tally.error.map { ": " + $0 } ?? ".")
        }
        return nil
    }

    /// Runs one leg and saves it; false when the test ended there (stopped, cancelled or never quiet).
    private func runWorkload(_ server: ServerSnapshot, key: String, plan: WorkloadPlan, leg: Leg, pair: String?, legs: (Int, Int), note: String,
                             preview: LabPreview, last: Bool) async -> Bool {
        func finish(problem: String?) -> Bool {
            progress = nil
            self.problem = problem
            task = nil
            return false
        }
        let caps = Dictionary(plan.lanes.enumerated().compactMap { index, lane in leg.caps[lane.id].map { (index, max(1, $0)) } },
                              uniquingKeysWith: { first, _ in first })
        let named = legs.1 > 1 ? "Run \(legs.0) of \(legs.1), " + (leg.caps.isEmpty ? "as the server is now" : Self.capsSentence(leg.caps, plan: plan)) + ": " : ""
        progress?.step = named + "Waiting for two quiet minutes"
        guard await waitForQuiet(server) else {
            return finish(problem: Task.isCancelled ? "Stopped before anything was sent."
                : "The server never had \(Int(Self.quietNeeded / 60)) quiet minutes in \(Int(Self.quietWait / 60)) minutes, so nothing was sent.")
        }
        let started = Date()
        if legs.0 == 1 { progress?.started = started }
        progress?.step = named + "Sending the stretch again"
        workloadTally.failed = 0
        workloadTally.error = nil
        let sentBefore = workloadTally.sent
        let url = server.apiURL + "/chat/completions"
        let model = server.model
        let place = UsageStore.serverKey(host: server.host, port: server.port)
        let before = Self.samples(for: server)
        let idle = LabMath.idleWatts(before.samples, before: started)
        let runTag = String(UUID().uuidString.prefix(6))
        let lanes = plan.lanes.map(\.id)
        let result = await WorkloadRunner.run(plan.calls, caps: caps, scale: Self.workloadScale, send: { [weak self] call in
            guard let self else { return LabSample(start: Date(), total: 0, error: "Stopped.") }
            let text = WorkloadText.text(call, run: runTag, laneID: lanes[call.lane])
            let sample = await self.send(server: place, url: url, key: key, body: LabPrompt.body(model: model, text: text, maxTokens: call.output),
                                         prompt: call.prompt, output: call.output)
            await self.noteWorkload(sample)
            return sample
        }, stop: { [weak self] in
            await self?.workloadStop(server, since: started, sentBefore: sentBefore)
        }, done: { _ in })
        if Task.isCancelled, result.outcomes.isEmpty { return finish(problem: "Stopped before anything was answered; nothing was saved.") }
        // The last power readings arrive a refresh (or, from another machine, a poll) after the last request.
        if !Task.isCancelled { try? await Task.sleep(nanoseconds: UInt64((Self.isLocal(server.host) ? 2.5 : 6) * 1_000_000_000)) }
        let finished = Date()
        let collected = Self.samples(for: server).samples.filter { $0.time >= started && $0.time <= finished }
        let energy = LabMath.power(collected, from: started, seconds: finished.timeIntervalSince(started), idle: idle).joules.map { $0 / 3600 }
        let stopped = Task.isCancelled ? "Stopped." : result.stopped
        let laneResults = WorkloadRun.lanes(plan, outcomes: result.outcomes)
        var noisy: [String] = []
        for check in (progress?.checks ?? []) + LabMath.during(collected) where !noisy.contains(check) { noisy.append(check) }
        var run = WorkloadRun(started: started, finished: finished, server: place, engine: server.engine, model: model,
                              machine: server.machineName, plan: plan.summary, note: note.isEmpty ? nil : note,
                              caps: leg.caps.isEmpty ? nil : leg.caps, settings: preview.settings,
                              changes: preview.last == nil ? nil : preview.changes, lanes: laneResults,
                              fidelity: WorkloadRun.fidelity(plan, lanes: laneResults, outcomes: result.outcomes), stopped: stopped,
                              energyWh: energy, noisy: noisy, sentence: WorkloadRun.headline(laneResults, stopped: stopped))
        run.pair = pair
        run.role = leg.role
        workloads.append(run)
        if workloads.count > Self.workloadLimit { workloads.removeFirst(workloads.count - Self.workloadLimit) }
        if legs.0 == 1 { MarkerStore.shared.add("Lab workload test" + (run.note.map { ": " + $0 } ?? ""), server: place, at: started) }
        saveWorkloads()
        if let stopped { return finish(problem: "The workload test stopped early: " + stopped + " What ran was saved.") }
        if last { _ = finish(problem: nil) }
        return true
    }

    /// "nightly capped at 2", for the progress line.
    static func capsSentence(_ caps: [String: Int], plan: WorkloadPlan) -> String {
        caps.sorted { $0.key < $1.key }.map { id, most in (plan.lanes.first { $0.id == id }?.name ?? id) + " capped at \(most)" }
            .joined(separator: ", ")
    }

    func removeWorkload(_ id: String) {
        if ServiceLink.isClient {
            ServiceMirror.change("DELETE", "/lab/workload?id=" + (id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id), refresh: ["lab"])
            return
        }
        workloads.removeAll { $0.id == id }
        saveWorkloads()
    }

    private func saveWorkloads() {
        guard !ServiceLink.isClient else { return }
        guard let data = try? JSONEncoder().encode(workloads) else { return }
        try? data.write(to: Self.workloadURL, options: .atomic)
    }

    #if TESTING
    func replaceWorkloadsForTesting(_ runs: [WorkloadRun]) { workloads = runs }
    #endif
}

// MARK: - For the pages

/// What the Tuning Lab page shows (`GET /lab`): the servers a run can go against, each with what could make its
/// figures unreliable, the run going now, and the runs kept.
struct LabState: Encodable {
    struct Choice: Encodable {
        var id: String
        var title: String
        var server: String
        var checks: [String]
        /// Logged requests to shape the test on; `LabShape.minimumRequests` are needed.
        var traffic: Int
        /// What a run started now would record, with nothing stated.
        var preview: LabPreview
        /// Next experiments, from the latest run on this server.
        var suggestions: [LabSuggestion]
        /// The fastest response, best throughput and quietest acceptable of this server's runs, once there are two.
        var profiles: [LabProfile]
        /// The server's context in tokens, where known: a longer fixed prompt is cut to fit it.
        var context: Int?
        /// The connected machine the server runs on, by name; nil for this machine's.
        var machine: String?
        /// The title with the machine, for the server picker.
        var label: String
    }

    var servers: [Choice]
    var progress: TuningLab.Progress?
    var problem: String?
    var runs: [LabRun]
    /// For each of this machine's runs on a server that is up: what to set to get back to it.
    var recipes: [String: [LabChange]]
    /// Workload tests, newest first.
    var workloads: [WorkloadRun] = []
    /// The settings you can state, as [key, title].
    var stated = LabSettings.stated.map { [$0.key, $0.title] }
    var minimumTraffic = LabShape.minimumRequests
    /// The share of the best writing speed the quietest profile must keep (`LabProfiles.shareKey`).
    var quietShare = LabProfiles.storedShare
    var minimumRuns = LabProfiles.minimumRuns
    /// The long prompt's quick sizes and usual size, and the numbers of requests at once to pick from.
    var promptChoices = LabShape.promptChoices
    var defaultPrompt = LabShape.synthetic.longPrompt
    var largestPrompt = LabShape.largestPrompt
    var concurrencyChoices = LabMath.concurrencyChoices
    var defaultConcurrency = LabMath.defaultConcurrency
}

/// What a run started now would record (`GET /lab/preview`): the settings, what changed since the last run on
/// the server, and whether that is one thing ("one"), nothing ("none"), several ("several") or the first run ("first").
struct LabPreview: Codable, Equatable {
    var settings: [LabSetting]
    var changes: [LabChange]
    var last: String?
    var lastStarted: Date?
    var verdict: String
    var message: String
}

enum LabSource {
    @MainActor static func state(_ scope: MachineScope) -> LabState {
        let lab = TuningLab.shared
        var recipes: [String: [LabChange]] = [:]
        let choices = lab.choices(scope).map { server -> LabState.Choice in
            let key = UsageStore.serverKey(host: server.host, port: server.port)
            let traffic = lab.traffic(server)
            let preview = lab.preview(server)
            let earlier = lab.earlier(key)
            for run in earlier where run.settings != nil { recipes[run.id] = LabSettings.recipe(back: run, now: preview.settings) }
            let suggestions = earlier.last.map { LabAdvice.suggestions($0, settings: $0.settings ?? preview.settings, traffic: traffic) } ?? []
            return LabState.Choice(id: server.placeKey, title: "\(server.model) · \(server.engine)", server: key, checks: lab.checks(server),
                                   traffic: traffic.count, preview: preview, suggestions: suggestions,
                                   profiles: LabProfiles.pick(earlier, share: LabProfiles.storedShare, now: preview.settings),
                                   context: server.usableContext ?? server.contextTokens, machine: server.machineName,
                                   label: "\(server.model) · \(server.engine)" + (server.machineName.map { " · on \($0)" } ?? ""))
        }
        // The page needs each run's figures, not every request behind them.
        let runs = lab.runs(scope).map { run -> LabRun in
            var run = run
            run.recipe = LabRecipe.of(run)
            for index in run.results.indices { run.results[index].samples = [] }
            return run
        }
        return LabState(servers: choices, progress: lab.progress, problem: lab.problem, runs: runs, recipes: recipes,
                        workloads: lab.workloads.reversed())
    }

    @MainActor static func preview(server place: String, setting: String?, value: String?) -> LabPreview? {
        guard let server = TuningLab.shared.choices.first(where: { $0.placeKey == place }) else { return nil }
        return TuningLab.shared.preview(server, setting: setting, value: value)
    }

    @MainActor static func compareWorkloads(a: String, b: String) -> WorkloadComparison? {
        let runs = TuningLab.shared.workloads
        guard let left = runs.first(where: { $0.id == a }), let right = runs.first(where: { $0.id == b }) else { return nil }
        return left.started <= right.started ? WorkloadComparison.make(left, right) : WorkloadComparison.make(right, left)
    }

    @MainActor static func compare(_ scope: MachineScope, a: String, b: String) -> LabComparison? {
        let runs = TuningLab.shared.runs(scope)
        guard let left = runs.first(where: { $0.id == a }), let right = runs.first(where: { $0.id == b }) else { return nil }
        return LabMath.compare(left, right)
    }
}

// MARK: Shown from the background service

extension TuningLab: MirroredStore {
    struct Mirror: Codable {
        var runs: [LabRun]
        var progress: Progress?
        var problem: String?
        /// Missing from a service older than workload tests.
        var workloads: [WorkloadRun]?
    }

    func mirror(since: Double?) -> Mirror { Mirror(runs: runs, progress: progress, problem: problem, workloads: workloads) }

    func adopt(_ mirror: Mirror) -> Double? {
        if runs != mirror.runs { runs = mirror.runs }
        if let theirs = mirror.workloads, workloads != theirs { workloads = theirs }
        if progress != mirror.progress { progress = mirror.progress }
        if problem != mirror.problem { problem = mirror.problem }
        return nil
    }
}
