import Foundation

/// TensorRT-LLM's `trtllm-serve` (github.com/NVIDIA/TensorRT-LLM): NVIDIA's own serving engine, default port 8000
/// (NVIDIA's DGX Spark guides start it on 8355). It needs an NVIDIA GPU, so on a Mac it is only added by the address of
/// the machine running it.
///
/// - `GET /v1/models`: the model, with `"owned_by": "tensorrt_llm"`, which names the server.
/// - `GET /version`: its version.
/// - `GET /prometheus/metrics` (only with `return_perf_metrics: true` in its `--extra_llm_api_options` file):
///   Prometheus series named `trtllm_`: requests running and waiting, finished requests by reason, prompt and generated
///   token counters (counted when each request finishes), KV cache use and hits, the GPU memory it holds, the latest
///   engine step's batch and length, speculative decoding, and latency histograms.
/// - `GET /metrics` (JSON, only with `enable_iter_perf_stats: true`): the engine steps since the last call, each with
///   requests running and waiting, tokens read and decoded, its length and the KV cache. A call drains them, so it is
///   read only when the Prometheus series aren't there (they are fed from the same steps).
///
/// Live speed comes from the engine steps: tokens decoded per step over the step's length.
@MainActor
final class TensorRTEngine: HTTPEngine {
    init() {
        super.init(kind: .tensorrt)
        derivesRates = false
    }

    nonisolated override func localCandidates() -> [LocalCandidate] {
        #if os(Linux)
        // Each running trtllm-serve on the ports it listens on; also 8000 and 8355 (NVIDIA's DGX Spark guides).
        return LocalServers.listening(where: Self.isServer) + [LocalCandidate(port: 8000), LocalCandidate(port: 8355)]
        #else
        // TensorRT-LLM needs CUDA: there is none on a Mac to find.
        return []
        #endif
    }

    nonisolated static func isServer(_ arguments: [String]) -> Bool {
        arguments.prefix(3).contains { URL(fileURLWithPath: $0).lastPathComponent == "trtllm-serve" }
    }

    nonisolated override func read(_ target: EngineTarget) async -> EngineReading {
        var reading = EngineReading()
        guard let models = await EngineHTTP.get(target, "/v1/models") else { return reading }
        reading.reachable = true
        if models.denied {
            reading.denied = true
            return reading
        }
        guard models.ok, let json = models.json, Self.isTensorRT(json) else { return reading }
        // A read of /metrics waits up to 2 seconds for engine steps.
        let timeout: TimeInterval = target.isLocal ? 3.5 : 5
        async let versionResponse = EngineHTTP.get(target, "/version")
        async let prometheusResponse = EngineHTTP.get(target, "/prometheus/metrics", timeout: timeout)
        var prometheus = await prometheusResponse
        if prometheus?.ok != true || prometheus?.text.contains("trtllm_") != true { prometheus = nil }
        var steps: [[String: Any]]?
        if prometheus == nil, let answer = await EngineHTTP.get(target, "/metrics", timeout: timeout), answer.ok {
            steps = answer.jsonArray
        }
        let version = await versionResponse
        return Self.parse(models: json, version: version?.ok == true ? version?.json : nil, metrics: prometheus?.text, steps: steps)
    }

    nonisolated static func isTensorRT(_ models: [String: Any]) -> Bool {
        ((models["data"] as? [[String: Any]])?.first?["owned_by"] as? String) == "tensorrt_llm"
    }

    // MARK: Reading the answers

    /// Everything one poll learns. Separate from the HTTP so the tests can feed it sample answers.
    nonisolated static func parse(models: [String: Any], version: [String: Any]?, metrics text: String?, steps: [[String: Any]]?) -> EngineReading {
        var reading = EngineReading()
        reading.reachable = true
        guard isTensorRT(models) else { return reading }
        reading.identified = true
        let firstModel = (models["data"] as? [[String: Any]])?.first
        reading.model = (firstModel?["id"] as? String).map(SGLangEngine.shortModelName)
        reading.version = version?["version"] as? String

        if let text, !text.isEmpty {
            fill(&reading, metrics: PrometheusText(text))
        } else if let steps, !steps.isEmpty {
            fill(&reading, steps: steps)
            reading.warning = "Add return_perf_metrics: true to TensorRT-LLM's --extra_llm_api_options file for token totals, Usage and latency."
        } else if steps != nil {
            reading.warning = "TensorRT-LLM reports live figures only while it works, with enable_iter_perf_stats: true in its --extra_llm_api_options file (and return_perf_metrics: true for token totals)."
        } else {
            reading.warning = "Add enable_iter_perf_stats: true and return_perf_metrics: true to TensorRT-LLM's --extra_llm_api_options file for live figures and token totals."
        }
        return reading
    }

