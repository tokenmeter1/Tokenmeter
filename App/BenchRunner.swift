import Foundation
#if canImport(Combine)
import Combine
#endif

/// Standard runs: waits for a quiet machine, fits the prompts to the model's tokenizer, warms up, holds a steady load,
/// then runs the recipe's steps with as many repeats as they need, keeps every run in `bench-runs.json` and signs it.
/// The requests go through the Tuning Lab's ledger, so they stay out of Usage, Gizmo and the request log.
@MainActor
final class BenchLab: ObservableObject {
    static let shared = BenchLab()
    /// Runs kept before the oldest go; enough that "until you delete them" holds in practice.
    static let limit = 500

    struct Progress: Codable, Equatable {
        var server: String
        var engine: String
        var model: String
        var recipe: String
        var step: String
        var done: Int
        var total: Int
        var started: Date
        /// "waiting" while Start When Quiet waits, then "fitting", "warming", "steady", "running".
        var phase: String
        /// The checks as they stand now, and when waiting gives up.
        var checks: [BenchCheck]
        var waitUntil: Date?
        var anyway: Bool
        var overNetwork: Bool
    }

    @Published private(set) var runs: [BenchRun] = []
    @Published private(set) var progress: Progress?
    /// Why the last run didn't start or stopped, until the next one.
    @Published private(set) var problem: String?
    private var task: Task<Void, Never>?
    /// The mesh member that started the run going now, when not this machine (`BenchMesh`).
    private var startedFrom: String?

    private static var url: URL { AppPaths.support.appendingPathComponent("bench-runs.json") }

    private init() {
        if let data = try? Data(contentsOf: Self.url), let saved = try? JSONDecoder().decode([BenchRun].self, from: data) {
            runs = saved.sorted { $0.started < $1.started }
        }
    }

    // MARK: Starting and stopping

    /// Starts a standard run of `recipe` against the server `place` (an id from GET /bench). With `anyway` it starts
    /// at once and the result is Unofficial; without, it waits up to `BenchGate.waitSeconds` for the machine to go
    /// quiet. Answers why it can't start, or nil.
    func start(server place: String, recipe id: String, anyway: Bool, note: String, ranFrom: String? = nil) -> String? {
        if ServiceLink.isClient {
            return ServiceMirror.change("POST", "/bench/run", json: ["server": place, "recipe": id, "anyway": anyway, "note": note], refresh: ["bench"])
        }
        guard task == nil else { return "A standard run is already going." }
        guard TuningLab.shared.progress == nil else { return "The Tuning Lab is running a test; start this when it's done." }
        guard let recipe = BenchRecipe.named(id) else { return "There's no recipe called \(id). Known: " + BenchRecipe.all.map(\.id).joined(separator: ", ") + "." }
        guard let server = TuningLab.shared.choices.first(where: { $0.placeKey == place }) else { return "That server isn't up." }
        let note = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
        problem = nil
        let total = 2 + recipe.warmUps + 1 + recipe.steps.filter { $0.test != .warm }.count * recipe.repeats
        progress = Progress(server: UsageStore.serverKey(host: server.host, port: server.port), engine: server.engine, model: server.model,
                            recipe: recipe.id, step: anyway ? "Starting" : "Waiting for the machine to go quiet", done: 0, total: total,
                            started: Date(), phase: anyway ? "fitting" : "waiting", checks: [], waitUntil: anyway ? nil : Date().addingTimeInterval(BenchGate.waitSeconds),
                            anyway: anyway, overNetwork: !TuningLab.isLocal(server.host))
        let key = DoctorNarrator.apiKey(for: server)
        startedFrom = ranFrom
        task = Task { [weak self] in await self?.run(server, key: key, recipe: recipe, anyway: anyway, note: note) }
        return nil
    }

    func cancel() {
        if ServiceLink.isClient {
            ServiceMirror.change("POST", "/bench/cancel", refresh: ["bench"])
            return
        }
        task?.cancel()
    }

    func remove(_ id: String) {
        if ServiceLink.isClient {
            ServiceMirror.change("DELETE", "/bench/run?id=" + (id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id), refresh: ["bench"])
            return
        }
        runs.removeAll { $0.id == id }
        save()
    }

