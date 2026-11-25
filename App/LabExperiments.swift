import Foundation

// MARK: - What the server is set to

/// One setting of a server at the time of a run: read from the server ("read"), or said by you when Tokenmeter
/// can't read it ("stated"). Stated settings carry forward from run to run on the same server until you say
/// otherwise.
struct LabSetting: Codable, Equatable {
    var key: String
    var title: String
    var value: String
    /// "read" or "stated".
    var source: String
}

/// One setting that differs between two runs.
struct LabChange: Codable, Equatable {
    var key: String
    var title: String
    var before: String?
    var after: String?
    var source: String

    var sentence: String {
        switch (before, after) {
        case let (before?, after?): return "\(title) \(before) → \(after)"
        case let (nil, after?): return "\(title) set to \(after)"
        case let (before?, nil): return "\(title) no longer known (was \(before))"
        default: return title
        }
    }
}

/// The settings experiments vary: what the lab reads where the engine says, and what you can name when it doesn't.
enum LabSettings {
    /// Settings you can state, in the order the page lists them.
    static let stated: [(key: String, title: String)] = [
        ("context", "Context Size"), ("quantization", "Quantization"), ("slots", "Parallel Slots"), ("batch", "Batch Size"),
        ("kvCache", "KV Cache Type"), ("flashAttention", "Flash Attention"), ("draft", "Draft Model"), ("promptCache", "Prompt Cache"),
        ("other", "Something Else"),
    ]

    static func title(_ key: String) -> String {
        stated.first { $0.key == key }?.title ?? read.first { $0.key == key }?.title ?? key
    }

    /// The settings read from a server, by key, with the engine figures that name a setting.
    private static let read: [(key: String, title: String)] = [
        ("model", "Model"), ("context", "Context Size"), ("slots", "Parallel Slots"), ("draft", "Draft Model"),
        ("version", "Engine Version"), ("memory", "Memory Budget"), ("quantization", "Quantization"), ("parameters", "Parameters"),
        ("backend", "Backend"), ("device", "Device"), ("profile", "Profile"), ("kvCapacity", "KV Capacity"),
    ]
    private static let figures: [String: String] = [
        "Quantization": "quantization", "Parameters": "parameters", "Backend": "backend", "Device": "device", "Profile": "profile",
        "KV Capacity": "kvCapacity",
    ]

    /// What can be read of a server's setup now.
    static func read(_ server: ServerSnapshot) -> [LabSetting] {
        var found: [LabSetting] = []
        func add(_ key: String, _ value: String?) {
            guard let value, !value.isEmpty, !found.contains(where: { $0.key == key }) else { return }
            found.append(LabSetting(key: key, title: title(key), value: value, source: "read"))
        }
        add("model", server.model)
        add("context", (server.usableContext ?? server.contextTokens).map { "\($0)" })
        add("slots", server.slots.map { "\($0)" })
        add("draft", server.drafter)
        add("version", server.version)
        add("memory", server.memoryBudgetGB.map { String(format: "%.1f GB", $0) })
        for figure in server.extras.figures {
            if let key = figures[figure.id] { add(key, figure.value + (figure.unit.map { " \($0)" } ?? "")) }
        }
        return found
    }

    /// The settings a new run has: what is read now, then what you stated on earlier runs of the same server
    /// (latest first) for anything not read, then what you state now.
    static func effective(read: [LabSetting], stated: LabSetting?, earlier: [LabRun]) -> [LabSetting] {
        var settings = read
        func has(_ key: String) -> Bool { settings.contains { $0.key == key } }
        if let stated, stated.key != "other" || !stated.value.isEmpty {
            settings.removeAll { $0.key == stated.key && $0.source == "stated" }
            if !has(stated.key) { settings.append(stated) }
        }
        for run in earlier.sorted(by: { $0.started > $1.started }) {
            for setting in run.settings ?? [] where setting.source == "stated" && setting.key != "other" && !has(setting.key) {
                settings.append(setting)
            }
        }
        return settings
    }

