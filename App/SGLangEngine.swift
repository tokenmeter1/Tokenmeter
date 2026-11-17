import Foundation

/// SGLang (github.com/sgl-project/sglang): a CUDA serving engine, run with `python -m sglang.launch_server` or
/// `sglang serve`, default port 30000. It needs an NVIDIA (or AMD) GPU, so on a Mac it is only added by the address of
/// the machine running it; NVIDIA ships it for the DGX Spark.
///
/// - `GET /model_info` (`/get_model_info` before 2025; the API key when one is set): `model_path` and
///   `is_generation`, which only SGLang answers, so it names the server.
/// - `GET /metrics` (only with `--enable-metrics`): Prometheus series named `sglang:`: requests running and
///   waiting, the decode speed now, KV cache use, prompt, cached and generated token counters (counted when each
///   request finishes), finished and aborted requests, speculative decoding, and latency histograms.
/// - `GET /v1/loads` (2026 releases, without `--enable-metrics` too): each data-parallel rank's requests running and
///   waiting, decode speed, KV cache use and memory, as JSON with the version and the GPU's name.
/// - `GET /server_info` (`/get_server_info` before): the version, for servers that have neither of the two above.
///
/// Its token counters move only when requests finish, so live speed comes from its own decode speed (`gen_throughput`)
/// while requests run, never from the counters.
@MainActor
final class SGLangEngine: HTTPEngine {
    init() {
        super.init(kind: .sglang)
        derivesRates = false
    }

    override var keyHint: String { "Add the server's key (--api-key) to this engine." }

    nonisolated override func localCandidates() -> [LocalCandidate] {
        #if os(Linux)
        // Each running SGLang server on the ports it listens on, with the key from its command line; also 30000.
        return LocalServers.listening(where: Self.isServer) + [LocalCandidate(port: 30000)]
        #else
        // SGLang needs CUDA (or ROCm): there is none on a Mac to find.
        return []
        #endif
    }

    /// Whether a command line starts SGLang's server: `python -m sglang.launch_server …` or `sglang serve …`.
    nonisolated static func isServer(_ arguments: [String]) -> Bool {
        if arguments.contains("sglang.launch_server") || arguments.contains(where: { $0.hasSuffix("sglang/launch_server.py") }) { return true }
        guard let index = arguments.firstIndex(where: { $0 == "sglang" || $0.hasSuffix("/sglang") }) else { return false }
        return arguments.dropFirst(index + 1).first == "serve"
    }

    nonisolated override func read(_ target: EngineTarget) async -> EngineReading {
        var reading = EngineReading()
        let timeout: TimeInterval = target.isLocal ? 2 : 4
        guard var info = await EngineHTTP.get(target, "/model_info") else { return reading }
        reading.reachable = true
        if info.code == 404, let older = await EngineHTTP.get(target, "/get_model_info") { info = older }
        if info.denied {
            reading.denied = true
            return reading
        }
        guard info.ok, let modelInfo = info.json, Self.isModelInfo(modelInfo) else { return reading }
        async let metricsResponse = EngineHTTP.get(target, "/metrics", timeout: timeout)
        async let modelsResponse = EngineHTTP.get(target, "/v1/models")
        let metrics = await metricsResponse
        let prometheus = metrics?.ok == true && metrics?.text.contains("sglang:") == true ? metrics?.text : nil
        var loads: [String: Any]?
        var serverInfo: [String: Any]?
        if prometheus == nil, let answer = await EngineHTTP.get(target, "/v1/loads", timeout: timeout), answer.ok {
            loads = answer.json
        }
        if loads == nil {
            if let answer = await EngineHTTP.get(target, "/server_info", timeout: timeout), answer.ok {
                serverInfo = answer.json
            } else if let answer = await EngineHTTP.get(target, "/get_server_info", timeout: timeout), answer.ok {
                serverInfo = answer.json
            }
        }
        let models = await modelsResponse
        return Self.parse(modelInfo: modelInfo, metrics: prometheus, loads: loads, serverInfo: serverInfo,
                          models: models?.ok == true ? models?.json : nil)
    }

    nonisolated static func isModelInfo(_ json: [String: Any]) -> Bool {
        json["model_path"] is String && json["is_generation"] != nil
    }

    // MARK: Reading the answers