    /// From `/prometheus/metrics`.
    private nonisolated static func fill(_ reading: inout EngineReading, metrics: PrometheusText) {
        reading.detailed = true
        func int(_ name: String) -> Int? { metrics.sum(name).map { Int($0) } }
        func largest(_ name: String) -> Double? { metrics.samples.filter { $0.name == name }.map(\.value).max() }
        reading.model = reading.model ?? metrics.label("model_name", prefix: "trtllm_").map(SGLangEngine.shortModelName)
        reading.active = int("trtllm_num_requests_running")
        reading.waiting = int("trtllm_num_requests_waiting")
        reading.slots = int("trtllm_max_num_active_requests")
        let outcomes = metrics.byLabel("finished_reason", of: "trtllm_request_success_total")
        reading.requests = int("trtllm_request_success_total") ?? int("trtllm_num_requests_completed_total")
        reading.extras.finishReasons = outcomes.mapValues { Int($0) }.filter { $0.value > 0 }
        reading.promptTokens = int("trtllm_prompt_tokens_total")
        reading.completionTokens = int("trtllm_generation_tokens_total")
        reading.contextUsedFraction = largest("trtllm_kv_cache_utilization").map { $0 > 1 ? $0 / 100 : $0 }
        reading.cacheHitRate = largest("trtllm_kv_cache_hit_rate").map { $0 > 1 ? $0 / 100 : $0 }
        reading.memoryUsedGB = metrics.sum("trtllm_gpu_memory_usage_bytes").map { $0 / 1_073_741_824 }

        // Speed now: the latest engine step's decoding requests, tokens each, over its length.
        if (reading.active ?? 0) > 0, let decoding = metrics.sum("trtllm_num_generation_requests"),
           let length = metrics.sum("trtllm_iteration_latency_seconds"), length > 0 {
            reading.generationTPS = decoding * (metrics.sum("trtllm_avg_decoded_tokens_per_iter") ?? 1) / length
        } else if reading.active != nil {
            reading.generationTPS = 0
        }

        if let drafted = metrics.sum("trtllm_spec_decode_num_draft_tokens_total"), drafted > 0 {
            reading.drafter = "speculative"
            reading.extras.draftAcceptance = min(1, (metrics.sum("trtllm_spec_decode_num_accepted_tokens_total") ?? 0) / drafted)
            reading.draftYield = metrics.sum("trtllm_spec_decode_acceptance_length")
        }
        reading.extras.firstToken = metrics.quantile(0.5, of: "trtllm_time_to_first_token_seconds")
        reading.extras.firstTokenSlow = metrics.quantile(0.95, of: "trtllm_time_to_first_token_seconds")
        reading.extras.interTokenLatency = metrics.quantile(0.5, of: "trtllm_time_per_output_token_seconds")
        reading.extras.requestLatency = metrics.quantile(0.5, of: "trtllm_e2e_request_latency_seconds")
        if let waits = metrics.sum("trtllm_request_queue_time_seconds_count"), waits > 0,
           let waited = metrics.sum("trtllm_request_queue_time_seconds_sum") {
            reading.extras.queueWait = waited / waits
        }
        reading.firstTokenSecondsTotal = metrics.sum("trtllm_time_to_first_token_seconds_sum")
        reading.promptSeconds = metrics.sum("trtllm_request_prefill_time_seconds_sum")
        reading.decodeSeconds = metrics.sum("trtllm_request_decode_time_seconds_sum")
        if let blocks = metrics.sum("trtllm_kv_cache_max_blocks"), let size = metrics.sum("trtllm_kv_cache_tokens_per_block"), blocks * size > 0 {
            reading.extras.figures.append(EngineFigure(id: "KV Capacity", value: compactTokens(Int(blocks * size)),
                                                       help: "Tokens TensorRT-LLM's KV cache holds across every request at once."))
        }
    }

    /// From the JSON `/metrics`: the engine steps since the last read, oldest first.
    private nonisolated static func fill(_ reading: inout EngineReading, steps: [[String: Any]]) {
        reading.detailed = true
        guard let latest = steps.last else { return }
        reading.active = JSONValue.int(latest["numActiveRequests"])
        reading.waiting = JSONValue.int(latest["numQueuedRequests"])
        reading.slots = JSONValue.int(latest["maxNumActiveRequests"])
        reading.memoryUsedGB = JSONValue.double(latest["gpuMemUsage"]).map { $0 / 1_073_741_824 }
        if let kv = latest["kvCacheStats"] as? [String: Any] {
            if let used = JSONValue.double(kv["usedNumBlocks"]), let total = JSONValue.double(kv["maxNumBlocks"]), total > 0 {
                reading.contextUsedFraction = used / total
                if let size = JSONValue.double(kv["tokensPerBlock"]), size > 0 {
                    reading.extras.figures.append(EngineFigure(id: "KV Capacity", value: compactTokens(Int(total * size)),
                                                               help: "Tokens TensorRT-LLM's KV cache holds across every request at once."))
                }
            }
            reading.cacheHitRate = JSONValue.double(kv["cacheHitRate"])
        }
        // Speed over the steps read: the tokens they decoded and read, over the time they took.
        var decoded = 0.0, read = 0.0, seconds = 0.0
        for step in steps {
            guard let length = JSONValue.double(step["iterLatencyMS"]), length > 0 else { continue }
            seconds += length / 1000
            let batch = step["inflightBatchingStats"] as? [String: Any]
            decoded += (JSONValue.double(batch?["numGenRequests"]) ?? 0) * (JSONValue.double(batch?["avgNumDecodedTokensPerIter"]) ?? 1)
            read += JSONValue.double(batch?["numCtxTokens"]) ?? 0
        }
        if seconds > 0 {
            reading.generationTPS = decoded / seconds
            reading.promptTPS = read / seconds
        }
        if let spec = latest["specDecodingStats"] as? [String: Any], let drafted = JSONValue.double(spec["numDraftTokens"]), drafted > 0 {
            reading.drafter = "speculative"
            reading.extras.draftAcceptance = min(1, (JSONValue.double(spec["numAcceptedTokens"]) ?? 0) / drafted)
            reading.draftYield = JSONValue.double(spec["acceptanceLength"])
        }
    }
}