    /// What differs from one run's settings to the next. "Something else" always counts as a change.
    static func changes(from before: [LabSetting], to after: [LabSetting]) -> [LabChange] {
        var found: [LabChange] = []
        var keys = before.map(\.key)
        for key in after.map(\.key) where !keys.contains(key) { keys.append(key) }
        for key in keys {
            let old = before.first { $0.key == key }, new = after.first { $0.key == key }
            if key == "other" {
                if let new { found.append(LabChange(key: key, title: new.title, before: nil, after: new.value, source: "stated")) }
                continue
            }
            guard old?.value != new?.value else { continue }
            // A stated setting that was never stated before is a change only when it names a value.
            found.append(LabChange(key: key, title: (new ?? old)?.title ?? title(key), before: old?.value, after: new?.value,
                                   source: new?.source ?? old?.source ?? "read"))
        }
        return found
    }

    /// The settings to put back to return to `run`'s, against what the server is set to now: each with the value
    /// to set and the value now. Nil `now` for a setting Tokenmeter can't read now.
    static func recipe(back run: LabRun, now: [LabSetting]) -> [LabChange] {
        let target = (run.settings ?? []).filter { $0.key != "other" }
        return target.compactMap { setting in
            let current = now.first { $0.key == setting.key }
            guard current?.value != setting.value else { return nil }
            return LabChange(key: setting.key, title: setting.title, before: current?.value, after: setting.value, source: setting.source)
        }
    }
}

// MARK: - What to try next

/// A next experiment the lab proposes from a run's figures: one setting, why, and what that setting is called
/// in the server's engine where Tokenmeter knows it.
struct LabSuggestion: Codable, Equatable {
    var setting: String
    var title: String
    var why: String
    /// The setting in the engine's own terms ("--parallel", "OLLAMA_NUM_PARALLEL"), when known.
    var term: String?
}

enum LabAdvice {
    /// The setting's name in an engine, where it is well known.
    static func term(_ setting: String, engine: String) -> String? {
        let terms: [String: [String: String]] = [
            "llama.cpp": ["context": "--ctx-size (-c)", "slots": "--parallel (-np)", "batch": "--batch-size / --ubatch-size",
                          "kvCache": "--cache-type-k / --cache-type-v", "flashAttention": "--flash-attn (-fa)",
                          "draft": "--model-draft (-md)", "promptCache": "--cache-reuse"],
            "vLLM": ["context": "--max-model-len", "slots": "--max-num-seqs", "batch": "--max-num-batched-tokens",
                     "kvCache": "--kv-cache-dtype", "draft": "--speculative-config", "promptCache": "--enable-prefix-caching"],
            "Ollama": ["context": "OLLAMA_CONTEXT_LENGTH or num_ctx", "slots": "OLLAMA_NUM_PARALLEL", "kvCache": "OLLAMA_KV_CACHE_TYPE",
                       "flashAttention": "OLLAMA_FLASH_ATTENTION", "quantization": "a different model tag (such as :q4_K_M)"],
            "LM Studio": ["context": "Context Length (model load settings)", "flashAttention": "Flash Attention (model load settings)",
                          "kvCache": "K/V Cache Quantization (model load settings)", "draft": "Speculative Decoding (draft model)"],
        ]
        let key = engine.lowercased().hasPrefix("vllm") ? "vLLM" : engine
        return terms[key]?[setting]
    }