    /// A note on a run kept here (what you changed, why it's interesting). Notes stay on this machine.
    func setNote(_ id: String, _ note: String) {
        if ServiceLink.isClient {
            ServiceMirror.change("POST", "/bench/note", json: ["id": id, "note": note], refresh: ["bench"])
            return
        }
        guard let index = runs.firstIndex(where: { $0.id == id }) else { return }
        let text = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
        runs[index].note = text.isEmpty ? nil : text
        save()
    }

    private func save() {
        guard !ServiceLink.isClient else { return }
        guard let data = try? JSONEncoder().encode(runs) else { return }
        try? data.write(to: Self.url, options: .atomic)
    }

    // MARK: The run

    /// The machine the engine runs on, as it is now (nil: it can't be read).
    private static func machine(of server: ServerSnapshot) -> MachineStats? {
        if TuningLab.isLocal(server.host) { return MachineMonitor.shared.current }
        return TuningLab.peer(of: server)?.report?.machine
    }

    private func checksNow(_ server: ServerSnapshot) -> [BenchCheck] {
        let fresh = TuningLab.shared.choices.first { $0.placeKey == server.placeKey } ?? server
        let yours = TuningLab.shared.yoursSince(fresh, Date().addingTimeInterval(-BenchGate.idleSeconds))
        return BenchGate.checks(Self.machine(of: fresh), server: fresh, yours: yours)
    }

