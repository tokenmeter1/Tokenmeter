#!/usr/bin/env python3
"""Stand-ins for SGLang's and TensorRT-LLM's servers (as run on a DGX Spark), for testing Tokenmeter without a GPU.

    python3 fake_spark_engines.py sglang [port] [--no-metrics]   (default 30000)
    python3 fake_spark_engines.py trtllm [port] [--no-metrics]   (default 8355)

SGLang answers /health, /model_info, /v1/models, /server_info, /v1/loads and, unless --no-metrics (a server started
without --enable-metrics), /metrics with sglang: series. TensorRT-LLM answers /health, /version, /v1/models
("owned_by": "tensorrt_llm"), the JSON /metrics with the engine steps since the last read, and, unless --no-metrics
(no return_perf_metrics), /prometheus/metrics with trtllm_ series. A request finishes every 3 seconds and one is
always running, so the service shows speed, tokens and requests.
"""
import json
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ENGINE = sys.argv[1] if len(sys.argv) > 1 else "sglang"
PORT = int(sys.argv[2]) if len(sys.argv) > 2 and sys.argv[2].isdigit() else (30000 if ENGINE == "sglang" else 8355)
METRICS = "--no-metrics" not in sys.argv
START = time.time()
MODEL = "Qwen/Qwen3-30B-A3B-FP8" if ENGINE == "sglang" else "nvidia/Llama-3.3-70B-Instruct-FP4"
LAST_STEPS = [START]


def done():
    return int((time.time() - START) / 3)


def sglang_metrics():
    n = done()
    labels = f'engine_type="unified",model_name="{MODEL}",tp_rank="0"'
    rows = [
        f'sglang:num_running_reqs{{{labels},priority=""}} 1',
        f'sglang:num_queue_reqs{{{labels},priority=""}} 0',
        f'sglang:gen_throughput{{{labels}}} 47.5',
        f'sglang:token_usage{{{labels}}} 0.12',
        f'sglang:cache_hit_rate{{{labels}}} 0.4',
        f'sglang:context_len{{{labels}}} 40960',
        f'sglang:max_total_num_tokens{{{labels}}} 600000',
        f'sglang:weight_memory_usage_gb{{{labels}}} 29.5',
        f'sglang:kv_cache_memory_usage_gb{{{labels}}} 61.0',
        f'sglang:prompt_tokens_total{{model_name="{MODEL}",is_streaming="true"}} {n * 1200}',
        f'sglang:generation_tokens_total{{model_name="{MODEL}",is_streaming="true"}} {n * 140}',
        f'sglang:cached_tokens_total{{model_name="{MODEL}",cache_source="device"}} {n * 480}',
        f'sglang:num_requests_total{{model_name="{MODEL}",is_streaming="true"}} {n}',
        f'sglang:time_to_first_token_seconds_bucket{{model_name="{MODEL}",le="0.25"}} {n // 2}',
        f'sglang:time_to_first_token_seconds_bucket{{model_name="{MODEL}",le="1.0"}} {n}',
        f'sglang:time_to_first_token_seconds_bucket{{model_name="{MODEL}",le="+Inf"}} {n}',
        f'sglang:time_to_first_token_seconds_sum{{model_name="{MODEL}"}} {n * 0.3}',
        f'sglang:time_to_first_token_seconds_count{{model_name="{MODEL}"}} {n}',
    ]
    return "\n".join(rows) + "\n"