    /// Everything one poll learns. Separate from the HTTP so the tests can feed it sample answers.
    nonisolated static func parse(modelInfo: [String: Any], metrics text: String?, loads: [String: Any]?,
                                  serverInfo: [String: Any]?, models: [String: Any]?) -> EngineReading {
        var reading = EngineReading()
        reading.reachable = true
        guard isModelInfo(modelInfo) else { return reading }
        reading.identified = true
        let firstModel = (models?["data"] as? [[String: Any]])?.first
        reading.model = (firstModel?["id"] as? String ?? modelInfo["model_path"] as? String).map(shortModelName)
        reading.usableContext = JSONValue.int(firstModel?["max_model_len"])
        reading.version = loads?["version"] as? String ?? serverInfo?["version"] as? String
        if modelInfo["is_generation"] as? Bool == false {
            reading.warning = "This SGLang server serves an embedding model: it writes no tokens."
        }

        if let text, !text.isEmpty {
            fill(&reading, metrics: PrometheusText(text), firstModel: firstModel)
        } else if let ranks = loads?["loads"] as? [[String: Any]], !ranks.isEmpty {
            fill(&reading, loads: ranks, accelerator: loads?["accelerator"] as? String)
            reading.warning = reading.warning ?? "Start SGLang with --enable-metrics for token totals, Usage and latency."
        } else {
            reading.warning = reading.warning ?? "Start SGLang with --enable-metrics for live speed, token totals and Usage."
        }
        return reading
    }

    /// From `/metrics`.
    private nonisolated static func fill(_ reading: inout EngineReading, metrics: PrometheusText, firstModel: [String: Any]?) {
        reading.detailed = true
        // A queue's total sits under an empty "priority" label; with priority scheduling each priority has a series too.
        func total(_ name: String) -> Double? {
            let values = metrics.samples.filter { $0.name == name && ($0.labels["priority"] ?? "").isEmpty }.map(\.value)
            return values.isEmpty ? nil : values.reduce(0, +)
        }
        func int(_ name: String) -> Int? { metrics.sum(name).map { Int($0) } }
        if firstModel == nil, let name = metrics.label("model_name", prefix: "sglang:") { reading.model = shortModelName(name) }
        reading.usableContext = metrics.sum("sglang:context_len").map { Int($0) } ?? reading.usableContext
        reading.active = total("sglang:num_running_reqs").map { Int($0) }
        reading.waiting = total("sglang:num_queue_reqs").map { Int($0) }
        reading.generationTPS = (reading.active ?? 0) > 0 ? metrics.sum("sglang:gen_throughput") ?? 0 : 0
        reading.requests = int("sglang:num_requests_total")
        reading.promptTokens = int("sglang:prompt_tokens_total")
        reading.completionTokens = int("sglang:generation_tokens_total")
        reading.cachedTokens = int("sglang:cached_tokens_total")
        if let prompt = reading.promptTokens, prompt > 0, let cached = reading.cachedTokens {
            reading.cacheHitRate = Double(cached) / Double(prompt)
        } else {
            reading.cacheHitRate = metrics.sum("sglang:cache_hit_rate")
        }
        reading.contextUsedFraction = metrics.sum("sglang:token_usage")
        let memory = ["sglang:weight_memory_usage_gb", "sglang:kv_cache_memory_usage_gb", "sglang:graph_memory_usage_gb"]
            .compactMap { metrics.sum($0) }
        if !memory.isEmpty { reading.memoryUsedGB = memory.reduce(0, +) }

        if let length = metrics.sum("sglang:spec_accept_length"), length > 0 {
            reading.drafter = "speculative"
            reading.draftYield = length
            reading.extras.draftAcceptance = metrics.sum("sglang:spec_accept_rate").map { min(1, $0) }
        }
        reading.extras.firstToken = metrics.quantile(0.5, of: "sglang:time_to_first_token_seconds")
        reading.extras.firstTokenSlow = metrics.quantile(0.95, of: "sglang:time_to_first_token_seconds")
        reading.firstTokenSecondsTotal = metrics.sum("sglang:time_to_first_token_seconds_sum")
        reading.extras.interTokenLatency = metrics.quantile(0.5, of: "sglang:inter_token_latency_seconds")
            ?? metrics.quantile(0.5, of: "sglang:time_per_output_token_seconds")
        reading.extras.requestLatency = metrics.quantile(0.5, of: "sglang:e2e_request_latency_seconds")
        if let waits = metrics.sum("sglang:queue_time_seconds_count"), waits > 0, let waited = metrics.sum("sglang:queue_time_seconds_sum") {
            reading.extras.queueWait = waited / waits
        }
        reading.extras.preemptions = int("sglang:num_retracted_requests_total")

        if let capacity = metrics.sum("sglang:max_total_num_tokens"), capacity > 0 {
            reading.extras.figures.append(EngineFigure(id: "KV Capacity", value: compactTokens(Int(capacity)),
                                                       help: "Tokens SGLang's KV cache holds across every request at once."))
        }
        if let aborted = metrics.sum("sglang:num_aborted_requests_total"), aborted > 0 {
            reading.extras.figures.append(EngineFigure(id: "Aborted", value: "\(Int(aborted))",
                                                       help: "Requests SGLang stopped before they finished."))
        }
        if let utilization = metrics.sum("sglang:utilization"), utilization > 0 {
            reading.extras.figures.append(EngineFigure(id: "Scheduler Busy", value: String(format: "%.0f", min(1, utilization) * 100), unit: "%",
                                                       help: "How much of the time SGLang's scheduler is running the model."))
        }
    }

