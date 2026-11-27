import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A cloud model and its price, in US dollars per million tokens.
struct CloudModel: Codable, Identifiable, Hashable {
    /// OpenRouter's id, such as "anthropic/claude-sonnet-5.5".
    let id: String
    let name: String
    let input: Double
    /// Reading a cached prompt; nil when the provider lists no cache price, so cached tokens cost full input.
    let cachedInput: Double?
    let output: Double
    /// The Hugging Face repo of an open-weight model, such as "Qwen/Qwen3-30B-A3B", for matching local models.
    var huggingFaceID: String?
    /// When OpenRouter added it, for picking the newest models.
    var created: Date?

    /// "anthropic", from "anthropic/claude-sonnet-5.5".
    var provider: String { id.split(separator: "/").first.map(String.init) ?? "" }

    func cost(_ tokens: TokenSplit) -> Double {
        let cached = min(max(0, tokens.cached), max(0, tokens.prompt))
        let uncached = Double(max(0, tokens.prompt - cached))
        return (uncached * input + Double(cached) * (cachedInput ?? input) + Double(max(0, tokens.output)) * output) / 1_000_000
    }
}

/// Live cloud prices from OpenRouter's public model list (no API key needed), fetched at most once a day and
/// kept on disk so the Usage page works offline. Before the first fetch it falls back to a built-in table.
@MainActor
final class CloudPrices: ObservableObject {
    static let shared = CloudPrices()

    @Published private(set) var models: [CloudModel]
    /// When the prices were fetched; nil while only the built-in table is known.
    @Published private(set) var updated: Date?
    @Published private(set) var isLoading = false
    /// Why the last fetch failed, shown under the prices; nil after a good one.
    @Published private(set) var failure: String?

    static let endpoint = URL(string: "https://openrouter.ai/api/v1/models")!
    private static let maxAge: TimeInterval = 24 * 60 * 60
    private static var cacheURL: URL { AppPaths.support.appendingPathComponent("cloud-prices.json") }

    /// Anthropic's list prices (October 2026), for a first launch without a network.
    static let builtIn = [
        CloudModel(id: "anthropic/claude-sonnet-5.5", name: "Claude Sonnet 5.5", input: 2, cachedInput: 0.20, output: 10),
        CloudModel(id: "anthropic/claude-opus-5.5", name: "Claude Opus 5.5", input: 4, cachedInput: 0.20, output: 20),
    ]

    private struct Cache: Codable {
        let updated: Date
        let models: [CloudModel]
    }

    private init() {
        if let data = try? Data(contentsOf: Self.cacheURL),
           let cache = try? JSONDecoder().decode(Cache.self, from: data), !cache.models.isEmpty {
            models = cache.models
            updated = cache.updated
        } else {
            models = Self.builtIn
        }
    }

    var isLive: Bool { updated != nil }

