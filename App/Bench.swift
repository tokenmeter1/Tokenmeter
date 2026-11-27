import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Standard runs: a benchmark anyone can repeat on any installation, so two people's figures measure the same work.
// A run follows a fixed recipe (`BenchRecipe`), its prompts are fitted to the model's own tokenizer (`BenchFit`), its
// answers are held to their full length (`BenchStop`), and the setup it ran on goes with the result
// (`BenchFingerprint`), so a comparison can say first how alike the two setups were (`BenchMatch`).

// MARK: - The recipe

/// One test of a recipe: what is sent, how big, and how many at once.
struct BenchStep: Codable, Equatable {
    var test: LabTest
    /// Requests sent together, for the at-once test.
    var count: Int?
    /// Prompt tokens as the engine counts them (the chat template included), and tokens to write.
    var prompt: Int
    var output: Int
    /// The step's own name and title when its recipe runs the same test at more than one size ("cold-32k",
    /// "Reading 32K, Cold"); nil otherwise. Left out of the recipe's JSON when nil, so core-v2 keeps its hash.
    var name: String?
    var label: String?

    var together: Int { test == .atOnce ? max(2, count ?? 2) : 1 }
    /// The same name `LabResult.slot` gives, so a step and its result line up.
    var slot: String { name ?? (test == .atOnce ? "atOnce-\(together)" : test.rawValue) }
    var title: String { label ?? (test == .atOnce ? LabTest.atOnceTitle(together) : test.title) }

    private enum CodingKeys: String, CodingKey { case test, count, prompt, output, name, label }

    init(test: LabTest, count: Int? = nil, prompt: Int, output: Int, name: String? = nil, label: String? = nil) {
        self.test = test
        self.count = count
        self.prompt = prompt
        self.output = output
        self.name = name
        self.label = label
    }

    // `LabTest` alone, never the "two"/"four" names `LabResult` writes for older peers.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try container.decode(String.self, forKey: .test)
        guard let test = LabTest(rawValue: raw) else {
            throw DecodingError.dataCorruptedError(forKey: .test, in: container, debugDescription: "Unknown test \(raw)")
        }
        self.test = test
        count = try container.decodeIfPresent(Int.self, forKey: .count)
        prompt = try container.decode(Int.self, forKey: .prompt)
        output = try container.decode(Int.self, forKey: .output)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        label = try container.decodeIfPresent(String.self, forKey: .label)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(test.rawValue, forKey: .test)
        try container.encodeIfPresent(count, forKey: .count)
        try container.encode(prompt, forKey: .prompt)
        try container.encode(output, forKey: .output)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encodeIfPresent(label, forKey: .label)
    }
}

/// A fixed benchmark: every request, size, repeat and rule written down, so the same recipe means the same work on
/// anyone's machine. Its hash is taken over all of it: change one thing and it is another recipe.
struct BenchRecipe: Codable, Equatable {
    /// "core", and the version of it: "core-v2".
    var name: String
    var version: Int
    var title: String
    /// What it answers, in a sentence.
    var purpose: String
    var steps: [BenchStep]
    /// Timed repeats of each step, and the most it may take when the repeats disagree: more are run while the
    /// middle half of a step's main figure is wider than `spread` of its median.
    var repeats: Int
    var mostRepeats: Int
    var spread: Double
    /// Untimed requests before the first step, then seconds of steady load, so a cold and a hot machine start alike.
    var warmUps: Int
    var steadySeconds: Int
    /// Sampling: the same answer every time.
    var temperature: Double
    var topP: Double
    /// How close the prompt must come to its size (0.01: within 1%), and how much of the answer must be written for a
    /// request to count where the engine can't be told to ignore its stop token.
    var promptTolerance: Double
    var answerShare: Double
    /// The text: `LabPrompt`'s filler words (named, so a change to them is a new recipe) and the task after them.
    var filler: String
    var task: String
    /// For a saturation recipe: its at-once steps stop once total throughput rises by less than this share over the
    /// step before (0.05: 5%), since more at once only queues. Nil (and left out of the hash) for the others.
    var saturate: Double?

    var id: String { "\(name)-v\(version)" }