    /// Proposals from a run's figures, the server's settings and the sizes of its logged requests, strongest first.
    /// Each names one setting, so the next run changes one thing.
    static func suggestions(_ run: LabRun, settings: [LabSetting], traffic: [LoggedRequest]) -> [LabSuggestion] {
        func figure(_ test: LabTest, _ key: String) -> Double? {
            run.results.first { $0.test == test }?.figures.first { $0.key == key }?.median
        }
        func value(_ key: String) -> String? { settings.first { $0.key == key }?.value }
        var found: [LabSuggestion] = []
        func add(_ setting: String, _ title: String, _ why: String) {
            guard !found.contains(where: { $0.setting == setting }) else { return }
            found.append(LabSuggestion(setting: setting, title: title, why: why, term: term(setting, engine: run.engine)))
        }
        if !run.noisy.isEmpty {
            found.append(LabSuggestion(setting: "none", title: "Run it again on a quiet machine",
                                       why: "This run may be off: " + run.noisy.joined(separator: " ") + " Compare against a clean run before changing anything.",
                                       term: nil))
        }
        if let cached = figure(.warm, "cached"), cached < 50 {
            add("promptCache", "Turn on prompt caching",
                "The same long prompt sent twice in a row had only \(Int(cached.rounded()))% cached the second time, so every agent turn reads its whole history again.")
        }
        let single = figure(.reply, "writeSpeed")
        // The at-once tests, fewest requests first.
        let together = run.results.filter { $0.test == .atOnce }.sorted { $0.together < $1.together }
            .compactMap { result in result.figures.first { $0.key == "throughput" }.map { (count: result.together, speed: $0.median) } }
        if let first = together.first, let single, first.speed < single * 1.1 {
            let more = together.dropFirst().map { "\($0.count) \(Int($0.speed.rounded()))" }
            add("slots", "Try fewer parallel slots",
                "\(first.count) requests at once wrote \(Int(first.speed.rounded())) tok/s in all against \(Int(single.rounded())) for one alone"
                + (more.isEmpty ? "" : ", and " + more.joined(separator: ", "))
                + ". Running together gains nothing here, and each slot holds its own context in memory.")
        } else if let first = together.first, let single, first.speed > single * 1.5, value("slots") == "1" {
            add("slots", "Try more parallel slots",
                "\(first.count) requests at once wrote \(Int(first.speed.rounded())) tok/s in all against \(Int(single.rounded())) for one, with one slot set. If your agents send requests together, more slots should help.")
        }
        if let context = value("context").flatMap(Int.init), traffic.count >= LabShape.minimumRequests {
            let prompts = traffic.map { Double($0.prompt) / Double(max(1, $0.requests)) }
            if let longest = Stats.percentile(prompts, 0.99), Double(context) > longest * 4, context > 16_384 {
                let suggested = max(16_384, Int((longest * 2 / 4096).rounded(.up)) * 4096)
                add("context", "Try a smaller context",
                    "The context is \(context.formatted()) tokens, but 99% of this server's logged requests used under \(Int(longest).formatted()). "
                    + "A context near \(suggested.formatted()) frees memory for the cache or a second slot.")
            }
        }
        if let read = figure(.cold, "readSpeed"), let write = single, read < write * 4 {
            add("flashAttention", "Try flash attention",
                "Long prompts are read at \(Int(read.rounded())) tok/s, under four times the writing speed (\(Int(write.rounded())) tok/s). Reading is usually far faster; flash attention, where the engine has it, speeds long prompts most.")
        }
        if value("draft") == nil, let write = single, write < 30 {
            add("draft", "Try a draft model",
                "Answers are written at \(Int(write.rounded())) tok/s. A small draft model of the same family (speculative decoding) can raise that where the engine supports it.")
        }
        if run.noisy.contains(where: { $0.contains("Memory") || $0.contains("memory") }) {
            add("quantization", "Try a smaller quantization or context",
                "Memory pressure rose during the run. A smaller quantization, or a smaller context, leaves the system room. The lab won't tell you whether the answers get worse.")
        }
        return found
    }
}

extension LabAdvice {
    /// The setting a Doctor finding can be tested against in the lab, by the finding's kind. Nil where an
    /// experiment can't tell (heat, other programs: those are the machine, not the server's settings).
    static func setting(for kind: String) -> String? {
        let settings: [String: String] = [
            "memory": "quantization", "gpuMemory": "quantization", "queue": "slots", "context": "context",
            "draft": "draft", "cache": "promptCache", "prompts": "promptCache", "slower": "other", "batchChats": "slots",
        ]
        return settings[kind]
    }
}

// MARK: - Profiles

/// The best of a server's runs for one goal: the run, the figure it won on, and what to set to get back to it.
struct LabProfile: Codable, Equatable {
    /// "fastest", "throughput" or "quietest".
    var key: String
    var title: String
    var why: String
    var run: String
    var started: Date
    var settings: [LabSetting]
    /// What to change from the server's settings now to return to the run; empty when it is set that way now,
    /// nil when the run recorded no settings.
    var recipe: [LabChange]?
    /// Whether the run was marked noisy (only when no clean run had the figure).
    var noisy: Bool
}

