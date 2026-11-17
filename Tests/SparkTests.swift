import Foundation

/// DGX Spark: SGLang and TensorRT-LLM answers, the GB10's shared memory, and the name of an Arm processor.
extension Tests {
    static func spark() {
        sglang()
        tensorrt()
        #if os(Linux)
        sparkHardware()
        #endif
    }

    static func sglang() {
        // From SGLang's /model_info, /v1/models and /metrics (observability/metrics_collector.py).
        let info: [String: Any] = ["model_path": "/models/Qwen/Qwen3-30B-A3B-FP8", "tokenizer_path": "/models/Qwen/Qwen3-30B-A3B-FP8",
                                   "is_generation": true, "weight_version": "default"]
        let models: [String: Any] = ["object": "list", "data": [["id": "Qwen/Qwen3-30B-A3B-FP8", "object": "model", "owned_by": "sglang",
                                                                 "max_model_len": 40960] as [String: Any]]]
        let metrics = """
        # TYPE sglang:num_running_reqs gauge
        sglang:num_running_reqs{engine_type="unified",model_name="Qwen/Qwen3-30B-A3B-FP8",priority="",tp_rank="0"} 3.0
        sglang:num_running_reqs{engine_type="unified",model_name="Qwen/Qwen3-30B-A3B-FP8",priority="1",tp_rank="0"} 2.0
        sglang:num_running_reqs{engine_type="unified",model_name="Qwen/Qwen3-30B-A3B-FP8",priority="2",tp_rank="0"} 1.0
        sglang:num_queue_reqs{engine_type="unified",model_name="Qwen/Qwen3-30B-A3B-FP8",priority="",tp_rank="0"} 2.0
        sglang:gen_throughput{engine_type="unified",model_name="Qwen/Qwen3-30B-A3B-FP8",tp_rank="0"} 61.5
        sglang:token_usage{engine_type="unified",model_name="Qwen/Qwen3-30B-A3B-FP8",tp_rank="0"} 0.25
        sglang:context_len{engine_type="unified",model_name="Qwen/Qwen3-30B-A3B-FP8",tp_rank="0"} 40960.0
        sglang:max_total_num_tokens{engine_type="unified",model_name="Qwen/Qwen3-30B-A3B-FP8",tp_rank="0"} 524288.0
        sglang:prompt_tokens_total{is_streaming="true",model_name="Qwen/Qwen3-30B-A3B-FP8"} 9000.0
        sglang:prompt_tokens_total{is_streaming="false",model_name="Qwen/Qwen3-30B-A3B-FP8"} 1000.0
        sglang:generation_tokens_total{is_streaming="true",model_name="Qwen/Qwen3-30B-A3B-FP8"} 2500.0
        sglang:cached_tokens_total{cache_source="device",model_name="Qwen/Qwen3-30B-A3B-FP8"} 3000.0
        sglang:cached_tokens_total{cache_source="host",model_name="Qwen/Qwen3-30B-A3B-FP8"} 1000.0
        sglang:num_requests_total{is_streaming="true",model_name="Qwen/Qwen3-30B-A3B-FP8"} 12.0
        sglang:num_aborted_requests_total{model_name="Qwen/Qwen3-30B-A3B-FP8"} 1.0
        sglang:spec_accept_length{model_name="Qwen/Qwen3-30B-A3B-FP8",tp_rank="0"} 2.5
        sglang:spec_accept_rate{model_name="Qwen/Qwen3-30B-A3B-FP8",tp_rank="0"} 0.6
        sglang:weight_memory_usage_gb{model_name="Qwen/Qwen3-30B-A3B-FP8",tp_rank="0"} 30.0
        sglang:kv_cache_memory_usage_gb{model_name="Qwen/Qwen3-30B-A3B-FP8",tp_rank="0"} 50.0
        sglang:time_to_first_token_seconds_bucket{le="0.1",model_name="m"} 0.0
        sglang:time_to_first_token_seconds_bucket{le="0.5",model_name="m"} 10.0
        sglang:time_to_first_token_seconds_bucket{le="+Inf",model_name="m"} 12.0
        sglang:time_to_first_token_seconds_sum{model_name="m"} 4.0
        sglang:time_to_first_token_seconds_count{model_name="m"} 12.0
        sglang:queue_time_seconds_sum{model_name="m"} 1.5
        sglang:queue_time_seconds_count{model_name="m"} 12.0
        """
        let reading = SGLangEngine.parse(modelInfo: info, metrics: metrics, loads: nil, serverInfo: ["version": "0.5.4"], models: models)
        expect(reading.identified && reading.detailed, "SGLang identified")
        equal(reading.model, "Qwen/Qwen3-30B-A3B-FP8", "SGLang model")
        equal(reading.version, "0.5.4", "SGLang version")
        equal(reading.usableContext, 40960, "SGLang context")
        equal(reading.active, 3, "running: the total, not each priority again")
        equal(reading.waiting, 2, "waiting")
        equal(reading.generationTPS, 61.5, "decode speed while running")
        equal(reading.promptTokens, 10000, "prompt tokens, streaming or not")
        equal(reading.completionTokens, 2500, "generated")
        equal(reading.cachedTokens, 4000, "cached from every source")
        equal(reading.cacheHitRate, 0.4, "cache share")
        equal(reading.requests, 12, "requests")
        equal(reading.contextUsedFraction, 0.25, "KV use")
        equal(reading.memoryUsedGB, 80, "weights and KV cache")
        equal(reading.draftYield, 2.5, "accept length")
        equal(reading.extras.draftAcceptance, 0.6, "accept rate")
        equal(reading.extras.queueWait, 0.125, "queue wait")
        expect(reading.extras.firstToken.map { $0 > 0.1 && $0 < 0.5 } == true, "first token median")
        let figures = Dictionary(uniqueKeysWithValues: reading.extras.figures.map { ($0.id, $0.value) })
        equal(figures["KV Capacity"], "524K", "KV capacity")
        equal(figures["Aborted"], "1", "aborted")
        expect(reading.warning == nil, "no hint with metrics")

        // Idle: the last speed it measured isn't live.
        let idle = SGLangEngine.parse(modelInfo: info, metrics: metrics.replacingOccurrences(of: "} 3.0", with: "} 0.0"), loads: nil, serverInfo: nil, models: models)
        equal(idle.generationTPS, 0, "no speed while idle")

        // Without --enable-metrics, from /v1/loads.
        let loads: [String: Any] = ["version": "0.5.9", "accelerator": "NVIDIA GB10", "num_accelerators": 1, "loads": [
            ["dp_rank": 0, "num_running_reqs": 2, "num_waiting_reqs": 1, "token_usage": 0.5, "gen_throughput": 40.0, "cache_hit_rate": 0.3,
             "max_total_num_tokens": 100000, "memory": ["weight_gb": 20.0, "kv_cache_gb": 30.0, "graph_gb": 1.0, "token_capacity": 100000] as [String: Any]] as [String: Any],
        ] as [[String: Any]]]
        let light = SGLangEngine.parse(modelInfo: info, metrics: nil, loads: loads, serverInfo: nil, models: nil)
        expect(light.identified && light.detailed, "loads count as detail")
        equal(light.model, "Qwen3-30B-A3B-FP8", "model from its path")
        equal(light.version, "0.5.9", "version from loads")
        equal(light.active, 2, "loads running")
        equal(light.waiting, 1, "loads waiting")
        equal(light.generationTPS, 40, "loads speed")
        equal(light.memoryUsedGB, 51, "loads memory")
        equal(light.promptTokens, nil, "no totals without metrics")
        expect(light.warning?.contains("--enable-metrics") == true, "hint to enable metrics")
        let lightFigures = Dictionary(uniqueKeysWithValues: light.extras.figures.map { ($0.id, $0.value) })
        equal(lightFigures["GPU"], "NVIDIA GB10", "accelerator")

        // Not SGLang: vLLM's or anyone's /model_info without its fields.
        expect(!SGLangEngine.parse(modelInfo: ["id": "x"], metrics: nil, loads: nil, serverInfo: nil, models: nil).identified, "not SGLang")
        expect(SGLangEngine.isServer(["/usr/bin/python3", "-m", "sglang.launch_server", "--model-path", "x", "--port", "30000"]), "launch_server")
        expect(SGLangEngine.isServer(["/home/u/.venv/bin/sglang", "serve", "--model-path", "x"]), "sglang serve")
        expect(!SGLangEngine.isServer(["python3", "-m", "vllm.entrypoints.openai.api_server"]), "not vLLM")
    }