    /// The recipe as canonical JSON (sorted keys), what its hash is taken over.
    var canonical: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)) ?? Data()
    }

    /// SHA-256 of `canonical`, in hex, and the four characters shown beside the id ("core-v2 · a41f").
    var hash: String { MeshCrypto.hex(MeshCrypto.sha256(Array(canonical))) }
    var shortHash: String { String(hash.prefix(4)) }
    var label: String { "\(id) · \(shortHash)" }

    /// About how long a run takes on a typical machine, in minutes, for the page.
    var minutes: String {
        switch name {
        case "core": return "about 8 minutes"
        case "long": return "15 minutes or more"
        case "saturation": return "about 10 minutes"
        default: return ""
        }
    }

    /// Everyday chat feel: Standard Run v1's tests with the prompt held to exactly 8,192 tokens of the model's own
    /// counting, answers held to their full length, a warm-up and two minutes of steady load first.
    static let core = BenchRecipe(
        name: "core", version: 2, title: "Core",
        purpose: "Everyday chat feel: first token, reading a cold 8,192-token prompt, the same prompt cached, writing 512 tokens, two and four at once, energy.",
        steps: [
            BenchStep(test: .short, prompt: 200, output: 64),
            BenchStep(test: .cold, prompt: 8192, output: 16),
            BenchStep(test: .warm, prompt: 8192, output: 16),
            BenchStep(test: .reply, prompt: 200, output: 512),
            BenchStep(test: .atOnce, count: 2, prompt: 200, output: 256),
            BenchStep(test: .atOnce, count: 4, prompt: 200, output: 256),
        ],
        repeats: 5, mostRepeats: 15, spread: 0.10, warmUps: 1, steadySeconds: 120, temperature: 0, topP: 1,
        promptTolerance: 0.01, answerShare: 0.95, filler: LabPrompt.fillerName, task: LabPrompt.task)

    /// Long prompts: reading 8K, 32K and 128K tokens nothing has cached, and writing a long answer with 32K
    /// tokens already in front of it. A size larger than the server's context is skipped and says so.
    static let long = BenchRecipe(
        name: "long", version: 1, title: "Long Context",
        purpose: "Long prompts: reading 8K, 32K and 128K tokens cold, and writing 512 tokens with 32K already read. Sizes past the server's context are skipped.",
        steps: [
            BenchStep(test: .cold, prompt: 8192, output: 16, name: "cold-8k", label: "Reading 8K, Cold"),
            BenchStep(test: .cold, prompt: 32768, output: 16, name: "cold-32k", label: "Reading 32K, Cold"),
            BenchStep(test: .cold, prompt: 131072, output: 16, name: "cold-128k", label: "Reading 128K, Cold"),
            BenchStep(test: .reply, prompt: 32768, output: 512, name: "reply-32k", label: "Writing After 32K"),
        ],
        repeats: 3, mostRepeats: 6, spread: 0.10, warmUps: 1, steadySeconds: 60, temperature: 0, topP: 1,
        promptTolerance: 0.01, answerShare: 0.95, filler: LabPrompt.fillerName, task: LabPrompt.task)

    /// How many at once the server can take: one long reply, then 2, 4, 8, 16 and 32 at once, stopping when total
    /// throughput rises by less than 5% over the step before.
    static let saturation = BenchRecipe(
        name: "saturation", version: 1, title: "Saturation",
        purpose: "How many at once before it stops paying: one, then 2, 4, 8, 16 and 32 at once, stopping when total throughput rises less than 5%.",
        steps: [
            BenchStep(test: .reply, prompt: 200, output: 256),
            BenchStep(test: .atOnce, count: 2, prompt: 200, output: 256),
            BenchStep(test: .atOnce, count: 4, prompt: 200, output: 256),
            BenchStep(test: .atOnce, count: 8, prompt: 200, output: 256),
            BenchStep(test: .atOnce, count: 16, prompt: 200, output: 256),
            BenchStep(test: .atOnce, count: 32, prompt: 200, output: 256),
        ],
        repeats: 3, mostRepeats: 8, spread: 0.10, warmUps: 1, steadySeconds: 60, temperature: 0, topP: 1,
        promptTolerance: 0.01, answerShare: 0.95, filler: LabPrompt.fillerName, task: LabPrompt.task, saturate: 0.05)

    static let all: [BenchRecipe] = [core, long, saturation]

    /// Reference models: small, open, everywhere in the same quantization, so two people's results can match
    /// exactly (the same weights file) rather than only by name.
    static let references = [
        "Qwen3 8B, Q4_K_M (GGUF) or 4-bit (MLX)",
        "Llama 3.1 8B Instruct, Q4_K_M (GGUF) or 4-bit (MLX)",
        "Gemma 3 12B, Q4_K_M (GGUF) or 4-bit (MLX)",
    ]

    /// A recipe by its id ("core-v2"), the one this version of Tokenmeter ships.
    static func named(_ id: String) -> BenchRecipe? { all.first { $0.id == id } }
}

