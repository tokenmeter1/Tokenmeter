import Foundation

/// vLLM (github.com/vllm-project/vllm), and vllm-mlx (github.com/waybarrios/vllm-mlx), its Apple Silicon port.
/// Both serve on port 8000 by default.
///
/// - vllm-mlx: `GET /health` names the model and engine type, and `GET /v1/status` (the API key when one is set)
///   gives requests running and waiting, totals since start, live generation and prompt speed, and Metal memory.
///   Started with a models config (several models, loaded on demand), `/v1/status` lists the models and which are
///   loaded instead; each loaded model gets a card with its memory, and there are no request or token figures.
/// - vLLM: `GET /metrics` (Prometheus) gives requests running and waiting (`vllm:num_requests_*`), prompt and
///   generation token counters, finished requests, KV cache use, prefix cache hits and speculative decoding
///   counters. Live speed comes from the token counters between polls. `GET /version` and `GET /v1/models` add
///   the version and the context length.
@MainActor
final class VLLMEngine: HTTPEngine {
    init() { super.init(kind: .vllm) }

    override var keyHint: String { "Add the server's key (--api-key) to this engine." }

    nonisolated override func localCandidates() -> [LocalCandidate] {
        [LocalCandidate(port: 8000, apiKey: ProcessInfo.processInfo.environment["VLLM_API_KEY"] ?? "")]
    }