    private func run(_ server: ServerSnapshot, key: String, recipe: BenchRecipe, anyway: Bool, note: String) async {
        let lab = TuningLab.shared
        let place = UsageStore.serverKey(host: server.host, port: server.port)
        let url = server.apiURL + "/chat/completions"
        let model = server.model
        let stopFields = BenchStop.fields(engine: server.engine)
        var extra: [String: Any] = stopFields
        extra["top_p"] = recipe.topP
        let runTag = String(UUID().uuidString.prefix(8))
        var counter = 0
        func tag() -> String { counter += 1; return "\(runTag)-\(counter)" }
        func finish(_ problem: String?) {
            progress = nil
            self.problem = problem
            task = nil
        }
        func send(words: Int, output: Int, extraFields: [String: Any]? = nil) async -> LabSample {
            await lab.send(server: place, url: url, key: key,
                           body: LabPrompt.body(model: model, text: LabPrompt.text(words: words, tag: tag()), maxTokens: output, extra: extraFields ?? extra),
                           prompt: Int(Double(words) * 1.3), output: output)
        }

        // 1. A quiet machine.
        var gate = checksNow(server)
        progress?.checks = gate
        if !anyway {
            let until = Date().addingTimeInterval(BenchGate.waitSeconds)
            while !gate.allSatisfy(\.ok) {
                if Task.isCancelled { return finish("Stopped while waiting for the machine to go quiet; nothing was run.") }
                if Date() >= until {
                    let failing = gate.filter { !$0.ok }.map { $0.title + ($0.detail.map { " (\($0))" } ?? "") }
                    return finish("The machine didn't go quiet in \(Int(BenchGate.waitSeconds / 60)) minutes, so nothing was run. Still failing: "
                        + failing.joined(separator: "; ") + ". Use Run Anyway for an Unofficial result.")
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                gate = checksNow(server)
                progress?.checks = gate
            }
        }
        let started = Date()
        progress?.started = started
        progress?.waitUntil = nil

        // 2. The setup, with the weights file's fingerprint when it is on this machine.
        progress?.phase = "fitting"
        progress?.step = "Reading the setup"
        var weightsHash: String?
        if TuningLab.isLocal(server.host), let found = await BenchWeights.locate(server, key: key) {
            weightsHash = await Task.detached(priority: .utility) { BenchWeights.fingerprint(BenchWeights.files(at: found)) }.value
        }
        let settings = LabSettings.effective(read: LabSettings.read(server), stated: nil, earlier: [])
        let fingerprint = BenchFingerprint.make(machine: Self.machine(of: server), server: server, settings: settings, weightsHash: weightsHash)
        let before = TuningLab.samples(for: server)
        let idle = LabMath.idleWatts(before.samples, before: started)
        var collected = before.samples.filter { $0.time >= started }
        func gather() {
            let newest = collected.last?.time ?? started
            collected += TuningLab.samples(for: server).samples.filter { $0.time > newest }
        }

        // A sized step (Long Context's 32K, 128K) whose prompt and answer won't fit the server's context is skipped,
        // and says so. Core's steps are never skipped: a server that can't take them can't give a core result.
        let context = server.usableContext ?? server.contextTokens
        func fits(_ step: BenchStep) -> Bool { step.name == nil || (context.map { step.prompt + step.output + 16 <= $0 } ?? true) }
        var saturated: String?
        var results: [LabResult] = []
        var shortAnswers: [String: Int] = [:]
        var middle: [String: [Double]] = [:]
        var sizes: [BenchSize] = []
        func keep(stopped: String?) {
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
                if results[index].figures.isEmpty, !results[index].skipped {
                    results[index].problem = samples.compactMap(\.error).first ?? "No figures."
                }
                for (figure, quartiles) in BenchMath.middle(results[index].test, samples) { middle[results[index].slot + "." + figure] = quartiles }
            }
            var during = LabMath.during(collected.filter { $0.time >= started && $0.time <= finished })
            let yours = lab.yoursSince(server, started)
            if yours > 0 { during.append("\(yours) of your own request\(yours == 1 ? "" : "s") reached the server during the run.") }
            var run = BenchRun(recipe: recipe.id, recipeHash: recipe.hash, started: started, finished: finished, server: place,
                               engine: server.engine, model: model, ranFrom: startedFrom, overNetwork: !TuningLab.isLocal(server.host),
                               fingerprint: fingerprint, sizes: sizes, stop: BenchStop.mode(engine: server.engine), gate: gate, during: during,
                               anyway: anyway, stopped: stopped, results: results, shortAnswers: shortAnswers, middle: middle, idleWatts: idle,
                               note: note.isEmpty ? nil : note, tokenmeter: StatusReport.appVersion, saturated: saturated)
            run = BenchFile.sign(run, seed: BenchKey.seed())
            runs.append(run)
            if runs.count > Self.limit { runs.removeFirst(runs.count - Self.limit) }
            save()
            MarkerStore.shared.add("Standard run: \(recipe.id)", server: place, at: started)
        }

        // 3. Fit the prompts to the model's tokenizer: two small one-token probes give the line, then each size is
        // checked and moved until the engine counts it within the recipe's tolerance.
        progress?.step = "Fitting prompts to the tokenizer"
        var probes: [BenchFit.Probe] = []
        for words in BenchFit.probeWords {
            if Task.isCancelled { return finish("Stopped before the end; nothing was saved.") }
            let sample = await send(words: words, output: 1, extraFields: ["top_p": recipe.topP])
            if let error = sample.error, sample.prompt == 0 {
                return finish("The first request failed, so the run stopped. " + error)
            }
            if sample.prompt > 0 { probes.append(BenchFit.Probe(words: words, tokens: sample.prompt)) }
        }
        progress?.done += 1
        let line = BenchFit.line(probes)
        var wordsFor: [Int: Int] = [:]
        for target in Set(recipe.steps.filter(fits).map(\.prompt)).sorted() {
            guard let line else {
                // The engine doesn't report prompt tokens: the Lab's guess, and the run can't be standard.
                wordsFor[target] = Int(Double(target) / 1.2)
                sizes.append(BenchSize(asked: target, words: Int(Double(target) / 1.2), counted: nil, fits: false))
                continue
            }
            var words = line.words(for: target)
            var counted: Int?
            for _ in 0..<3 {
                if Task.isCancelled { return finish("Stopped before the end; nothing was saved.") }
                let sample = await send(words: words, output: 1, extraFields: ["top_p": recipe.topP])
                guard sample.prompt > 0 else { break }
                counted = sample.prompt
                if BenchFit.within(sample.prompt, of: target, tolerance: recipe.promptTolerance) { break }
                words = BenchFit.corrected(line, words: words, counted: sample.prompt, target: target)
            }
            wordsFor[target] = words
            sizes.append(BenchSize(asked: target, words: words, counted: counted,
                                   fits: counted.map { BenchFit.within($0, of: target, tolerance: recipe.promptTolerance) } ?? false))
        }
        progress?.done += 1

        // 4. Warm-up and steady load, not counted.
        progress?.phase = "warming"
        let shortWords = wordsFor.keys.min().flatMap { wordsFor[$0] } ?? 160
        for index in 0..<recipe.warmUps {
            if Task.isCancelled { return finish("Stopped before the end; nothing was saved.") }
            progress?.step = "Warming up, \(index + 1) of \(recipe.warmUps)"
            let warm = await send(words: shortWords, output: 16)
            if let error = warm.error { return finish("The warm-up request failed, so the run stopped. " + error) }
            progress?.done += 1
        }
        let steady = ProcessInfo.processInfo.environment["TOKENMETER_BENCH_STEADY"].flatMap(Double.init) ?? Double(recipe.steadySeconds)
        if steady > 0 {
            progress?.phase = "steady"
            let until = Date().addingTimeInterval(steady)
            while Date() < until {
                if Task.isCancelled { return finish("Stopped before the end; nothing was saved.") }
                progress?.step = "Steady load, \(Int(until.timeIntervalSinceNow.rounded()))s left"
                _ = await send(words: shortWords, output: 128)
            }
        }
        progress?.done += 1

        // 5. The steps, each repeated until its figures agree (or the most repeats the recipe allows).
        progress?.phase = "running"
        let warmStep = recipe.steps.first { $0.test == .warm }
        for step in recipe.steps where step.test != .warm {
            if saturated != nil { break }
            guard fits(step) else {
                results.append(LabResult(test: step.test, count: step.test == .atOnce ? step.together : nil, samples: [], figures: [], failures: 0,
                                         problem: "\(BenchRun.skippedPrefix) \(step.prompt.formatted())-token prompt is larger than this server's "
                                             + "\((context ?? 0).formatted())-token context.", name: step.name, label: step.label))
                progress?.done += recipe.repeats
                continue
            }
            var samples: [LabSample] = []
            var warmSamples: [LabSample] = []
            var index = 0
            func settled() -> Bool {
                index >= recipe.repeats && BenchMath.settled(step.test, samples, spread: recipe.spread)
                    && (warmStep == nil || step.test != .cold || BenchMath.settled(.warm, warmSamples, spread: recipe.spread))
            }
            while !settled() && index < recipe.mostRepeats {
                if Task.isCancelled {
                    if !samples.isEmpty {
                        results.append(LabResult(test: step.test, count: step.count, samples: samples, figures: [], failures: 0,
                                                 name: step.name, label: step.label))
                    }
                    keep(stopped: "Stopped part way, during \(step.title).")
                    return finish("Stopped part way; what ran was kept as Unofficial.")
                }
                index += 1
                if index > recipe.repeats, progress != nil { progress?.total += 1 }
                progress?.step = "\(step.title), \(index) of \(max(recipe.repeats, index))"
                let words = wordsFor[step.prompt] ?? Int(Double(step.prompt) / 1.2)
                var sample: LabSample
                switch step.test {
                case .atOnce:
                    let at = Date()
                    let count = step.together
                    let each = await withTaskGroup(of: LabSample.self) { group in
                        for _ in 0..<count {
                            let body = LabPrompt.body(model: model, text: LabPrompt.text(words: words, tag: tag()), maxTokens: step.output, extra: extra)
                            group.addTask { await lab.send(server: place, url: url, key: key, body: body, prompt: step.prompt, output: step.output) }
                        }
                        var found: [LabSample] = []
                        for await sample in group { found.append(sample) }
                        return found
                    }
                    let held = each.map { sample -> LabSample in
                        var sample = sample
                        if !BenchStop.counts(sample, asked: step.output, share: recipe.answerShare), !sample.failed {
                            sample.error = "Short answer: wrote \(sample.output) of \(step.output) tokens."
                        }
                        return sample
                    }
                    let short = held.filter { $0.error?.hasPrefix("Short answer") == true }.count
                    if short > 0 { shortAnswers[step.slot, default: 0] += short }
                    sample = LabMath.together(held, start: at)
                case .cold:
                    let text = LabPrompt.text(words: words, tag: tag())
                    sample = await lab.send(server: place, url: url, key: key,
                                            body: LabPrompt.body(model: model, text: text, maxTokens: step.output, extra: extra),
                                            prompt: step.prompt, output: step.output)
                    if let warmStep {
                        progress?.done += 1
                        var warm = await lab.send(server: place, url: url, key: key,
                                                  body: LabPrompt.body(model: model, text: text, maxTokens: warmStep.output, extra: extra),
                                                  prompt: warmStep.prompt, output: warmStep.output)
                        if !BenchStop.counts(warm, asked: warmStep.output, share: recipe.answerShare), !warm.failed {
                            warm.error = "Short answer: wrote \(warm.output) of \(warmStep.output) tokens."
                            shortAnswers[warmStep.slot, default: 0] += 1
                        }
                        warmSamples.append(warm)
                    }
                default:
                    sample = await send(words: words, output: step.output)
                }
                if step.test != .atOnce, !BenchStop.counts(sample, asked: step.output, share: recipe.answerShare), !sample.failed {
                    sample.error = "Short answer: wrote \(sample.output) of \(step.output) tokens."
                    shortAnswers[step.slot, default: 0] += 1
                }
                samples.append(sample)
                progress?.done += 1
                gather()
            }
            results.append(LabResult(test: step.test, count: step.test == .atOnce ? step.together : nil, samples: samples, figures: [], failures: 0,
                                     name: step.name, label: step.label))
            if step.test == .cold, !warmSamples.isEmpty { results.append(LabResult(test: .warm, samples: warmSamples, figures: [], failures: 0)) }
            // A saturation recipe stops once more at once no longer pays (figures from the samples so far, no power).
            if let share = recipe.saturate {
                let sofar = results.map { result -> LabResult in
                    var result = result
                    result.figures = LabMath.figures(result.test, result.samples)
                    return result
                }
                if let sentence = BenchMath.saturated(sofar, share: share) {
                    saturated = sentence
                    let left = recipe.steps.drop { $0.slot != step.slot }.dropFirst().count
                    progress?.total -= left * recipe.repeats
                }
            }
        }

        // The last power readings arrive a refresh (or, from another machine, a poll) after the last request.
        try? await Task.sleep(nanoseconds: UInt64((TuningLab.isLocal(server.host) ? 2.5 : 6) * 1_000_000_000))
        keep(stopped: nil)
        let kept = runs.last
        finish(kept?.official == false ? "Kept as Unofficial: " + (kept?.unofficialBecause.joined(separator: " ") ?? "") : nil)
    }
}