// MARK: - Fitting the prompt to the tokenizer

/// How many filler words make a prompt of exactly so many tokens on this model. Each tokenizer splits the same words
/// differently, so a prompt sized by a guess at tokens per word is a different job on each model. A couple of
/// one-token requests (`max_tokens: 1`, the prompt count read from the answer's usage) give the model's own count for
/// two sizes; the filler repeats the same words, so tokens grow in a straight line with them.
enum BenchFit {
    struct Probe: Codable, Equatable {
        var words: Int
        var tokens: Int
    }

    /// The fit for one model: tokens per filler word and the tokens around the filler (chat template, tag, task).
    struct Line: Codable, Equatable {
        var perWord: Double
        var overhead: Double

        func words(for tokens: Int) -> Int { max(0, Int(((Double(tokens) - overhead) / perWord).rounded())) }
        func tokens(for words: Int) -> Int { Int((overhead + perWord * Double(words)).rounded()) }
    }

    /// The probe sizes, in words: small enough to cost little, far enough apart to read the slope.
    static let probeWords = [300, 1500]

    /// The straight line through the probes (least squares), or nil when they can't give one.
    static func line(_ probes: [Probe]) -> Line? {
        let good = probes.filter { $0.tokens > 0 && $0.words >= 0 }
        guard good.count >= 2 else { return nil }
        let n = Double(good.count)
        let meanX = good.map { Double($0.words) }.reduce(0, +) / n
        let meanY = good.map { Double($0.tokens) }.reduce(0, +) / n
        let sxx = good.map { pow(Double($0.words) - meanX, 2) }.reduce(0, +)
        guard sxx > 0 else { return nil }
        let sxy = good.map { (Double($0.words) - meanX) * (Double($0.tokens) - meanY) }.reduce(0, +)
        let slope = sxy / sxx
        // Real tokenizers give between a quarter and four tokens a word on this filler; anything else is a bad probe.
        guard slope > 0.25, slope < 4 else { return nil }
        return Line(perWord: slope, overhead: meanY - slope * meanX)
    }

    /// Whether a counted prompt is close enough to the size asked for.
    static func within(_ counted: Int, of target: Int, tolerance: Double) -> Bool {
        guard target > 0 else { return counted == 0 }
        return abs(Double(counted - target)) <= max(1, Double(target) * tolerance)
    }

    /// The words to send next after a check came back `counted` for `words`: the line moved to pass through it.
    static func corrected(_ line: Line, words: Int, counted: Int, target: Int) -> Int {
        let moved = Line(perWord: line.perWord, overhead: Double(counted) - line.perWord * Double(words))
        return moved.words(for: target)
    }
}

/// What the fit found for one size: asked, the words sent, and what the engine counted.
struct BenchSize: Codable, Equatable {
    var asked: Int
    var words: Int
    var counted: Int?
    var fits: Bool
}

// MARK: - Holding the answer to its length

/// Answers held to the length asked. With temperature 0 and "count upward" most models write to the limit, but a
/// model may stop early, and writing speed over 300 tokens is not writing speed over 512. Engines that take it are
/// told to ignore their stop token; elsewhere a request counts only when it wrote `answerShare` of what was asked.
enum BenchStop {
    /// "enforced" (the engine was told to ignore its stop token) or "asked" (the share rule decides).
    static func mode(engine: String) -> String { fields(engine: engine).isEmpty ? "asked" : "enforced" }