    /// Fetches new prices when the saved ones are a day old or missing.
    func refreshIfStale() async {
        if let updated, Date().timeIntervalSince(updated) < Self.maxAge { return }
        await refresh()
    }

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await HTTPFetch.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                failure = "OpenRouter answered with an error"
                return
            }
            let fetched = try Self.parse(data)
            guard !fetched.isEmpty else { failure = "OpenRouter listed no models"; return }
            // A price that changed for a model the cost ledger uses is noted, for spikes it may explain.
            if isLive { SpendLedger.shared.pricesChanged(from: models, to: fetched) }
            models = fetched
            updated = Date()
            failure = nil
            if let data = try? JSONEncoder().encode(Cache(updated: Date(), models: fetched)) {
                try? data.write(to: Self.cacheURL, options: .atomic)
            }
        } catch {
            failure = "Couldn’t reach OpenRouter"
        }
    }

    // MARK: Parsing

    private struct Response: Decodable {
        struct Entry: Decodable {
            struct Pricing: Decodable {
                let prompt: Price?
                let completion: Price?
                let input_cache_read: Price?
            }
            struct Architecture: Decodable {
                let output_modalities: [String]?
            }
            let id: String
            let name: String?
            let created: Double?
            let hugging_face_id: String?
            let pricing: Pricing?
            let architecture: Architecture?
        }
        let data: [Lossy<Entry>]
    }

    /// A price OpenRouter gives as a string ("0.000003"), read as a number too in case it ever sends one.
    private struct Price: Decodable {
        let value: Double?
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let text = try? c.decode(String.self) { value = Double(text) } else { value = try? c.decode(Double.self) }
        }
    }

    /// One list entry that doesn't parse is skipped rather than failing the whole list.
    private struct Lossy<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    /// Text models with a real per-token price. OpenRouter gives dollars per token as strings, and -1 for
    /// routers whose price varies; those are left out.
    nonisolated static func parse(_ data: Data) throws -> [CloudModel] {
        try JSONDecoder().decode(Response.self, from: data).data.compactMap(\.value).compactMap { entry -> CloudModel? in
            guard let pricing = entry.pricing,
                  let input = pricing.prompt?.value, let output = pricing.completion?.value,
                  input >= 0, output >= 0 else { return nil }
            if let modalities = entry.architecture?.output_modalities, !modalities.contains("text") { return nil }
            let cached = pricing.input_cache_read?.value.flatMap { $0 >= 0 ? $0 * 1_000_000 : nil }
            let hf = entry.hugging_face_id?.trimmingCharacters(in: .whitespaces)
            return CloudModel(id: entry.id, name: displayName(entry.name ?? entry.id),
                              input: input * 1_000_000, cachedInput: cached, output: output * 1_000_000,
                              huggingFaceID: hf?.isEmpty == false ? hf : nil,
                              created: entry.created.map { Date(timeIntervalSince1970: $0) })
        }
    }

    /// "Claude Sonnet 5.5", from OpenRouter's "Anthropic: Claude Sonnet 5.5".
    nonisolated static func displayName(_ name: String) -> String {
        guard let colon = name.firstIndex(of: ":") else { return name }
        let rest = name[name.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? name : rest
    }

    // MARK: Choosing

    /// The frontier labs offered first in the menu, newest models first.
    static let featuredProviders = ["anthropic", "openai", "google"]

    /// A few of each featured lab's newest paid models.
    var featured: [CloudModel] {
        Self.featuredProviders.flatMap { provider in
            models.filter { $0.provider == provider && !$0.id.contains(":") && $0.input > 0 && $0.output > 0 }
                .sorted { ($0.created ?? .distantPast) > ($1.created ?? .distantPast) }
                .prefix(3)
        }
    }

    /// The model saved under `id`. Older versions saved "sonnet" or "opus"; those pick the newest of that line.
    func model(_ id: String) -> CloudModel {
        if let exact = models.first(where: { $0.id == id }) { return exact }
        let line = id.split(separator: "/").last.map(String.init) ?? id
        let family = ["sonnet", "opus", "haiku"].first { line.contains($0) }
        if let family, let newest = featured.first(where: { $0.provider == "anthropic" && $0.id.contains(family) }) {
            return newest
        }
        if let family, let builtIn = Self.builtIn.first(where: { $0.id.contains(family) }) { return builtIn }
        return featured.first ?? models.first ?? Self.builtIn[0]
    }

    /// Models matching a search, names that start with the text first.
    func search(_ text: String) -> [CloudModel] {
        let text = text.trimmingCharacters(in: .whitespaces).lowercased()
        let shown = text.isEmpty ? models : models.filter { $0.name.lowercased().contains(text) || $0.id.lowercased().contains(text) }
        return shown.sorted { a, b in
            let aStarts = a.name.lowercased().hasPrefix(text), bStarts = b.name.lowercased().hasPrefix(text)
            if aStarts != bStarts { return aStarts }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    // MARK: Local models in the cloud

    /// The hosted version of a local model, matched by its Hugging Face repo or its name, with quantization and
    /// file suffixes dropped. Of several hosts, the cheapest paid one.
    func twin(of local: String) -> CloudModel? { match(for: local)?.model }

    /// Like `twin(of:)`, and when no host has the exact model, the closest one (see the static version).
    /// `closest` says the second kind was used.
    func match(for local: String) -> (model: CloudModel, closest: Bool)? { Self.match(for: local, in: models) }

    /// The hosted twin of `local` among `models`. When no host has the exact model, the closest: the cloud model
    /// whose name is the longest run of the local name's parts, so a fine-tune's tag before the name
    /// ("swift1.5-"), build tags after it ("oq8e", "fp16", "mtp") or both are skipped, but never the model's
    /// size: "Swift1.5-Qwen3.8-Flash-Next-oQ8e-fp16-mtp" finds "qwen/qwen3.8-flash-next", and
    /// "qwen3.6-27b-oQ4e-MTP" finds "qwen3.6-27b" but never "qwen3.6-35b".
    nonisolated static func match(for local: String, in models: [CloudModel]) -> (model: CloudModel, closest: Bool)? {
        let key = ModelNames.normalize(local)
        guard !key.isEmpty else { return nil }
        let loose = ModelNames.loosen(key)
        func names(_ model: CloudModel) -> [String] {
            [model.huggingFaceID, model.id.split(separator: ":").first.map(String.init)].compactMap { $0 }
                .map(ModelNames.normalize)
        }
        func candidates(_ match: (String) -> Bool) -> [CloudModel] {
            models.filter { names($0).contains(where: match) }
        }
        func cheapest(_ found: [CloudModel]) -> CloudModel? {
            let paid = found.filter { !$0.id.hasSuffix(":free") && $0.input + $0.output > 0 }
            return (paid.isEmpty ? found : paid).min { $0.input + $0.output < $1.input + $1.output }
        }
        var found = candidates { $0 == key }
        if found.isEmpty { found = candidates { ModelNames.loosen($0) == loose } }
        if let exact = cheapest(found) { return (exact, false) }

        let parts = ModelNames.parts(loose)
        var best = 0
        var nearest: [CloudModel] = []
        for model in models {
            let length = names(model).map { ModelNames.runLength(ModelNames.parts(ModelNames.loosen($0)), in: parts) }.max() ?? 0
            if length > best { best = length; nearest = [model] } else if length > 0, length == best { nearest.append(model) }
        }
        return cheapest(nearest).map { ($0, true) }
    }
}

/// Local model names reduced to the model itself, for matching them to cloud models.
enum ModelNames {
    /// Suffixes that name a local build of a model rather than the model: quantization, format, converter.
    private static let buildSuffix =
        "[-_.](mlx|gguf|safetensors|q\\d(_[a-z0-9]+)*|iq\\d[a-z0-9_]*|\\d+-?bits?|bf16|fp16|f16|f32|fp8|int4|int8|dwq|awq|gptq|mxfp4|nvfp4|qat|quantized|ud|lmstudio)$"

    /// "qwen3-30b-a3b", from "mlx-community/Qwen3-30B-A3B-4bit", "~/models/qwen3_30b_a3b.Q4_K_M.gguf" or
    /// "qwen/qwen3-30b-a3b".
    static func normalize(_ name: String) -> String {
        var key = name.split(separator: "/").last.map(String.init) ?? name
        key = key.lowercased().replacingOccurrences(of: " ", with: "-")
        while let found = key.range(of: buildSuffix, options: .regularExpression) { key.removeSubrange(found) }
        return key.replacingOccurrences(of: "_", with: "-")
    }

    /// The name without chat-tuning words or a dot/dash difference, for a second, looser pass:
    /// "llama-3-3-70b", from "llama-3.3-70b-instruct".
    static func loosen(_ key: String) -> String {
        key.replacingOccurrences(of: ".", with: "-")
            .split(separator: "-")
            .filter { !["instruct", "it", "chat", "hf"].contains(String($0)) }
            .joined(separator: "-")
    }

    static func parts(_ loose: String) -> [String] { loose.split(separator: "-").map(String.init) }

    /// A parameter size, such as "27b", "a3b", "1.5b", "135m" or "8x7b".
    static func isSize(_ part: String) -> Bool {
        part.range(of: "^a?\\d+(\\.\\d+)?[bm]$|^\\d+x\\d+b$", options: .regularExpression) != nil
    }

    /// How many parts `run` has when it appears, part for part, somewhere in the local name `parts` and could be
    /// the model itself; 0 when it can't. It needs two parts or more, starts with a name rather than a number,
    /// and covers every size in the local name, so a different size of the model never matches:
    /// ["qwen3", "8", "flash", "next"] is a run of 4 in "swift1-5-qwen3-8-flash-next-oq8e-fp16-mtp".
    static func runLength(_ run: [String], in parts: [String]) -> Int {
        guard run.count >= 2, run.count <= parts.count,
              run[0].contains(where: \.isLetter) else { return 0 }
        let sizes = parts.indices.filter { isSize(parts[$0]) }
        for start in 0...(parts.count - run.count) where Array(parts[start..<start + run.count]) == run {
            let covered = start..<start + run.count
            if sizes.allSatisfy(covered.contains) { return run.count }
        }
        return 0
    }
}

/// What each local model's tokens would cost from a cloud host of the same model.
struct LocalModelCost: Identifiable {
    let local: String
    let tokens: Int
    let twin: CloudModel?
    /// No host has this exact model, so `twin` is the closest one, such as the base of a fine-tune or variant.
    let closest: Bool
    let cost: Double
    /// Some of the tokens predate the input/output split, so their split was assumed from the overall one.
    let estimated: Bool
    var id: String { local }

    /// Every model in `usage`, busiest first.
    @MainActor
    static func all(_ usage: DayUsage, prices: CloudPrices) -> [LocalModelCost] {
        // Older tokens were counted per model without a split; give them the overall split of untracked tokens.
        var tracked = TokenSplit()
        for split in usage.modelTokens.values { tracked += split }
        let rest = TokenSplit(prompt: max(0, usage.prompt - tracked.prompt), cached: max(0, usage.cached - tracked.cached),
                              output: max(0, usage.output - tracked.output))
        let basis = rest.total > 0 ? rest : TokenSplit(prompt: usage.prompt, cached: usage.cached, output: usage.output)
        return usage.models.filter { $0.value > 0 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map { name, tokens in
                var split = usage.modelTokens[name] ?? TokenSplit()
                let untracked = max(0, tokens - split.total)
                if untracked > 0, basis.total > 0 {
                    let share = Double(untracked) / Double(basis.total)
                    let prompt = Int((Double(basis.prompt) * share).rounded())
                    split += TokenSplit(prompt: prompt,
                                        cached: min(prompt, Int((Double(basis.cached) * share).rounded())),
                                        output: untracked - prompt)
                }
                let match = prices.match(for: name)
                return LocalModelCost(local: name, tokens: tokens, twin: match?.model, closest: match?.closest ?? false,
                                      cost: match?.model.cost(split) ?? 0, estimated: untracked > 0)
            }
    }
}

/// "$0.42", "$12.50", "$1,234".
func dollars(_ amount: Double) -> String {
    amount >= 100 ? "$" + Int(amount.rounded()).formatted() : String(format: "$%.2f", amount)
}

/// "$2", "$0.20", "$0.075": a per-million price with as many decimals as it needs.
func perMillion(_ price: Double) -> String {
    if price == 0 { return "free" }
    if price >= 1, price == price.rounded() { return String(format: "$%.0f", price) }
    if price >= 0.1 { return String(format: "$%.2f", price) }
    return "$" + String(format: "%.4f", price).replacingOccurrences(of: "0+$", with: "", options: .regularExpression)
}