    /// From `/v1/loads`: one entry per data-parallel rank.
    private nonisolated static func fill(_ reading: inout EngineReading, loads: [[String: Any]], accelerator: String?) {
        reading.detailed = true
        func sum(_ key: String) -> Double? {
            let values = loads.compactMap { JSONValue.double($0[key]) }
            return values.isEmpty ? nil : values.reduce(0, +)
        }
        reading.active = sum("num_running_reqs").map { Int($0) }
        reading.waiting = sum("num_waiting_reqs").map { Int($0) }
        reading.generationTPS = (reading.active ?? 0) > 0 ? sum("gen_throughput") ?? 0 : 0
        reading.contextUsedFraction = loads.compactMap { JSONValue.double($0["token_usage"]) }.max()
        let hitRates = loads.compactMap { JSONValue.double($0["cache_hit_rate"]) }
        if !hitRates.isEmpty { reading.cacheHitRate = hitRates.reduce(0, +) / Double(hitRates.count) }
        let memory = loads.compactMap { $0["memory"] as? [String: Any] }
        if !memory.isEmpty {
            reading.memoryUsedGB = memory.map { rank in ["weight_gb", "kv_cache_gb", "graph_gb"].compactMap { JSONValue.double(rank[$0]) }.reduce(0, +) }
                .reduce(0, +)
        }
        if let length = loads.compactMap({ JSONValue.double(($0["speculative"] as? [String: Any])?["accept_length"]) }).max(), length > 0 {
            reading.drafter = "speculative"
            reading.draftYield = length
            reading.extras.draftAcceptance = loads.compactMap { JSONValue.double(($0["speculative"] as? [String: Any])?["accept_rate"]) }.max()
        }
        if let capacity = sum("max_total_num_tokens"), capacity > 0 {
            reading.extras.figures.append(EngineFigure(id: "KV Capacity", value: compactTokens(Int(capacity)),
                                                       help: "Tokens SGLang's KV cache holds across every request at once."))
        }
        if let accelerator, !accelerator.isEmpty {
            reading.extras.figures.append(EngineFigure(id: "GPU", value: accelerator, help: "The GPU SGLang runs on."))
        }
    }

    /// "Qwen3-32B" for a model served from the folder "/models/Qwen/Qwen3-32B"; a Hugging Face name such as
    /// "Qwen/Qwen3-32B" stays as it is.
    nonisolated static func shortModelName(_ name: String) -> String {
        name.hasPrefix("/") ? URL(fileURLWithPath: name).lastPathComponent : name
    }
}

/// Servers running on this machine whose command line says which engine they are, on each port they listen on, with
/// the API key from their command line (`--api-key`).
enum LocalServers {
    nonisolated static func listening(where matches: ([String]) -> Bool) -> [LocalCandidate] {
        #if os(Linux)
        var found: [LocalCandidate] = []
        for (port, pid) in SystemProcess.listeners() {
            guard let data = SystemFile.data("/proc/\(pid)/cmdline") else { continue }
            let arguments = data.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
            guard matches(arguments) else { continue }
            found.append(LocalCandidate(port: port, apiKey: StrataFamily.apiKey(in: arguments) ?? "", vouched: true))
        }
        return found.sorted { $0.port < $1.port }
        #else
        return []
        #endif
    }
}
