import Foundation

/// "Other (OpenAI-compatible)": what the model list, a Prometheus page and KoboldCpp's and TabbyAPI's own answers give.
extension Tests {
    static func openAIEngine() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func models(_ ids: [String], owner: String = "organization") -> [String: Any] {
            ["object": "list", "data": ids.map { ["id": $0, "object": "model", "owned_by": owner] as [String: Any] }]
        }

        // A server that only lists its one model (mlx-lm, say).
        var reading = OpenAIEngine.parse(models: models(["mlx-community/Qwen3-8B-4bit"]), metrics: nil, perf: nil, loaded: nil, now: now)
        expect(reading.identified, "a model list names an OpenAI-compatible server")
        equal(reading.model, "mlx-community/Qwen3-8B-4bit", "one model names the card")
        expect(reading.completionTokens == nil && reading.generationTPS == nil, "no figure is made up")
        expect(reading.warning?.contains("Engine Proxy") == true, "the card says what needs the Engine Proxy")
        expect(!reading.detailed, "a model list alone isn't detail")

        // Several models: counted, since a list isn't what is loaded.
        reading = OpenAIEngine.parse(models: models(["a", "b", "c", "d"]), metrics: nil, perf: nil, loaded: nil, now: now)
        equal(reading.model, "4 models", "several models are counted")
        expect(reading.warning?.contains("a, b, c…") == true, "and the first few named")

        // Not a model list at all.
        expect(!OpenAIEngine.parse(models: ["error": "no"], metrics: nil, perf: nil, loaded: nil, now: now).identified, "another JSON answer isn't one")
        expect(OpenAIEngine.parse(models: models([]), metrics: nil, perf: nil, loaded: nil, now: now).identified, "an empty list still is")

        // TGI's Prometheus page.
        let tgi = """
        # TYPE tgi_request_success counter
        tgi_request_success 40
        tgi_queue_size 3
        tgi_batch_current_size 2
        tgi_request_input_length_sum 52000
        tgi_request_input_length_count 40
        tgi_request_generated_tokens_sum 9000
        tgi_request_generated_tokens_count 40
        tgi_request_queue_duration_sum 8
        tgi_request_queue_duration_count 40
        tgi_request_duration_bucket{le="1"} 10
        tgi_request_duration_bucket{le="4"} 40
        tgi_request_duration_bucket{le="+Inf"} 40
        """
        expect(OpenAIEngine.isKnownMetrics(tgi), "TGI's series are known")
        expect(!OpenAIEngine.isKnownMetrics("python_gc_objects_collected_total 12\nhttp_requests_total 9\n"), "a web framework's own aren't")
        reading = OpenAIEngine.parse(models: models(["meta-llama/Llama-3.3-70B"]), metrics: tgi, perf: nil, loaded: nil, now: now)
        equal(reading.requests, 40, "TGI finished requests")
        equal(reading.active, 2, "TGI batch size is the requests running")
        equal(reading.waiting, 3, "TGI queue")
        equal(reading.promptTokens, 52000, "TGI prompt tokens")
        equal(reading.completionTokens, 9000, "TGI generated tokens")
        equal(reading.extras.queueWait, 0.2, "TGI queue wait: seconds over requests")
        expect(reading.extras.requestLatency != nil, "TGI request time from its histogram")
        expect(reading.detailed && reading.warning == nil, "with totals the card needs no note")

        // vLLM's series under another roof, with only what was written.
        let vllm = """
        vllm:num_requests_running{model_name="/models/qwen3"} 1
        vllm:generation_tokens_total{model_name="/models/qwen3"} 700
        vllm:time_to_first_token_seconds_bucket{le="0.5"} 3
        vllm:time_to_first_token_seconds_bucket{le="+Inf"} 3
        vllm:time_to_first_token_seconds_sum 0.9
        """
        reading = OpenAIEngine.parse(models: models(["x", "y"]), metrics: vllm, perf: nil, loaded: nil, now: now)
        equal(reading.model, "qwen3", "the series' model names the card when the list has several")
        equal(reading.completionTokens, 700, "vLLM generated tokens")
        equal(reading.promptTokens, 0, "written tokens alone still give a speed")
        expect(reading.extras.firstToken != nil, "vLLM first token from its histogram")

        // KoboldCpp: its own perf page.
        let kobold = models(["koboldcpp/Mistral-Small-24B"], owner: "koboldcpp")
        equal(OpenAIEngine.flavour(kobold), .kobold, "KoboldCpp signs its list")
        var perf: [String: Any] = ["last_process": 1.5, "last_eval": 4.0, "last_token_count": 200, "total_gens": 17, "queue": 2, "idle": 0, "uptime": 3600.0]
        reading = OpenAIEngine.parse(models: kobold, metrics: nil, perf: perf, loaded: nil, now: now)
        equal(reading.requests, 17, "KoboldCpp finished requests")
        equal(reading.waiting, 2, "KoboldCpp queue")
        equal(reading.active, 1, "KoboldCpp is writing")
        equal(reading.generationTPS, 50, "its last speed while it writes: 200 tokens in 4 s")
        equal(reading.startedAt, now.addingTimeInterval(-3600), "started from its uptime")
        expect(reading.warning?.contains("no token totals") == true, "and the card says tokens need the proxy")
        perf["idle"] = 1
        perf["last_eval_speed"] = 42.5
        reading = OpenAIEngine.parse(models: kobold, metrics: nil, perf: perf, loaded: nil, now: now)
        equal(reading.generationTPS, 0, "idle: nothing being written")
        equal(reading.averageGenerationTPS, 42.5, "the speed it reports itself is preferred")

        // TabbyAPI: the list is every model on disk, /v1/model the loaded one.
        let tabby = models(["Qwen3-30B-exl3", "Gemma-3-12B-exl3"], owner: "tabbyAPI")
        equal(OpenAIEngine.flavour(tabby), .tabby, "TabbyAPI signs its list")
        reading = OpenAIEngine.parse(models: tabby, metrics: nil, perf: nil,
                                     loaded: ["id": "Qwen3-30B-exl3", "parameters": ["max_seq_len": 32768] as [String: Any]], now: now)
        equal(reading.model, "Qwen3-30B-exl3", "TabbyAPI's loaded model")
        equal(reading.usableContext, 32768, "and its context")
        equal(OpenAIEngine.flavour(models(["a"])), .plain, "anything else is plain")

        equal(EngineKind.openai.displayName, "Other (OpenAI-compatible)", "the kind's name")
        #if os(Linux)
        expect(TokenmeterService.kinds.contains(.openai), "the Add Engine sheet lists it")
        #endif
    }
}