enum LabProfiles {
    /// The share of the best writing speed that still counts as acceptable for the quietest profile.
    static let defaultShare = 0.8
    static let shareKey = "labQuietShare"
    /// Runs on a server needed before profiles mean anything.
    static let minimumRuns = 2

    static func share(_ stored: Double) -> Double {
        stored.isFinite && stored >= 0.5 && stored <= 1 ? stored : defaultShare
    }

    /// The share set in the lab (Mac: @AppStorage; Linux: `POST /lab/profiles`).
    static var storedShare: Double {
        share(Prefs.defaults.object(forKey: shareKey) == nil ? defaultShare : Prefs.defaults.double(forKey: shareKey))
    }

    /// The fastest response, the best throughput and the quietest acceptable run among one server's runs.
    /// Clean runs are preferred: a noisy run wins a profile only when no clean run has the figure.
    static func pick(_ runs: [LabRun], share: Double, now: [LabSetting]?) -> [LabProfile] {
        guard runs.count >= minimumRuns else { return [] }
        let share = self.share(share)
        func figure(_ run: LabRun, _ test: LabTest, _ key: String) -> Double? {
            run.results.first { $0.test == test }?.figures.first { $0.key == key }?.median
        }
        func candidates(_ has: (LabRun) -> Bool) -> [LabRun] {
            let clean = runs.filter { $0.noisy.isEmpty && has($0) }
            return clean.isEmpty ? runs.filter(has) : clean
        }
        func profile(_ key: String, _ title: String, _ run: LabRun, _ why: String) -> LabProfile {
            LabProfile(key: key, title: title, why: why, run: run.id, started: run.started, settings: run.settings ?? [],
                       recipe: run.settings == nil ? nil : now.map { LabSettings.recipe(back: run, now: $0) },
                       noisy: !run.noisy.isEmpty)
        }
        func number(_ value: Double, _ digits: Int = 0) -> String { String(format: "%.\(digits)f", value) }
        var found: [LabProfile] = []

        let fast = candidates { figure($0, .short, "firstToken") != nil }
        if let best = fast.min(by: { figure($0, .short, "firstToken")! < figure($1, .short, "firstToken")! }),
           let seconds = figure(best, .short, "firstToken") {
            found.append(profile("fastest", "Fastest Response", best,
                                 "The first token of a short chat came in \(seconds < 1 ? number(seconds * 1000) + " ms" : number(seconds, 2) + " s"), the quickest of \(fast.count) runs. For sitting and waiting on answers."))
        }

        // The at-once test with the most throughput, and how many requests it sent; the fewer on a tie.
        func together(_ run: LabRun) -> (Double, Int)? {
            run.results.filter { $0.test == .atOnce }.sorted { $0.together < $1.together }
                .compactMap { result in result.figures.first { $0.key == "throughput" }.map { ($0.median, result.together) } }
                .reduce(nil) { best, next in best.map { next.0 > $0.0 ? next : $0 } ?? next }
        }
        let busy = candidates { together($0) != nil }
        if let best = busy.max(by: { together($0)!.0 < together($1)!.0 }), let pair = together(best) {
            found.append(profile("throughput", "Best Throughput", best,
                                 "\(number(pair.0)) tok/s in all with \(pair.1) requests at once, the most of \(busy.count) runs. For agents that send requests together."))
        }

        let writing = candidates { figure($0, .reply, "writeSpeed") != nil }
        if let fastest = writing.compactMap({ figure($0, .reply, "writeSpeed") }).max() {
            let acceptable = writing.filter { figure($0, .reply, "writeSpeed")! >= fastest * share && figure($0, .reply, "watts") != nil }
            if let best = acceptable.min(by: { figure($0, .reply, "watts")! < figure($1, .reply, "watts")! }),
               let watts = figure(best, .reply, "watts"), let speed = figure(best, .reply, "writeSpeed") {
                found.append(profile("quietest", "Quietest Acceptable", best,
                                     "The machine drew \(number(watts)) W while writing, the least of the runs writing at least \(Int((share * 100).rounded()))% "
                                     + "of the fastest (\(number(speed)) of \(number(fastest)) tok/s). For long jobs, a laptop or a warm room."))
            }
        }
        return found
    }
}