// MARK: - What the pages and the command line read

/// GET /bench: the recipes, the servers a run can go against, the runs kept here (without their samples), the run
/// going now and this installation's public key.
struct BenchState: Codable, Equatable {
    struct Recipe: Codable, Equatable {
        var id: String
        var title: String
        var purpose: String
        var hash: String
        var label: String
        var minutes: String
        var steps: [BenchStep]
    }

    /// Why each run that isn't stamped isn't, by run id.
    var unofficial: [String: [String]]? = nil
    /// The other machines of the mesh and their standard runs (`BenchMesh`), for GET /bench only.
    var elsewhere: [BenchMesh.Remote]? = nil
    /// Models anyone can run, so results from different machines compare exactly (docs/wiki/Features.md).
    var references: [String]? = BenchRecipe.references

    struct Choice: Codable, Equatable {
        var id: String
        var title: String
        var engine: String
        var model: String
        var machine: String?
        /// "enforced" or "asked".
        var stop: String
        var overNetwork: Bool
    }

    var recipes: [Recipe]
    var servers: [Choice]
    var runs: [BenchRun]
    var progress: BenchLab.Progress?
    var problem: String?
    var publicKey: String
}

enum BenchSource {
    @MainActor static func state() -> BenchState {
        let bench = BenchLab.shared
        let recipes = BenchRecipe.all.map {
            BenchState.Recipe(id: $0.id, title: $0.title, purpose: $0.purpose, hash: $0.hash, label: $0.label, minutes: $0.minutes, steps: $0.steps)
        }
        let servers = TuningLab.shared.choices.map { server in
            BenchState.Choice(id: server.placeKey, title: "\(server.model) · \(server.engine)" + (server.machineName.map { " · on \($0)" } ?? ""),
                              engine: server.engine, model: server.model, machine: server.machineName,
                              stop: BenchStop.mode(engine: server.engine), overNetwork: !TuningLab.isLocal(server.host))
        }
        let runs = bench.runs.reversed().map { run -> BenchRun in
            var run = run
            for index in run.results.indices { run.results[index].samples = [] }
            return run
        }
        var state = BenchState(recipes: recipes, servers: servers, runs: runs, progress: bench.progress, problem: bench.problem,
                               publicKey: BenchKey.publicKey)
        state.unofficial = Dictionary(uniqueKeysWithValues: runs.filter { !$0.official }.map { ($0.id, $0.unofficialBecause) })
        return state
    }