    static func tensorrt() {
        // From trtllm-serve's /v1/models (ModelCard owned_by "tensorrt_llm") and /prometheus/metrics (metrics/collector.py).
        let models: [String: Any] = ["object": "list", "data": [["id": "/models/nvidia/Llama-3.1-8B-Instruct-FP4", "object": "model",
                                                                 "created": 1_700_000_000, "owned_by": "tensorrt_llm"] as [String: Any]]]
        let metrics = """
        trtllm_num_requests_running{engine_type="trtllm",model_name="nvidia/Llama-3.1-8B-Instruct-FP4"} 2.0
        trtllm_num_requests_waiting{engine_type="trtllm",model_name="nvidia/Llama-3.1-8B-Instruct-FP4"} 1.0
        trtllm_max_num_active_requests{engine_type="trtllm",model_name="nvidia/Llama-3.1-8B-Instruct-FP4"} 64.0
        trtllm_request_success_total{engine_type="trtllm",finished_reason="stop",model_name="nvidia/Llama-3.1-8B-Instruct-FP4"} 7.0
        trtllm_request_success_total{engine_type="trtllm",finished_reason="length",model_name="nvidia/Llama-3.1-8B-Instruct-FP4"} 1.0
        trtllm_prompt_tokens_total{engine_type="trtllm",model_name="nvidia/Llama-3.1-8B-Instruct-FP4"} 8000.0
        trtllm_generation_tokens_total{engine_type="trtllm",model_name="nvidia/Llama-3.1-8B-Instruct-FP4"} 1600.0
        trtllm_kv_cache_utilization{dp_rank="0",engine_type="trtllm",model_name="m"} 0.3
        trtllm_kv_cache_hit_rate{dp_rank="0",engine_type="trtllm",model_name="m"} 0.5
        trtllm_kv_cache_max_blocks{dp_rank="0",engine_type="trtllm",model_name="m"} 1000.0
        trtllm_kv_cache_tokens_per_block{dp_rank="0",engine_type="trtllm",model_name="m"} 32.0
        trtllm_gpu_memory_usage_bytes{engine_type="trtllm",model_name="m"} 10737418240.0
        trtllm_num_generation_requests{engine_type="trtllm",model_name="m"} 2.0
        trtllm_iteration_latency_seconds{engine_type="trtllm",model_name="m"} 0.02
        trtllm_avg_decoded_tokens_per_iter{engine_type="trtllm",model_name="m"} 1.5
        trtllm_request_queue_time_seconds_sum{engine_type="trtllm",model_name="m"} 0.8
        trtllm_request_queue_time_seconds_count{engine_type="trtllm",model_name="m"} 8.0
        trtllm_request_prefill_time_seconds_sum{engine_type="trtllm",model_name="m"} 2.0
        trtllm_request_decode_time_seconds_sum{engine_type="trtllm",model_name="m"} 20.0
        """
        let reading = TensorRTEngine.parse(models: models, version: ["version": "1.2.0"], metrics: metrics, steps: nil)
        expect(reading.identified && reading.detailed, "TensorRT-LLM identified")
        equal(reading.model, "Llama-3.1-8B-Instruct-FP4", "TensorRT-LLM model")
        equal(reading.version, "1.2.0", "TensorRT-LLM version")
        equal(reading.active, 2, "running")
        equal(reading.waiting, 1, "waiting")
        equal(reading.slots, 64, "most at once")
        equal(reading.requests, 8, "finished requests")
        equal(reading.extras.finishReasons, ["stop": 7, "length": 1], "finish reasons")
        equal(reading.promptTokens, 8000, "prompt")
        equal(reading.completionTokens, 1600, "generated")
        equal(reading.contextUsedFraction, 0.3, "KV use")
        equal(reading.cacheHitRate, 0.5, "KV hits")
        equal(reading.memoryUsedGB, 10, "GPU memory")
        equal(reading.generationTPS, 150, "2 requests × 1.5 tokens per 20 ms step")
        equal(reading.extras.queueWait, 0.1, "queue wait")
        equal(reading.promptSeconds, 2, "prefill clock")
        let figures = Dictionary(uniqueKeysWithValues: reading.extras.figures.map { ($0.id, $0.value) })
        equal(figures["KV Capacity"], "32K", "KV capacity")

        // Without return_perf_metrics: the engine steps from the JSON /metrics.
        let steps: [[String: Any]] = [
            ["iter": 10, "iterLatencyMS": 25.0, "numActiveRequests": 1, "numQueuedRequests": 0, "maxNumActiveRequests": 64,
             "gpuMemUsage": 21_474_836_480.0, "inflightBatchingStats": ["numContextRequests": 1, "numCtxTokens": 500, "numGenRequests": 0] as [String: Any]],
            ["iter": 11, "iterLatencyMS": 25.0, "numActiveRequests": 2, "numQueuedRequests": 3, "maxNumActiveRequests": 64,
             "gpuMemUsage": 21_474_836_480.0, "kvCacheStats": ["maxNumBlocks": 100, "usedNumBlocks": 25, "tokensPerBlock": 64, "cacheHitRate": 0.2] as [String: Any],
             "inflightBatchingStats": ["numContextRequests": 0, "numCtxTokens": 0, "numGenRequests": 2, "avgNumDecodedTokensPerIter": 1.0] as [String: Any]],
        ]
        let light = TensorRTEngine.parse(models: models, version: nil, metrics: nil, steps: steps)
        equal(light.active, 2, "latest step's requests")
        equal(light.waiting, 3, "latest step's queue")
        equal(light.memoryUsedGB, 20, "step's GPU memory")
        equal(light.contextUsedFraction, 0.25, "KV blocks in use")
        equal(light.generationTPS, 40, "2 tokens over 50 ms")
        equal(light.promptTPS, 10000, "500 prompt tokens over 50 ms")
        expect(light.warning?.contains("return_perf_metrics") == true, "hint for totals")
        let quiet = TensorRTEngine.parse(models: models, version: nil, metrics: nil, steps: [])
        expect(quiet.identified && quiet.active == nil, "no steps: nothing live claimed")

        expect(!TensorRTEngine.parse(models: ["data": [["id": "x", "owned_by": "vllm"]]], version: nil, metrics: nil, steps: nil).identified, "not TensorRT-LLM")
        expect(TensorRTEngine.isServer(["/usr/bin/python3", "/usr/local/bin/trtllm-serve", "nvidia/Llama", "--port", "8355"]), "trtllm-serve")
        expect(!TensorRTEngine.isServer(["python3", "train.py", "--log", "trtllm-serve"]), "only as the program")
    }