    nonisolated override func read(_ target: EngineTarget) async -> EngineReading {
        var reading = EngineReading()
        guard let health = await EngineHTTP.get(target, "/health") else { return reading }
        reading.reachable = true
        if let json = health.json, json["model_loaded"] != nil, json["engine_type"] != nil, json["engine_pool"] == nil {
            return await readMLX(target, health: json)
        }
        // vLLM's own /health is an empty 200 (503 while its engine is dead); its /metrics names every series vllm:.
        guard health.ok || health.code == 503, health.json == nil else { return reading }
        async let metricsResponse = EngineHTTP.get(target, "/metrics", timeout: target.isLocal ? 2 : 4)
        async let versionResponse = EngineHTTP.get(target, "/version")
        async let modelResponse = EngineHTTP.firstModel(target)
        guard let response = await metricsResponse else { return reading }
        if response.denied {
            reading.denied = true
            return reading
        }
        let metrics = PrometheusText(response.text)
        guard response.ok, metrics.has(prefix: "vllm:") else { return reading }
        reading.identified = true
        reading.detailed = true
        reading.loading = health.code == 503
        if reading.loading { reading.warning = "vLLM's /health reports its engine isn't healthy." }
        reading.version = await versionResponse?.json?["version"] as? String
        let model = await modelResponse
        reading.model = metrics.label("model_name", prefix: "vllm:") ?? model?.id
        reading.usableContext = model?.context
        reading.startedAt = metrics.sum("process_start_time_seconds").map { Date(timeIntervalSince1970: $0) }

        reading.active = metrics.sum("vllm:num_requests_running").map { Int($0) }
        reading.waiting = metrics.sum("vllm:num_requests_waiting").map { Int($0) }
        reading.requests = metrics.sum("vllm:request_success_total").map { Int($0) }
        reading.promptTokens = metrics.sum("vllm:prompt_tokens_total").map { Int($0) }
        reading.completionTokens = metrics.sum("vllm:generation_tokens_total").map { Int($0) }
        // KV cache use: vllm:kv_cache_usage_perc since v0.10, vllm:gpu_cache_usage_perc before (both 0–1).
        reading.contextUsedFraction = metrics.sum("vllm:kv_cache_usage_perc") ?? metrics.sum("vllm:gpu_cache_usage_perc")
        if let hits = metrics.sum("vllm:prefix_cache_hits_total") {
            reading.cachedTokens = Int(hits)
            if let queries = metrics.sum("vllm:prefix_cache_queries_total"), queries > 0 { reading.cacheHitRate = hits / queries }
        } else if let rate = metrics.sum("vllm:gpu_prefix_cache_hit_rate") {
            reading.cacheHitRate = rate
        }
        if let drafts = metrics.sum("vllm:spec_decode_num_drafts_total"), drafts > 0 {
            reading.drafter = "speculative"
            let accepted = metrics.sum("vllm:spec_decode_num_accepted_tokens_total") ?? 0
            reading.draftYield = 1 + accepted / drafts
            if let drafted = metrics.sum("vllm:spec_decode_num_draft_tokens_total"), drafted > 0 {
                reading.extras.draftAcceptance = min(1, accepted / drafted)
            }
            reading.extras.speculation = EngineExtras.Speculation.counters(
                drafts: drafts, drafted: metrics.sum("vllm:spec_decode_num_draft_tokens_total"), accepted: accepted,
                byPosition: metrics.byLabel("position", of: "vllm:spec_decode_num_accepted_tokens_per_pos_total"))
        }
        // The gap between two tokens of a reply, and a request's whole time from arrival to its last token.
        reading.extras.interTokenLatency = metrics.quantile(0.5, of: "vllm:inter_token_latency_seconds")
            ?? metrics.quantile(0.5, of: "vllm:time_per_output_token_seconds")
            ?? metrics.quantile(0.5, of: "vllm:request_time_per_output_token_seconds")
        reading.extras.requestLatency = metrics.quantile(0.5, of: "vllm:e2e_request_latency_seconds")
        // KV cache size in tokens, prompts that found their prefix in an offloaded (CPU or disk) cache, and
        // requests turned away or held back.
        if let blocks = metrics.label("num_gpu_blocks", of: "vllm:cache_config_info").flatMap(Double.init),
           let size = metrics.label("block_size", of: "vllm:cache_config_info").flatMap(Double.init), blocks * size > 0 {
            reading.extras.figures.append(EngineFigure(id: "KV Capacity", value: compactTokens(Int(blocks * size)),
                                                       help: "Tokens vLLM's KV cache holds across every request at once."))
        }
        if let queries = metrics.sum("vllm:external_prefix_cache_queries_total"), queries > 0 {
            let hits = metrics.sum("vllm:external_prefix_cache_hits_total") ?? 0
            reading.extras.figures.append(EngineFigure(id: "Offload Cache Hit", value: String(format: "%.0f", hits / queries * 100), unit: "%",
                                                       help: "Share of prompt tokens found in the offloaded (CPU or disk) KV cache."))
        }
        if let rejected = metrics.sum("vllm:admission_rejections_total"), rejected > 0 {
            reading.extras.figures.append(EngineFigure(id: "Rejected", value: "\(Int(rejected))",
                                                       help: "Requests vLLM turned away at admission."))
        }
        if let corrupted = metrics.sum("vllm:corrupted_requests_total"), corrupted > 0 {
            reading.extras.figures.append(EngineFigure(id: "Corrupted", value: "\(Int(corrupted))",
                                                       help: "Requests that produced NaN or otherwise corrupted output."))
        }
        if let asleep = metrics.sum("vllm:engine_sleep_state"), asleep > 0 {
            reading.warning = reading.warning ?? "vLLM's engine is asleep: its weights or KV cache are offloaded until it wakes."
        }

        // Latency histograms: time to first token, time in the queue, and the engine's reading and writing clocks.
        reading.extras.firstToken = metrics.quantile(0.5, of: "vllm:time_to_first_token_seconds")
        reading.extras.firstTokenSlow = metrics.quantile(0.95, of: "vllm:time_to_first_token_seconds")
        if let waits = metrics.sum("vllm:request_queue_time_seconds_count"), waits > 0,
           let waited = metrics.sum("vllm:request_queue_time_seconds_sum") {
            reading.extras.queueWait = waited / waits
        }
        reading.promptSeconds = metrics.sum("vllm:request_prefill_time_seconds_sum")
        reading.decodeSeconds = metrics.sum("vllm:request_decode_time_seconds_sum")
        reading.firstTokenSecondsTotal = metrics.sum("vllm:time_to_first_token_seconds_sum")
        // How requests ended, evictions for KV cache, and tokens handled per engine step.
        reading.extras.finishReasons = metrics.byLabel("finished_reason", of: "vllm:request_success_total")
            .mapValues { Int($0) }.filter { $0.value > 0 }
        reading.extras.preemptions = metrics.sum("vllm:num_preemptions_total").map { Int($0) }
        if let steps = metrics.sum("vllm:iteration_tokens_total_count"), steps > 0,
           let tokens = metrics.sum("vllm:iteration_tokens_total_sum") {
            reading.extras.batchSize = tokens / steps
            reading.extras.batchUnit = "tok/step"
        }
        return reading
    }

