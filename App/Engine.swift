import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The engine-neutral picture of one inference server at one moment. Every engine fills in what it can
/// measure and leaves the rest nil, and the dashboard shows a dash for whatever is missing.
struct ServerSnapshot: Identifiable, Equatable, Codable {
    enum Status: Equatable, Codable {
        case online, loading, stopping, offline
        case failed(String)

        var label: String {
            switch self {
            case .online: return "Online"
            case .loading: return "Loading"
            case .stopping: return "Stopping"
            case .offline: return "Offline"
            case .failed: return "Failed"
            }
        }
    }

    /// Stable across polls: the engine's id and the port it serves on (and the model, for a server that shows a
    /// card per loaded model).
    var id: String
    /// The engine's display name, such as "Kapitsa".
    let engine: String
    var model: String
    /// Tells apart the cards of one server that shows a card per loaded model (oMLX), so each keeps its own place.
    var cardKey: String?
    var port: Int
    /// Where the server answers: this Mac unless it is a saved server elsewhere.
    var host = "127.0.0.1"
    /// For a connected machine's server (the Tuning Lab only): the address the machine was added under, and its
    /// name. Nil for the servers this machine watches.
    var machine: String?
    var machineName: String?
    var status: Status
    /// Whether the figures come from the engine's own status interface (richer) rather than only its API or log.
    var detailed = false
    var startedAt: Date?

    // Live throughput, in tokens per second, for the request in progress.
    var generationTPS: Double?
    var promptTPS: Double?
    /// Requests being served now, and requests queued behind them.
    var activeRequests: Int?
    var deferredRequests: Int?
    /// Slots the server serves at once; nil when it decides for itself.
    var slots: Int?

    // Totals since the server started.
    var requestsServed: Int?
    var tokensGenerated: Int?
    var promptTokens: Int?
    var averageGenerationTPS: Double?

    // Memory and context.
    var memoryUsedGB: Double?
    var memoryBudgetGB: Double?
    var contextTokens: Int?
    var usableContext: Int?
    /// The prompt of the latest request, as a share of the usable context.
    var contextUsedFraction: Double?
    /// Share of prompt tokens served from the prompt (KV) cache.
    var cacheHitRate: Double?
    var cachedTokens: Int?

    /// Speculative decoding: the drafter and its tokens per step, when one is used.
    var drafter: String?
    var draftYield: Double?
    /// The latest finished requests, newest last.
    var recentRequests: [RequestStat] = []
    var version: String?
    /// One line about the process, such as "kapitsa · PID 123 · CPU 40% · RAM 20 GiB".
    var processDetail: String?
    var warning: String?
    /// What only some engines measure: time to first token, queue wait, how requests ended, batching, pressure.
    var extras = EngineExtras()

    var isUp: Bool { status == .online }

    /// What an engine that is running with nothing loaded (LM Studio, Ollama, Lemonade) shows as its model.
    static let noModel = "No model loaded"
    /// Whether a model is loaded: a server up with none has nothing to serve, measure or add to a total.
    var hasModel: Bool { Self.hasModel(model) }
    static func hasModel(_ model: String) -> Bool { !model.isEmpty && model != noModel }

    /// The base URL clients send OpenAI-style requests to.
    var apiURL: String {
        "http://\(host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host):\(port)/v1"
    }

    /// Names this card across restarts: the engine entry and port (unlike `id`, which holds the instance id of a
    /// Kapitsa server), and the model for a server with a card per model. A card's place and colour are saved
    /// under it.
    var placeKey: String {
        if let machine { return machine + "/" + id }
        return "\(id.split(separator: ":").first ?? Substring(id)):\(port)" + (cardKey.map { ":\($0)" } ?? "")
    }
}