    /// One run kept here, every sample with it, and whether its signature holds.
    struct Detail: Codable, Equatable {
        var run: BenchRun
        var signature: String
        var official: Bool
        var unofficialBecause: [String]
    }

    @MainActor static func detail(_ id: String) -> Detail? {
        guard let run = BenchLab.shared.runs.first(where: { $0.id == id }) else { return nil }
        return Detail(run: run, signature: BenchFile.check(BenchFile.exported(run)), official: run.official, unofficialBecause: run.unofficialBecause)
    }

    @MainActor static func compare(_ a: String, _ b: String) -> BenchComparison? {
        // A run of another machine of the mesh compares too (its figures; its samples stay there).
        let runs = BenchLab.shared.runs + BenchMesh.shared.remotes.flatMap { $0.state?.runs ?? [] }
        guard let left = runs.first(where: { $0.id == a }), let right = runs.first(where: { $0.id == b }) else { return nil }
        return BenchComparison.make(left, right)
    }
}

// MARK: The Mac app

/// The Mac app shows the service's standard runs (`GET /mirror/bench`): the runs without their samples, which only
/// the review, the result file and the signature need, and those are asked of the service when a run is opened.
extension BenchLab: MirroredStore {
    struct Mirror: Codable {
        var runs: [BenchRun]
        var progress: Progress?
        var problem: String?
    }

