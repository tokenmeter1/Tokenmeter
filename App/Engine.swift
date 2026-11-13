import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The engine-neutral picture of one inference server at one moment. Every engine fills in what it can
/// measure and leaves the rest nil, and the dashboard shows a dash for whatever is missing.
struct ServerSnapshot: Identifiable, Equatable {
    enum Status: Equatable {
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

    /// The base URL clients send OpenAI-style requests to.
    var apiURL: String {
        "http://\(host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host):\(port)/v1"
    }

    /// Names this card across restarts: the engine entry and port (unlike `id`, which holds the instance id of a
    /// Kapitsa server), and the model for a server with a card per model. A card's place and colour are saved
    /// under it.
    var placeKey: String {
        "\(id.split(separator: ":").first ?? Substring(id)):\(port)" + (cardKey.map { ":\($0)" } ?? "")
    }
}

/// The figures only some engines report. Each is nil (or empty) unless the engine gives it, or it can be worked
/// out from the engine's finished requests.
struct EngineExtras: Equatable {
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
    /// Whatever else an engine reports that has no field above, as named figures shown after them.
    var figures: [EngineFigure] = []

    /// Fills in what the engine didn't report from its finished requests.
    mutating func fill(from requests: [RequestStat]) {
        guard !requests.isEmpty else { return }
        let waits = requests.compactMap(\.prefillMs).filter { $0 > 0 }.map { $0 / 1000 }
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

/// Helpers for engines that speak the OpenAI-compatible HTTP API most local servers expose.
enum OpenAICompatible {
    /// The first model id `GET /v1/models` lists, or nil when the server doesn't answer.
    static func modelID(port: Int, apiKey: String = "") async -> String? {
        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/models") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1.5
        if !apiKey.isEmpty { request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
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