/// A machine that reads part of each long prompt for a model on another one: oMLX's Prefill Accelerator, where
/// a second Mac or a Linux PC with NVIDIA graphics (`omlx-cuda-helper`) runs the model's first layers for every
/// chunk of a prompt and sends the result back. The model, its cache and the replies stay where they were.
struct PrefillHelper: Equatable, Codable {
    /// The helper's name as oMLX shows it.
    var name = ""
    /// oMLX's word for it: "ready", "working", "connecting", "offline", "error", "stopped", "needs_files",
    /// "files_missing", "copying"…
    var state = ""
    /// A prompt is being read with the helper right now (oMLX names it on the prompt: "via <name>").
    var reading = false
    /// "thunderbolt", "ethernet" or "wifi".
    var link: String?
    /// The helper's graphics, as it reports it ("NVIDIA RTX A6000", "Apple M5 Max").
    var device: String?
    /// Layers the helper holds, and how many the next prompt uses.
    var held: Int?
    var used: Int?
    /// The last prompt read with the helper: its tokens, seconds, and when (seconds since 1970).
    var lastTokens: Int?
    var lastSeconds: Double?
    var lastAt: Double?
    /// A prompt went past the helper's graphics memory and was finished on this machine.
    var outOfMemory = false
    /// Why it isn't helping, when oMLX says.
    var reason: String?