    #if os(Linux)
    static func sparkHardware() {
        // A DGX Spark's /proc/cpuinfo: ten Cortex-X925 and ten Cortex-A725 cores, and no model name.
        var cpuinfo = ""
        for (index, part) in (Array(repeating: "0xd87", count: 10) + Array(repeating: "0xd85", count: 10)).enumerated() {
            cpuinfo += "processor\t: \(index)\nBogoMIPS\t: 2000.00\nCPU implementer\t: 0x41\nCPU architecture: 8\nCPU variant\t: 0x0\nCPU part\t: \(part)\nCPU revision\t: 1\n\n"
        }
        equal(LinuxSystem.cpuName(cpuinfo: cpuinfo), "10 × Cortex-A725 + 10 × Cortex-X925", "Arm cores")
        equal(LinuxSystem.cpuName(cpuinfo: "processor\t: 0\nmodel name\t: AMD Ryzen 9 7950X 16-Core Processor\n"), "AMD Ryzen 9 7950X 16-Core Processor", "x86 name")
        equal(LinuxSystem.cpuName(cpuinfo: "processor\t: 0\nCPU implementer\t: 0x41\nCPU part\t: 0xfff\n"), "Arm core 0xfff", "unknown Arm core")
        equal(LinuxSystem.cpuName(cpuinfo: ""), nil, "nothing to name")

        expect(GPUReader.sharesMemory(name: "NVIDIA GB10", reportsLoad: true, reportsMemory: true), "GB10 shares memory")
        expect(GPUReader.sharesMemory(name: "NVIDIA Thor", reportsLoad: true, reportsMemory: false), "load without memory")
        expect(!GPUReader.sharesMemory(name: "NVIDIA GeForce RTX 5090", reportsLoad: true, reportsMemory: true), "a card with its own")
        expect(!GPUReader.sharesMemory(name: "NVIDIA GB100", reportsLoad: true, reportsMemory: true), "GB100 isn't GB10")
    }
    #endif
}