def trtllm_metrics():
    n = done()
    labels = f'engine_type="trtllm",model_name="{MODEL}"'
    rows = [
        f"trtllm_num_requests_running{{{labels}}} 1",
        f"trtllm_num_requests_waiting{{{labels}}} 0",
        f"trtllm_max_num_active_requests{{{labels}}} 64",
        f'trtllm_request_success_total{{{labels},finished_reason="stop"}} {n}',
        f"trtllm_prompt_tokens_total{{{labels}}} {n * 1500}",
        f"trtllm_generation_tokens_total{{{labels}}} {n * 120}",
        f'trtllm_kv_cache_utilization{{{labels},dp_rank="0"}} 0.2',
        f'trtllm_kv_cache_hit_rate{{{labels},dp_rank="0"}} 0.35',
        f'trtllm_kv_cache_max_blocks{{{labels},dp_rank="0"}} 4000',
        f'trtllm_kv_cache_tokens_per_block{{{labels},dp_rank="0"}} 32',
        f"trtllm_gpu_memory_usage_bytes{{{labels}}} {80 << 30}",
        f"trtllm_num_generation_requests{{{labels}}} 1",
        f"trtllm_iteration_latency_seconds{{{labels}}} 0.0625",
        f"trtllm_avg_decoded_tokens_per_iter{{{labels}}} 1.0",
        f"trtllm_request_queue_time_seconds_sum{{{labels}}} {n * 0.02}",
        f"trtllm_request_queue_time_seconds_count{{{labels}}} {n}",
    ]
    return "\n".join(rows) + "\n"


def trtllm_steps():
    """The engine steps since the last read: one every 62.5 ms, each decoding one token for one request."""
    now = time.time()
    count = min(200, int((now - LAST_STEPS[0]) / 0.0625))
    LAST_STEPS[0] = now
    return [{"iter": i, "iterLatencyMS": 62.5, "numActiveRequests": 1, "numQueuedRequests": 0, "maxNumActiveRequests": 64,
             "gpuMemUsage": 80 << 30, "cpuMemUsage": 0, "pinnedMemUsage": 0,
             "kvCacheStats": {"maxNumBlocks": 4000, "usedNumBlocks": 800, "freeNumBlocks": 3200, "tokensPerBlock": 32, "cacheHitRate": 0.35},
             "inflightBatchingStats": {"numContextRequests": 0, "numCtxTokens": 0, "numGenRequests": 1, "numPausedRequests": 0,
                                       "numScheduledRequests": 1, "avgNumDecodedTokensPerIter": 1.0}} for i in range(count)]


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def answer(self, code, body, kind="application/json"):
        data = body.encode() if isinstance(body, str) else json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        path = self.path.split("?")[0].rstrip("/")
        if path == "/health":
            self.answer(200, "", "text/plain")
        elif ENGINE == "sglang":
            self.sglang(path)
        else:
            self.trtllm(path)

    def sglang(self, path):
        if path in ("/model_info", "/get_model_info"):
            self.answer(200, {"model_path": MODEL, "tokenizer_path": MODEL, "is_generation": True, "weight_version": "default"})
        elif path == "/v1/models":
            self.answer(200, {"object": "list", "data": [{"id": MODEL, "object": "model", "owned_by": "sglang", "max_model_len": 40960}]})
        elif path in ("/server_info", "/get_server_info"):
            self.answer(200, {"version": "0.5.9", "internal_states": [{"last_gen_throughput": 47.5}]})
        elif path == "/v1/loads":
            self.answer(200, {"version": "0.5.9", "accelerator": "NVIDIA GB10", "num_accelerators": 1, "loads": [
                {"dp_rank": 0, "num_running_reqs": 1, "num_waiting_reqs": 0, "token_usage": 0.12, "gen_throughput": 47.5,
                 "cache_hit_rate": 0.4, "max_total_num_tokens": 600000,
                 "memory": {"weight_gb": 29.5, "kv_cache_gb": 61.0, "graph_gb": 1.5, "token_capacity": 600000}}]})
        elif path == "/metrics" and METRICS:
            self.answer(200, sglang_metrics(), "text/plain; version=0.0.4")
        else:
            self.answer(404, {"detail": "Not Found"})

    def trtllm(self, path):
        if path == "/v1/models":
            self.answer(200, {"object": "list", "data": [{"id": MODEL, "object": "model", "created": int(START), "owned_by": "tensorrt_llm"}]})
        elif path == "/version":
            self.answer(200, {"version": "1.2.0rc2"})
        elif path == "/metrics":
            self.answer(200, trtllm_steps())
        elif path == "/prometheus/metrics" and METRICS:
            self.answer(200, trtllm_metrics(), "text/plain; version=0.0.4")
        else:
            self.answer(404, {"detail": "Not Found"})


ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
