import Foundation

/// LiteLLM proxy: deployments from /v1/model/info, Prometheus series split per deployment, and spend-log rows.
extension Tests {
    static func litellm() {
        // From LiteLLM's /v1/model/info: two deployments behind one name (load balancing) and a cloud model.
        let info: [String: Any] = ["data": [
            ["model_name": "qwen", "litellm_params": ["model": "openai/qwen3-30b", "api_base": "http://localhost:8000/v1"] as [String: Any],
             "model_info": ["id": "dep-a", "max_input_tokens": 40960] as [String: Any]] as [String: Any],
            ["model_name": "qwen", "litellm_params": ["model": "openai/qwen3-30b", "api_base": "http://10.0.0.5:8080/v1"] as [String: Any],
             "model_info": ["id": "dep-b"] as [String: Any]] as [String: Any],
            ["model_name": "claude", "litellm_params": ["model": "anthropic/claude-sonnet"] as [String: Any],
             "model_info": ["id": "dep-c", "max_tokens": 200000] as [String: Any]] as [String: Any],
        ] as [[String: Any]]]
        let deployments = LiteLLMEngine.deployments(info, proxyHost: "192.168.1.20")
        equal(deployments.map(\.id), ["dep-a", "dep-b", "dep-c"], "every deployment, in order")
        equal(deployments[0].upstream?.host, "192.168.1.20", "loopback api_base is the Engine Proxy's own machine")
        equal(deployments[0].upstream?.port, 8000, "upstream port")
        equal(deployments[1].upstream?.host, "10.0.0.5", "remote api_base kept")
        expect(deployments[2].upstream == nil, "a cloud model has no api_base")
        equal(deployments[0].context, 40960, "context from max_input_tokens")
        equal(deployments[2].context, 200000, "or max_tokens")
        equal(LiteLLMEngine.deployments(info, proxyHost: "127.0.0.1")[0].upstream?.host, "localhost", "local proxy keeps localhost")

        // From /metrics with the prometheus callback on (prometheus_client adds _total to counters).
        let metrics = PrometheusText("""
        # HELP litellm_input_tokens_metric_total Total number of input tokens from LLM requests
        litellm_input_tokens_metric_total{model="openai/qwen3-30b",model_id="dep-a",requested_model="qwen"} 9000.0
        litellm_input_tokens_metric_total{model="openai/qwen3-30b",model_id="dep-b",requested_model="qwen"} 1000.0
        litellm_output_tokens_metric_total{model="openai/qwen3-30b",model_id="dep-a",requested_model="qwen"} 2000.0
        litellm_input_cached_tokens_metric_total{model="openai/qwen3-30b",model_id="dep-a",requested_model="qwen"} 3000.0
        litellm_deployment_success_responses_total{litellm_model_name="openai/qwen3-30b",model_id="dep-a",requested_model="qwen"} 12.0
        litellm_deployment_failure_responses_total{litellm_model_name="openai/qwen3-30b",model_id="dep-a",requested_model="qwen"} 2.0
        litellm_spend_metric_total{model="openai/qwen3-30b",model_id="dep-a"} 0.0123
        litellm_llm_api_time_to_first_token_metric_bucket{model_id="dep-a",le="0.25"} 2.0
        litellm_llm_api_time_to_first_token_metric_bucket{model_id="dep-a",le="1.0"} 12.0
        litellm_llm_api_time_to_first_token_metric_bucket{model_id="dep-a",le="+Inf"} 12.0
        litellm_llm_api_latency_metric_bucket{model_id="dep-a",le="5.0"} 12.0
        litellm_llm_api_latency_metric_bucket{model_id="dep-a",le="+Inf"} 12.0
        litellm_request_queue_time_seconds_sum{model_id="dep-a"} 0.6
        litellm_request_queue_time_seconds_count{model_id="dep-a"} 12.0
        litellm_deployment_state{litellm_model_name="openai/qwen3-30b",model_id="dep-a",api_base="http://localhost:8000/v1"} 0.0
        litellm_deployment_state{litellm_model_name="openai/qwen3-30b",model_id="dep-b",api_base="http://10.0.0.5:8080/v1"} 2.0
        """)
        let split = LiteLLMEngine.split(metrics, deployments: deployments)
        var a = EngineReading()
        LiteLLMEngine.fill(&a, from: split["dep-a"]!)
        equal(a.promptTokens, 9000, "prompt tokens of one deployment only")
        equal(a.completionTokens, 2000, "output tokens")
        equal(a.cachedTokens, 3000, "cached prompt tokens")
        equal(a.cacheHitRate.map { ($0 * 100).rounded() }, 33, "cache share")
        equal(a.requests, 12, "successful responses")
        equal(a.extras.queueWait.map { ($0 * 100).rounded() / 100 }, 0.05, "queue wait")
        expect(a.extras.firstToken.map { $0 > 0.25 && $0 < 1 } == true, "first token median")
        expect(a.extras.requestLatency != nil, "call latency")
        let figures = Dictionary(uniqueKeysWithValues: a.extras.figures.map { ($0.id, $0.value) })
        equal(figures["Failed"], "2", "failures")
        equal(figures["Spend"], "$0.0123", "spend")
        expect(a.warning == nil, "healthy deployment has no warning")
        var b = EngineReading()
        LiteLLMEngine.fill(&b, from: split["dep-b"]!)
        equal(b.promptTokens, 1000, "second deployment's prompt tokens")
        equal(b.completionTokens, 0, "no output series yet is 0, so speed can start")
        expect(b.warning?.contains("down") == true, "deployment state 2 is down")
        var c = EngineReading()
        LiteLLMEngine.fill(&c, from: split["dep-c"]!)
        equal(c.promptTokens, nil, "a deployment with no traffic has no totals")

        // Before series carried model_id: matched by name or backend.
        let old = PrometheusText("""
        litellm_input_tokens_metric_total{model="anthropic/claude-sonnet",requested_model="claude"} 500.0
        litellm_output_tokens_metric_total{model="anthropic/claude-sonnet",requested_model="claude"} 50.0
        """)
        var legacy = EngineReading()
        LiteLLMEngine.fill(&legacy, from: LiteLLMEngine.split(old, deployments: deployments)["dep-c"]!)
        equal(legacy.promptTokens, 500, "older LiteLLM: matched by name")

        // /spend/logs/v2 rows.
        let streamed: [String: Any] = ["request_id": "chatcmpl-1", "model_id": "dep-a", "model_group": "qwen", "status": "success",
                                       "prompt_tokens": 1200, "completion_tokens": 300,
                                       "startTime": "2026-11-20T19:00:00.000000Z", "completionStartTime": "2026-11-20T19:00:00.500000Z",
                                       "endTime": "2026-11-20T19:00:03.500000Z",
                                       "metadata": ["user_api_key_alias": "laptop",
                                                    "additional_usage_values": ["prompt_tokens_details": ["cached_tokens": 800]]] as [String: Any]]
        let call = LiteLLMEngine.call(streamed)
        expect(call != nil, "a spend-log row")
        equal(call?.deployment, "dep-a", "row's deployment")
        equal(call?.stat.firstTokenMs, 500, "first token from completionStartTime")
        equal(call?.stat.decodeMs, 3000, "writing time after it")
        equal(call?.stat.tokensPerSecond, 100, "writing speed")
        equal(call?.stat.totalMs, 3500, "whole request")
        equal(call?.stat.cached, 800, "cached prompt tokens")
        equal(call?.stat.client, "laptop", "key alias as the client")
        equal(call?.stat.id, LiteLLMEngine.call(streamed)?.stat.id, "same id each read")
        equal(call?.stat.key, "laptop", "the key's alias as the key")
        equal(call?.stat.spent, nil, "no spend on the row")
        var paid = streamed
        paid["metadata"] = [:] as [String: Any]
        paid["api_key"] = "88dc28d0f030c55ed4ab77ed8faf098196cb1c05df778539800c9f1243fe6b4b"
        paid["spend"] = 0.0125
        equal(LiteLLMEngine.call(paid)?.stat.key, "key fe6b4b", "else the end of LiteLLM's hash")
        equal(LiteLLMEngine.call(paid)?.stat.spent, 0.0125, "the spend kept")
        var whole = streamed
        whole["completionStartTime"] = "2026-11-20T19:00:03.500000+00:00"
        whole["request_id"] = "chatcmpl-2"
        let unstreamed = LiteLLMEngine.call(whole)
        equal(unstreamed?.stat.firstTokenMs, nil, "no first token without streaming")
        equal(unstreamed?.stat.decodeMs, 0, "nor a writing time")
        expect(unstreamed?.stat.id != call?.stat.id, "different requests, different ids")
        equal(LiteLLMEngine.date("2026-11-20T21:00:00.250000+02:00").map { $0.timeIntervalSince1970 }, 1_795_201_200.25, "a zone offset")
        equal(LiteLLMEngine.date("2026-11-20T19:00:00+00:00").map { $0.timeIntervalSince1970 }, 1_795_201_200, "+00:00")
        equal(LiteLLMEngine.date("2026-11-20 19:00:00.25").map { $0.timeIntervalSince1970 }, 1_795_201_200.25, "no zone is UTC")
        equal(LiteLLMEngine.windowTime(Date(timeIntervalSince1970: 1_795_201_200)), "2026-11-20 19:00:00", "window time")
        expect(LiteLLMEngine.sameHost("localhost", "127.0.0.1"), "loopback names match")
        expect(!LiteLLMEngine.sameHost("10.0.0.5", "127.0.0.1"), "other hosts don't")
    }
}