    private nonisolated func readMLX(_ target: EngineTarget, health: [String: Any]) async -> EngineReading {
        var reading = EngineReading()
        reading.reachable = true
        reading.identified = true
        reading.model = (health["model_name"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent }
        if health["status"] as? String == "unhealthy" { reading.warning = "vllm-mlx couldn't load its model." }
        guard let response = await EngineHTTP.get(target, "/v1/status", timeout: target.isLocal ? 2 : 4) else { return reading }
        if response.denied {
            reading.denied = true
            return reading
        }
        guard response.ok, let json = response.json else { return reading }
        reading.detailed = true
        if let manager = json["model_manager"] as? [String: Any] {
            if let budget = JSONValue.double(manager["memory_budget_gb"]) { reading.memoryBudgetGB = budget }
            reading.model = "vllm-mlx"
            reading.warning = "vllm-mlx gives no speed, request or token figures while it serves several models."
            for model in manager["models"] as? [[String: Any]] ?? [] {
                guard let id = model["id"] as? String, let state = model["status"] as? String,
                      ["loaded", "loading", "preempting"].contains(state) else { continue }
                var card = reading.forModel(URL(fileURLWithPath: id).lastPathComponent, key: id)
                card.loading = state == "loading"
                card.memoryUsedGB = JSONValue.double(model["memory_gb"])
                reading.perModel.append(card)
            }
            if reading.perModel.isEmpty { reading.warning = "No model loaded yet: vllm-mlx loads one on its first request." }
            return reading
        }
        if let model = json["model"] as? String { reading.model = URL(fileURLWithPath: model).lastPathComponent }
        if json["status"] as? String == "not_loaded" {
            reading.warning = "No model loaded yet: vllm-mlx loads it on the first request."
        }
        if let budget = JSONValue.double(JSONValue.at(json, "model_manager.memory_budget_gb")) { reading.memoryBudgetGB = budget }
        if let uptime = JSONValue.double(json["uptime_s"]) { reading.startedAt = Date().addingTimeInterval(-uptime) }
        reading.active = JSONValue.int(json["num_running"])
        reading.waiting = JSONValue.int(json["num_waiting"])
        reading.requests = JSONValue.int(json["total_requests_processed"])
        reading.promptTokens = JSONValue.int(json["total_prompt_tokens"])
        reading.completionTokens = JSONValue.int(json["total_completion_tokens"])
        reading.generationTPS = JSONValue.double(json["generation_tps"])
        reading.promptTPS = JSONValue.double(json["prompt_tps"])
        reading.memoryUsedGB = JSONValue.double(JSONValue.at(json, "metal.active_memory_gb"))
        if let cache = json["cache"] as? [String: Any] {
            reading.cacheHitRate = JSONValue.double(cache["hit_rate"]) ?? JSONValue.double(cache["cache_hit_rate"])
            reading.cachedTokens = JSONValue.int(cache["tokens_saved"])
        }
        if JSONValue.at(json, "mtp.enabled") as? Bool == true { reading.drafter = "MTP" }
        return reading
    }
}