    /// Ready, or busy with a prompt: the helper is there to use.
    var isUp: Bool { reading || state == "ready" || state == "working" }
    /// Prompt tokens a second of the last prompt read with the helper.
    var lastSpeed: Double? {
        guard let tokens = lastTokens, let seconds = lastSeconds, tokens > 0, seconds > 0 else { return nil }
        return Double(tokens) / seconds
    }
    /// "Thunderbolt", "Ethernet", "Wi-Fi".
    var linkName: String? {
        switch link?.lowercased() {
        case "thunderbolt": return "Thunderbolt"
        case "ethernet": return "Ethernet"
        case "wifi", "wi-fi": return "Wi-Fi"
        case let other?: return other.isEmpty ? nil : other
        case nil: return nil
        }
    }
    /// The state in a few plain words.
    var stateWords: String {
        if reading { return "Reading a prompt" }
        switch state {
        case "ready": return "Ready"
        case "working": return "Reading a prompt"
        case "connecting": return "Connecting"
        case "offline": return "Not answering"
        case "error": return "Failed"
        case "stopped": return "Stopped"
        case "needs_files", "files_missing": return "Needs the model's files"
        case "copying": return "Copying the model's files"
        case "files_ready": return "Files ready"
        default: return state.isEmpty ? "Unknown" : state.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
    /// One line for a card: "Prefill offloaded to gpu-box · NVIDIA RTX A6000 · 56 of 58 layers" while a prompt
    /// is read with it, else "Prefill helper gpu-box: ready · …".
    var line: String {
        var parts: [String] = [reading ? "Prefill offloaded to \(name)" : "Prefill helper \(name): \(stateWords.lowercased())"]
        if let device, !device.isEmpty { parts.append(device) }
        if let linkName { parts.append(linkName) }
        if let held {
            parts.append(used.map { "\($0) of \(held) layers" } ?? "\(held) layers")
        }
        return parts.joined(separator: " · ")
    }
    /// "Last prompt 32,104 tok in 15.4 s (2,085 tok/s)".
    var lastLine: String? {
        guard let tokens = lastTokens, let seconds = lastSeconds, let speed = lastSpeed else { return nil }
        let count = NumberFormatter.localizedString(from: NSNumber(value: tokens), number: .decimal)
        return String(format: "Last prompt with it %@ tok in %.1f s (%.0f tok/s)", count, seconds, speed)
    }
}

/// The figures only some engines report. Each is nil (or empty) unless the engine gives it, or it can be worked
/// out from the engine's finished requests.
struct EngineExtras: Equatable, Codable {
    /// Seconds from a request's arrival to its first token: the typical one (the median) and a slow one (the
    /// 95th percentile).
    var firstToken: Double?
    var firstTokenSlow: Double?
    /// Seconds a request waits in the queue before the engine starts on it.
    var queueWait: Double?
    /// Prompt tokens read per second over the whole run, which the live figure can't show between requests.
    var averagePromptTPS: Double?
    /// How requests ended ("stop", "length", "abort"…), with how many ended that way.
    var finishReasons: [String: Int] = [:]
    /// Requests the engine pushed aside to free KV cache for others.
    var preemptions: Int?
    /// What the engine works on per step, and in what unit ("slots/step", "tok/step").
    var batchSize: Double?
    var batchUnit = ""
    /// Share of drafted tokens the main model accepted (speculative decoding), 0–1.
    var draftAcceptance: Double?
    /// The longest context the server has held in one go, in tokens.
    var peakContext: Int?
    /// Memory pressure and thermal state as the engine reports them, when they aren't normal.
    var memoryPressure: String?
    var thermalState: String?
    /// Another machine that runs the first layers of long prompts for this model (oMLX's Prefill Accelerator).
    var prefillHelper: PrefillHelper?
    /// How long the server takes to answer Tokenmeter's calls, less the network's round trip to it, in
    /// milliseconds (the typical call of the last minute). High while the network is fine: the server is busy.
    var reactionMs: Double?
    /// Whatever else an engine reports that has no field above, as named figures shown after them.
    var figures: [EngineFigure] = []

    /// Seconds between two tokens of a reply (the median), and from arrival to the last token (the median).
    var interTokenLatency: Double?
    var requestLatency: Double?
    /// Speculative decoding in detail, for engines that break it down.
    var speculation: Speculation?
    /// Where the latest request's decoding time went (MTPLX: drafting, verify forward, verify eval…).
    var decodeBreakdown: [TimeShare] = []
    /// The prompt (KV) cache in detail: the latest request's hit, restore time and SSD tier, or lifetime counts.
    var cache: CacheDetail?
    /// How the engine's tool-call parser fared.
    var toolParsing: ToolParsing?

    /// Speculative decoding: tokens drafted ahead and checked by the main model in one pass.
    struct Speculation: Equatable, Codable {
        /// What the figures cover, such as "last request" or "since start".
        var scope = ""
        var depth: Int?
        /// Tokens committed per verify pass; plain decoding yields 1.
        var tokensPerPass: Double?
        var verifyCalls: Int?
        var drafted: Int?
        var accepted: Int?
        /// Extra tokens a fully accepted draft adds, and tokens the main model wrote in place of a rejected draft.
        var bonus: Int?
        var corrections: Int?
        /// By draft position (depth 1 first): drafts made, drafts accepted, and the mean accept probability.
        var draftedByDepth: [Int] = []
        var acceptedByDepth: [Int] = []
        var acceptProbabilityByDepth: [Double] = []
        /// Acceptance of the latest finished requests, oldest first, 0–1.
        var recentAcceptance: [Double] = []

        var acceptance: Double? {
            guard let drafted, drafted > 0, let accepted else { return nil }
            return min(1, Double(accepted) / Double(drafted))
        }

        /// From an engine's lifetime counters (vLLM, llama.cpp): drafts made (verify passes), tokens drafted and
        /// accepted, and tokens accepted by draft position ("0" first). Nil before the first draft.
        static func counters(drafts: Double?, drafted: Double?, accepted: Double?, byPosition: [String: Double]) -> Speculation? {
            guard let drafts, drafts > 0 else { return nil }
            var speculation = Speculation()
            speculation.scope = "since start"
            speculation.verifyCalls = Int(drafts)
            speculation.drafted = drafted.map { Int($0) }
            speculation.accepted = accepted.map { Int($0) }
            speculation.tokensPerPass = 1 + (accepted ?? 0) / drafts
            let positions = byPosition.compactMap { key, value in Int(key).map { ($0, value) } }.sorted { $0.0 < $1.0 }
            if !positions.isEmpty {
                speculation.depth = positions.count
                speculation.acceptedByDepth = positions.map { Int($0.1) }
                speculation.draftedByDepth = positions.map { _ in Int(drafts) }
            } else if let drafted, drafted > 0 {
                speculation.depth = Int((drafted / drafts).rounded())
            }
            return speculation
        }
    }

    struct TimeShare: Equatable, Codable {
        var name: String
        var seconds: Double
    }

    struct CacheDetail: Equatable, Codable {
        /// The latest request: whether its prompt came from the cache, from where, how many tokens, and the
        /// restore time.
        var hit: Bool?
        var source: String?
        var cachedTokens: Int?
        var restoreSeconds: Double?
        var missReason: String?
        /// The SSD (cold) tier: the latest request's hit and tokens, and its restore time.
        var ssdHit: Bool?
        var ssdCachedTokens: Int?
        var ssdRestoreSeconds: Double?
        /// Lifetime counts: prompts that found a cached prefix, and ones that found none.
        var hits: Int?
        var misses: Int?
        /// Entries kept, and the bytes they take in memory and on disk, with the disk limit.
        var entries: Int?
        var memoryBytes: Double?
        var diskBytes: Double?
        var diskLimitBytes: Double?
    }

    struct ToolParsing: Equatable, Codable {
        var clean = 0
        var fallback = 0
        var unknownTool = 0
        var malformed = 0
        var unclosed = 0

        var total: Int { clean + fallback }
        var cleanShare: Double? { total > 0 ? Double(clean) / Double(total) : nil }
    }

    /// Fills in what the engine didn't report from its finished requests.
    mutating func fill(from requests: [RequestStat]) {
        guard !requests.isEmpty else { return }
        let waits = requests.compactMap { $0.firstTokenMs ?? $0.prefillMs }.filter { $0 > 0 }.map { $0 / 1000 }
        if firstToken == nil, !waits.isEmpty {
            firstToken = Stats.percentile(waits, 0.5)
            if waits.count >= 5 { firstTokenSlow = Stats.percentile(waits, 0.95) }
        }
        if averagePromptTPS == nil {
            var tokens = 0, milliseconds = 0.0
            for request in requests {
                guard let time = request.prefillMs, time > 0, request.prompt > request.cached else { continue }
                tokens += request.prompt - request.cached
                milliseconds += time
            }
            if milliseconds > 0, tokens > 0 { averagePromptTPS = Double(tokens) * 1000 / milliseconds }
        }
        let totals = requests.compactMap(\.totalMs).filter { $0 > 0 }.map { $0 / 1000 }
        if requestLatency == nil, !totals.isEmpty { requestLatency = Stats.percentile(totals, 0.5) }
        if finishReasons.isEmpty {
            for request in requests where !request.finish.isEmpty { finishReasons[request.finish, default: 0] += 1 }
        }
    }
}

/// One named figure an engine reports beyond the common ones, such as "Context Pool  12.0 / 40.0 GiB".
struct EngineFigure: Equatable, Codable {
    let id: String
    var value: String
    var unit: String?
    var help: String
}

/// "0.42s", "12.3s", "2m 05s": a wait, short or long.
func shortDuration(_ seconds: Double) -> String {
    if seconds < 0.995 { return String(format: "%.0fms", seconds * 1000) }
    if seconds < 60 { return String(format: seconds < 10 ? "%.2fs" : "%.1fs", seconds) }
    if seconds < 3600 { return "\(Int(seconds) / 60)m \(String(format: "%02d", Int(seconds) % 60))s" }
    return "\(Int(seconds) / 3600)h \(String(format: "%02d", Int(seconds) % 3600 / 60))m"
}

/// Small statistics helpers.
enum Stats {
    /// The value below which the share `p` (0–1) of `values` falls, interpolated; nil for no values.
    static func percentile(_ values: [Double], _ p: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let position = max(0, min(1, p)) * Double(sorted.count - 1)
        let lower = Int(position.rounded(.down)), upper = min(sorted.count - 1, lower + 1)
        return sorted[lower] + (sorted[upper] - sorted[lower]) * (position - Double(lower))
    }
}

/// One kind of inference server the monitor can watch. To add an engine (llama.cpp, vLLM-MLX, Ollama…),
/// implement this protocol and register an instance in `EngineMonitor.engines`.
///
/// The monitor calls `poll()` on the main actor every refresh, then reads `snapshots`. An engine keeps
/// whatever state it needs between polls (open log files, process handles, previous counter values to turn
/// totals into rates) and should return quickly: slow work belongs in a detached task.
@MainActor
protocol InferenceEngine: AnyObject {
    /// A short, stable identifier, such as "kapitsa". Used in snapshot ids.
    var id: String { get }
    /// The name shown on server cards, such as "Kapitsa".
    var displayName: String { get }
    /// Refreshes this engine's view of its servers.
    func poll() async
    /// The servers this engine knows about, online or not.
    var snapshots: [ServerSnapshot] { get }
}

/// Asks a saved server that keeps not answering less and less often. A server that is switched off costs a
/// whole timeout each time it is asked, so after two misses in a row the gap doubles, up to 30 seconds.
struct PollBackoff {
    private var misses: [String: (count: Int, next: Date)] = [:]

    func isDue(_ key: String, now: Date = Date()) -> Bool { misses[key].map { now >= $0.next } ?? true }

    mutating func note(_ key: String, answered: Bool, now: Date = Date()) {
        guard !answered else { misses[key] = nil; return }
        let count = (misses[key]?.count ?? 0) + 1
        let wait = count < 3 ? 0 : min(30, pow(2, Double(count - 1)))
        misses[key] = (count, now.addingTimeInterval(wait))
    }

    /// Forgets servers that are no longer watched.
    mutating func keep(_ keys: Set<String>) { misses = misses.filter { keys.contains($0.key) } }
}

/// What an engine remembers about the ports on this machine where it looks for its server, so it stops asking
/// the ones that can't be its own: a port another engine's server (or something else altogether) answers on is
/// asked again after a minute, and a port nothing listens on every half minute. Without it every engine asked
/// every default port on every refresh, and each server was asked by all the engines ahead of its own.
struct PortMemory {
    /// How long a port that answers as something else is left alone, after two answers in a row.
    static let otherFor: TimeInterval = 60
    /// How long a port nothing listens on is left alone. It is still asked now and then: a port forwarded into a
    /// container by the firewall answers without showing in the kernel's list.
    static let silentFor: TimeInterval = 30

    private var next: [Int: Date] = [:]
    private var others: [Int: Int] = [:]
    /// Ports that answered as this engine's while the kernel didn't list them.
    private var unlisted: Set<Int> = []
    private var listening: Set<Int>?

    func isDue(_ port: Int, now: Date = Date()) -> Bool { next[port].map { now >= $0 } ?? true }

    /// The ports listened on now, where the system tells (nil on a Mac). A port that started or stopped being
    /// listened on is asked at once: a server just started there, or another took its place.
    mutating func see(listening now: Set<Int>?) {
        if let now, let before = listening {
            for port in now.symmetricDifference(before) { next[port] = nil; others[port] = nil }
        }
        listening = now
    }

    /// What the port answered: as this engine's server, as something else, or not at all.
    mutating func note(_ port: Int, reachable: Bool, identified: Bool, now: Date = Date()) {
        if identified {
            next[port] = nil
            others[port] = nil
            if listening?.contains(port) == false { unlisted.insert(port) }
        } else if reachable {
            // A server that is starting may answer oddly at first, so the first two answers are free.
            others[port, default: 0] += 1
            next[port] = others[port]! > 2 ? now.addingTimeInterval(Self.otherFor) : nil
        } else if let listening, !listening.contains(port), !unlisted.contains(port) {
            others[port] = nil
            next[port] = now.addingTimeInterval(Self.silentFor)
        } else {
            others[port] = nil
            next[port] = nil
        }
    }

    /// Forgets ports that are no longer looked at.
    mutating func keep(_ ports: Set<Int>) {
        next = next.filter { ports.contains($0.key) }
        others = others.filter { ports.contains($0.key) }
        unlisted.formIntersection(ports)
    }
}

/// Helpers for engines that speak the OpenAI-compatible HTTP API most local servers expose.
enum OpenAICompatible {
    /// The first model id `GET /v1/models` lists, or nil when the server doesn't answer.
    static func modelID(port: Int, apiKey: String = "") async -> String? {
        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/models") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1.5
        if !apiKey.isEmpty { request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        guard let (data, response) = try? await HTTPFetch.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = object["data"] as? [[String: Any]] else { return nil }
        return models.first?["id"] as? String
    }
}

/// A value handed to one other thread and read back after a semaphore says it is done, so never touched by two
/// threads at once.
final class SendableBox<Value>: @unchecked Sendable {
    var value: Value
    init(_ value: Value) { self.value = value }
}