    /// The extra request fields that make the engine write to the limit, by engine. Only engines whose OpenAI
    /// endpoint takes the field are sent it, so a strict server never refuses a request over it.
    static func fields(engine: String) -> [String: Any] {
        let name = engine.lowercased()
        if name.hasPrefix("llama.cpp") || name.hasPrefix("sglang") { return ["ignore_eos": true] }
        // vLLM's own (not vllm-mlx, which is a different server).
        if name.hasPrefix("vllm"), !name.contains("mlx") { return ["ignore_eos": true, "min_tokens": 1] }
        return [:]
    }

    /// Whether a request wrote enough of its answer to count.
    static func counts(_ sample: LabSample, asked: Int, share: Double) -> Bool {
        guard !sample.failed else { return false }
        guard asked > 1 else { return sample.output >= 1 }
        return Double(sample.output) >= (Double(asked) * share).rounded(.up)
    }
}

// MARK: - The setup it ran on

/// One thing about the setup: what it is, and whether Tokenmeter read it or you stated it.
struct BenchFact: Codable, Equatable {
    var key: String
    var title: String
    var value: String
    /// "read" or "stated".
    var grade: String
}

/// The setup a run ran on: the hardware, the system, the engine and the model, with what Tokenmeter could read of
/// each. It never holds a machine's name, address, port, folder or file path (the same rule as share cards).
struct BenchFingerprint: Codable, Equatable {
    var facts: [BenchFact]

    func value(_ key: String) -> String? { facts.first { $0.key == key }?.value }

    /// The keys in the order the page lists them, with their titles.
    static let order: [(key: String, title: String)] = [
        ("chip", "Processor"), ("gpu", "Graphics"), ("memory", "Memory"), ("os", "System"), ("power", "Power"),
        ("engine", "Engine"), ("version", "Engine Version"), ("model", "Model"), ("weights", "Weights"), ("bits", "Bits per Weight"),
        ("weightsHash", "Weights File"), ("context", "Context Size"), ("slots", "Parallel Slots"), ("batch", "Batch Size"),
        ("kvCache", "KV Cache Type"), ("flashAttention", "Flash Attention"), ("draft", "Draft Model"), ("promptCache", "Prompt Cache"),
        ("prefillHelper", "Prefill Helper"), ("backend", "Backend"), ("device", "Device"), ("profile", "Profile"),
    ]

    static func title(_ key: String) -> String { order.first { $0.key == key }?.title ?? LabSettings.title(key) }