    func mirror(since: Double?) -> Mirror {
        Mirror(runs: runs.map { run in
            var run = run
            for index in run.results.indices { run.results[index].samples = [] }
            return run
        }, progress: progress, problem: problem)
    }

    func adopt(_ mirror: Mirror) -> Double? {
        if runs != mirror.runs { runs = mirror.runs }
        if progress != mirror.progress { progress = mirror.progress }
        if problem != mirror.problem { problem = mirror.problem }
        return nil
    }

    /// One run with every sample and whether its signature holds: asked of the service when the app is its window,
    /// else made here. Off the main thread, since the service is asked over the loopback.
    nonisolated static func detail(_ id: String) async -> BenchSource.Detail? {
        if ServiceLink.isClient {
            let path = "/bench/run?id=" + (id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id)
            let answer = await Task.detached { ServiceLink.request("GET", path, timeout: 10) }.value
            guard let answer, answer.code == 200 else { return nil }
            return try? StatusReport.decoder.decode(BenchSource.Detail.self, from: answer.body)
        }
        return await MainActor.run { BenchSource.detail(id) }
    }

    /// The run's signed `.tmbench` file, the same bytes as `GET /bench/file`.
    nonisolated static func file(_ id: String) async -> Data? {
        if ServiceLink.isClient {
            let path = "/bench/file?id=" + (id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id)
            let answer = await Task.detached { ServiceLink.request("GET", path, timeout: 10) }.value
            guard let answer, answer.code == 200 else { return nil }
            return answer.body
        }
        return await MainActor.run { BenchLab.shared.runs.first { $0.id == id }.map(BenchFile.file) }
    }
}
