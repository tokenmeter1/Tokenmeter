#!/usr/bin/env python3
"""A stand-in for NInfer's ninfer-serve, for testing Tokenmeter without an NVIDIA GPU.

Answers /health, /metrics, /v1/models and /monitor/info the way ninfer-serve does (metric names and labels from
its src/serve/metrics.cpp), with counters that grow, so the service finds it and reads speed, tokens, requests,
speculative decoding, the context pool and the rest. With a key, everything but /health needs it as a bearer token.

    python3 fake_ninfer.py [port] [key]      (default 8080, no key)
"""
import json
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

START = time.time()
GIB = 1 << 30
MODEL = "qwen3.8-27b"


def metrics():
    t = time.time() - START
    done = int(t / 3)
    prompt = 4000 + done * 900
    cached = 1500 + done * 400
    generated = 300 + int(t * 45)
    lines = [
        "# HELP ninfer_engine_ready Whether Engine can accept work.",
        "# TYPE ninfer_engine_ready gauge",
        "ninfer_engine_ready 1",
        f"ninfer_server_start_time_seconds {START - 120}",
        f'ninfer_model_info{{model_name="Qwen3.8-27B",speculative_backend="mtp"}} 1',
        "ninfer_max_concurrency 4",
        "ninfer_max_context_tokens 240000",
        "ninfer_spec_decode_draft_window 3",
        "ninfer_requests_running 1",
        "ninfer_requests_waiting 0",
        "ninfer_requests_paused 0",
        "ninfer_requests_prefilling 0",
        "ninfer_requests_decode_ready 1",
        "ninfer_requests_replaying 0",
        "ninfer_requests_materializing 0",
        f"ninfer_prompt_tokens_total {prompt}",
        f"ninfer_prompt_tokens_cached_total {cached}",
        f"ninfer_prefill_tokens_total {prompt - cached}",
        f"ninfer_generation_tokens_total {generated}",
        f"ninfer_decode_tokens_total {generated - done}",
        "ninfer_replayed_tokens_total 0",
        f"ninfer_decode_rounds_total {int(t * 15)}",
        f"ninfer_decode_row_rounds_total {int(t * 18)}",
        "ninfer_preemptions_total 0",
        "ninfer_snapshot_restores_total 0",
        "ninfer_direct_restores_total 0",
        "ninfer_replay_restores_total 0",
        f"ninfer_spec_decode_rounds_total {int(t * 15)}",
        f"ninfer_spec_decode_draft_tokens_total {int(t * 45)}",
        f"ninfer_spec_decode_accepted_tokens_total {int(t * 30)}",
        "ninfer_spec_decode_fallback_steps_total 2",
        'ninfer_context_pool_bytes{rank="0",domain="device",kind="capacity"} %d' % (12 * GIB),
        'ninfer_context_pool_bytes{rank="0",domain="device",kind="live"} %d' % (3 * GIB),
        'ninfer_context_pool_live_bytes{rank="0",domain="device",kind="in_use"} %d' % (1 * GIB),
        'ninfer_context_pool_live_bytes{rank="0",domain="device",kind="cached"} %d' % (2 * GIB),
        'ninfer_context_pool_bytes{rank="0",domain="device",kind="assigned_free"} %d' % (1 * GIB),
        'ninfer_context_pool_bytes{rank="0",domain="device",kind="unassigned_free"} %d' % (8 * GIB),
        'ninfer_context_pool_bytes{rank="0",domain="host",kind="capacity"} %d' % (8 * GIB),
        'ninfer_context_pool_bytes{rank="0",domain="host",kind="assigned_free"} 0',
        'ninfer_context_pool_bytes{rank="0",domain="host",kind="unassigned_free"} %d' % (6 * GIB),
        'ninfer_prefix_checkpoints{role="shared_prefix"} 3',
        'ninfer_prefix_checkpoints{role="continuation"} 2',
        'ninfer_execution_units_total{kind="prefill"} %d' % (done + 1),
        'ninfer_execution_units_total{kind="decode"} %d' % int(t * 15),
        'ninfer_execution_elapsed_seconds_total{kind="prefill"} %f' % (0.4 + done * 0.25),
        'ninfer_execution_elapsed_seconds_total{kind="decode"} %f' % (t * 0.6),
        'ninfer_memory_allocation_bytes{rank="0",node="0",resource="weights",location="device"} %d' % (17 * GIB),
        'ninfer_memory_allocation_bytes{rank="0",node="0",resource="context",location="device"} %d' % (12 * GIB),
        'ninfer_memory_allocation_bytes{rank="0",node="0",resource="context",location="host_pinned"} %d' % (8 * GIB),
        'ninfer_memory_budget_bytes{rank="0",node="0"} %d' % (31 * GIB),
        'ninfer_cuda_memory_free_bytes{rank="0",node="0"} %d' % int(1.5 * GIB),
        'ninfer_system_memory_available_bytes{node="0"} %d' % (40 * GIB),
        "ninfer_media_hits_total 3",
        "ninfer_media_misses_total 1",
        'ninfer_requests_total{outcome="completed"} %d' % done,
        'ninfer_requests_total{outcome="cancelled"} 1',
        'ninfer_requests_total{outcome="failed"} 0',
        'ninfer_requests_total{outcome="rejected"} 0',
        "ninfer_response_failures_total 0",
    ]
    count = done + 1
    for name, typical in [("time_to_first_token_seconds", 0.3), ("request_duration_seconds", 4.0), ("request_queue_seconds", 0.01)]:
        for bound in ["0.005", "0.01", "0.025", "0.05", "0.1", "0.25", "0.5", "1", "2.5", "5", "10", "+Inf"]:
            edge = float("inf") if bound == "+Inf" else float(bound)
            lines.append(f'ninfer_{name}_bucket{{le="{bound}"}} {count if edge >= typical else 0}')
        lines.append(f"ninfer_{name}_sum {typical * count}")
        lines.append(f"ninfer_{name}_count {count}")
    return "\n".join(lines) + "\n"


INFO = {
    "server_instance_id": "fake",
    "start_time_seconds": START - 120,
    "model": {"id": MODEL, "architecture": "Qwen3_5ForCausalLM", "name": "Qwen3.8-27B", "max_context": 240000,
              "max_concurrency": 4, "prefill_chunk": 2048, "kv_cache": "fp8", "context_token_capacity_estimate": 310000},
    "ranks": [{"rank": 0, "node": 0, "device": 0, "hardware": "NVIDIA GeForce RTX 5090"}],
}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def answer(self, body, kind="application/json", code=200):
        data = body.encode() if isinstance(body, str) else json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/health":
            return self.answer({"status": "ok"})
        if KEY and self.headers.get("Authorization") != f"Bearer {KEY}":
            return self.answer({"error": {"message": "invalid api key", "type": "authentication_error"}}, code=401)
        if self.path == "/metrics":
            return self.answer(metrics(), "text/plain; version=0.0.4; charset=utf-8")
        if self.path == "/v1/models":
            return self.answer({"object": "list", "data": [{"id": MODEL, "object": "model", "created": int(START),
                                                            "owned_by": "ninfer", "max_model_len": 240000}]})
        if self.path == "/monitor/info":
            return self.answer(INFO)
        self.answer({"error": "not found"}, code=404)


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8080
    KEY = sys.argv[2] if len(sys.argv) > 2 else ""
    ThreadingHTTPServer(("0.0.0.0", port), Handler).serve_forever()