    /// The setup now: the machine the engine runs on (nil: unknown), the server, its settings as the Lab reads and
    /// you state them, and the weights file's fingerprint where it was found.
    static func make(machine: MachineStats?, server: ServerSnapshot, settings: [LabSetting], weightsHash: String? = nil) -> BenchFingerprint {
        var facts: [BenchFact] = []
        func add(_ key: String, _ value: String?, _ grade: String = "read") {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty,
                  !facts.contains(where: { $0.key == key }) else { return }
            facts.append(BenchFact(key: key, title: title(key), value: String(value.prefix(120)), grade: grade))
        }
        if let machine {
            let info = machine.info
            add("chip", info.chip)
            var gpu = info.gpuName
            if let name = gpu, let cores = info.gpuCores { gpu = name + " · \(cores)\(info.gpuCoreKind.map { " \($0)" } ?? "-core")" }
            if let name = gpu, let vram = info.gpuMemoryTotalGB, vram > 0 { gpu = name + " · " + gigabytes(vram) }
            add("gpu", gpu)
            if info.memoryTotalGB > 0 { add("memory", gigabytes(info.memoryTotalGB)) }
            add("os", info.os)
            add("power", power(machine))
        }
        add("engine", server.engine)
        let read = Dictionary(settings.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        add("version", read["version"]?.value ?? server.version, read["version"]?.source ?? "read")
        add("model", server.model)
        let quantization = read["quantization"]?.value
        add("weights", BenchWeights.format(server.model, engine: server.engine))
        if let bits = BenchWeights.bits(server.model, quantization: quantization) {
            add("bits", bits.label, quantization != nil ? (read["quantization"]?.source ?? "read") : "read")
        }
        add("weightsHash", weightsHash)
        for setting in settings where !["model", "version", "quantization", "memory", "parameters", "kvCapacity", "other"].contains(setting.key) {
            add(setting.key, setting.value, setting.source == "stated" ? "stated" : "read")
        }
        if let helper = server.extras.prefillHelper {
            // The helper's graphics and link, never its name (a machine's name).
            let what = [helper.device, helper.link].compactMap { $0 }.joined(separator: " over ")
            add("prefillHelper", ["ready", "working"].contains(helper.state) ? (what.isEmpty ? "on" : "on: " + what) : "set, " + helper.state)
        }
        let rank = Dictionary(order.enumerated().map { ($1.key, $0) }, uniquingKeysWith: { first, _ in first })
        facts.sort { (rank[$0.key] ?? 999) < (rank[$1.key] ?? 999) }
        return BenchFingerprint(facts: facts)
    }

    /// "Plugged in · High Power", "On battery", "Plugged in · governor performance".
    static func power(_ machine: MachineStats) -> String? {
        var parts: [String] = []
        if let battery = machine.info.battery { parts.append(battery.pluggedIn ? "Plugged in" : "On battery") }
        if let governor = machine.cpu.governor { parts.append("governor " + governor) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func gigabytes(_ value: Double) -> String {
        value >= 10 ? "\(Int(value.rounded())) GB" : String(format: "%.1f GB", value)
    }

    /// Two setups side by side, row by row: "=" the same, "≈" alike (same bits, another file format), "≠" differs,
    /// "?" one side doesn't say.
    struct Row: Codable, Equatable {
        var key: String
        var title: String
        var mine: String?
        var theirs: String?
        var same: String
    }

    static func sideBySide(_ mine: BenchFingerprint, _ theirs: BenchFingerprint) -> [Row] {
        var keys = mine.facts.map(\.key)
        for key in theirs.facts.map(\.key) where !keys.contains(key) { keys.append(key) }
        let rank = Dictionary(order.enumerated().map { ($1.key, $0) }, uniquingKeysWith: { first, _ in first })
        keys.sort { (rank[$0] ?? 999) < (rank[$1] ?? 999) }
        return keys.map { key in
            let a = mine.value(key), b = theirs.value(key)
            let same: String
            switch (a, b) {
            case let (a?, b?):
                if a.lowercased() == b.lowercased() { same = "=" }
                else if key == "model", ModelNames.normalize(a) == ModelNames.normalize(b) { same = "≈" }
                else { same = "≠" }
            default: same = "?"
            }
            return Row(key: key, title: title(key), mine: a, theirs: b, same: same)
        }
    }
}

// MARK: - The weights

/// What a model's name and files say about its weights: the file format, bits per weight, and a fingerprint of
/// the file itself where it sits on the machine.
enum BenchWeights {
    struct Bits: Equatable {
        /// The class two runs are matched on: 4, 5, 6, 8, 16 or 32.
        var bits: Int
        /// How the name says it: "Q4_K_M", "4-bit", "FP8".
        var label: String
    }

    /// "GGUF", "MLX", or nil when neither the name nor the engine says.
    static func format(_ name: String, engine: String) -> String? {
        let lower = name.lowercased(), engine = engine.lowercased()
        if lower.contains("gguf") || lower.range(of: "(^|[-_.])i?q\\d(_[a-z0-9]+)*($|[-_.])", options: .regularExpression) != nil
            || ["llama.cpp", "ollama", "lm studio", "lemonade", "kapitsa"].contains(where: engine.hasPrefix) && !lower.contains("mlx") {
            return "GGUF"
        }
        if lower.contains("mlx") || ["omlx", "mtplx", "vllm-mlx", "splash"].contains(where: engine.hasPrefix) { return "MLX" }
        if lower.contains("awq") { return "AWQ" }
        if lower.contains("gptq") { return "GPTQ" }
        return nil
    }

    /// Bits per weight, from a quantization the engine reports or the model's name.
    static func bits(_ name: String, quantization: String? = nil) -> Bits? {
        for text in [quantization, name].compactMap({ $0 }) {
            if let found = parse(text) { return found }
        }
        return nil
    }

    private static func parse(_ text: String) -> Bits? {
        let lower = text.lowercased()
        func match(_ pattern: String) -> String? {
            guard let range = lower.range(of: pattern, options: .regularExpression) else { return nil }
            return String(lower[range])
        }
        // GGUF: Q4_K_M, IQ4_XS, Q8_0, Q5_K_S.
        if let found = match("(^|[^a-z0-9])i?q(\\d)(_[a-z0-9]+)*") {
            let digits = found.filter(\.isNumber)
            if let first = digits.first, let bits = Int(String(first)) {
                let label = found.trimmingCharacters(in: CharacterSet.alphanumerics.inverted.subtracting(CharacterSet(charactersIn: "_")))
                return Bits(bits: bits, label: label.uppercased().trimmingCharacters(in: CharacterSet(charactersIn: "-._")))
            }
        }
        // MLX and others: 4bit, 4-bit, 8bits.
        if let found = match("(\\d+)-?bits?"), let bits = Int(found.filter(\.isNumber)) { return Bits(bits: bits, label: "\(bits)-bit") }
        if match("mxfp4|nvfp4|int4|awq|gptq|w4a16") != nil { return Bits(bits: 4, label: (match("mxfp4|nvfp4|int4|awq|gptq|w4a16") ?? "").uppercased()) }
        if match("fp8|int8|w8a8") != nil { return Bits(bits: 8, label: (match("fp8|int8|w8a8") ?? "").uppercased()) }
        if match("bf16|fp16|f16") != nil { return Bits(bits: 16, label: (match("bf16|fp16|f16") ?? "").uppercased()) }
        if match("(^|[^a-z0-9])f32") != nil { return Bits(bits: 32, label: "F32") }
        return nil
    }

    /// A fingerprint of a model's weight files: their total size and SHA-256 over the first, middle and last
    /// megabyte of each, sorted by name. Reading 3 MB a file instead of tens of gigabytes keeps it to well under a
    /// second; two different files the same size that agree in all three places are not a worry in practice.
    static func fingerprint(_ files: [URL]) -> String? {
        let files = files.sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !files.isEmpty else { return nil }
        var message: [UInt8] = []
        var total: Int64 = 0
        let chunk = 1 << 20
        for file in files {
            guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
            defer { try? handle.close() }
            let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? 0
            total += size
            message += Array(file.lastPathComponent.utf8) + Array("\(size)".utf8)
            for offset in [Int64(0), max(0, size / 2 - Int64(chunk / 2)), max(0, size - Int64(chunk))] {
                try? handle.seek(toOffset: UInt64(offset))
                message += Array(handle.readData(ofLength: chunk))
            }
        }
        guard total > 0 else { return nil }
        return String(MeshCrypto.hex(MeshCrypto.sha256(message)).prefix(16))
    }

    /// The weight files in a folder or the file itself: .gguf and .safetensors (the first shard of a split GGUF
    /// brings its siblings).
    static func files(at url: URL) -> [URL] {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { return [] }
        let weights: (URL) -> Bool = { ["gguf", "safetensors"].contains($0.pathExtension.lowercased()) }
        if !isFolder.boolValue {
            guard weights(url) else { return [] }
            // "model-00001-of-00003.gguf": the other shards too.
            let name = url.lastPathComponent
            if let range = name.range(of: "-\\d{5}-of-\\d{5}\\.gguf$", options: .regularExpression) {
                let stem = String(name[..<range.lowerBound])
                let folder = url.deletingLastPathComponent()
                let shards = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                    .filter { $0.lastPathComponent.hasPrefix(stem + "-") && weights($0) }
                return shards.isEmpty ? [url] : shards
            }
            return [url]
        }
        return ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []).filter(weights)
    }

    /// Where a Hugging Face model id ("mlx-community/Qwen3-30B-A3B-4bit") sits in the local Hugging Face cache: its
    /// newest snapshot folder.
    static func huggingFace(_ id: String, home: URL = URL(fileURLWithPath: NSHomeDirectory())) -> URL? {
        let parts = id.split(separator: "/")
        guard parts.count == 2 else { return nil }
        let environment = ProcessInfo.processInfo.environment
        let hub = environment["HF_HUB_CACHE"].map { URL(fileURLWithPath: $0) }
            ?? environment["HF_HOME"].map { URL(fileURLWithPath: $0).appendingPathComponent("hub") }
            ?? home.appendingPathComponent(".cache/huggingface/hub")
        let snapshots = hub.appendingPathComponent("models--\(parts[0])--\(parts[1])/snapshots")
        let found = ((try? FileManager.default.contentsOfDirectory(at: snapshots, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
        return found.max { a, b in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return da < db
        }
    }

    /// The weights of a server running on this machine, found by what its engine says (llama.cpp's and SGLang's
    /// `model_path`) or by its model id in the Hugging Face cache; nil when they can't be found here.
    static func locate(_ server: ServerSnapshot, key: String) async -> URL? {
        var candidates: [String] = []
        let engine = server.engine.lowercased()
        let base = server.apiURL.hasSuffix("/v1") ? String(server.apiURL.dropLast(3)) : server.apiURL
        if engine.hasPrefix("llama.cpp") || engine.hasPrefix("sglang") {
            for path in engine.hasPrefix("sglang") ? ["/model_info", "/get_model_info"] : ["/props"] {
                if let json = await getJSON(base + path, key: key), let found = json["model_path"] as? String {
                    candidates.append(found)
                    break
                }
            }
        }
        candidates.append(server.model)
        for candidate in candidates {
            let expanded = (candidate as NSString).expandingTildeInPath
            if expanded.hasPrefix("/"), !files(at: URL(fileURLWithPath: expanded)).isEmpty { return URL(fileURLWithPath: expanded) }
            if let cached = huggingFace(candidate), !files(at: cached).isEmpty { return cached }
        }
        return nil
    }

    private static func getJSON(_ url: String, key: String) async -> [String: Any]? {
        guard let url = URL(string: url) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 5)
        if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

// MARK: - How alike two setups are

/// How alike two standard runs' setups are, said before any figure is compared.
enum BenchMatch: String, Codable, Equatable {
    /// The same recipe and the same weights file: what differs is the hardware, the engine or its settings.
    case exact
    /// The same model at the same bits per weight in another file or format (MLX 4-bit and GGUF Q4_K_M).
    case sameModel
    /// Another model: only speeds per token line up, and roughly.
    case differentModel
    /// Another recipe (or another version of one): the runs measured different work and aren't compared.
    case differentRecipe

    var title: String {
        switch self {
        case .exact: return "Exact"
        case .sameModel: return "Same model"
        case .differentModel: return "Different model"
        case .differentRecipe: return "Different recipe"
        }
    }

    var sentence: String {
        switch self {
        case .exact: return "Same recipe, same weights file. The differences are the hardware, the engine and its settings."
        case .sameModel: return "Same model and bits per weight in a different file. Close, not exact."
        case .differentModel: return "Different models: only speeds per token line up, and roughly."
        case .differentRecipe: return "Different recipes measured different work, so they aren't compared."
        }
    }

    /// The figures a comparison of this class shows: all of them, or only per-token speeds.
    func shows(_ key: String) -> Bool {
        switch self {
        case .exact, .sameModel: return true
        case .differentModel: return ["readSpeed", "writeSpeed", "throughput"].contains(key)
        case .differentRecipe: return false
        }
    }

    static func of(recipe a: String, _ fa: BenchFingerprint, recipe b: String, _ fb: BenchFingerprint) -> BenchMatch {
        guard a == b else { return .differentRecipe }
        if let ha = fa.value("weightsHash"), let hb = fb.value("weightsHash") {
            if ha == hb { return .exact }
        }
        guard let ma = fa.value("model"), let mb = fb.value("model"), ModelNames.normalize(ma) == ModelNames.normalize(mb) else {
            return .differentModel
        }
        let ba = fa.value("bits").flatMap { BenchWeights.bits($0)?.bits } ?? BenchWeights.bits(ma)?.bits
        let bb = fb.value("bits").flatMap { BenchWeights.bits($0)?.bits } ?? BenchWeights.bits(mb)?.bits
        guard let ba, let bb, ba == bb else { return .differentModel }
        return .sameModel
    }
}
