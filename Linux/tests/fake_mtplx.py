#!/usr/bin/env python3
"""A stand-in for an MTPLX server (github.com/youssofal/mtplx), for CI and local checks.

Serves the two endpoints Tokenmeter reads, shaped like MTPLX's own:
  GET /v1/mtplx/snapshot  the dashboard snapshot (lifetime totals, in-flight, session bank, the last requests
                          with their speculative-decoding, verify-time, cache and tool-call fields)
  GET /metrics            JSON with the tool-call parser's counters

The figures are those of MTPLX's own dashboard in a screenshot (2026-11-13).
Usage: fake_mtplx.py [port]
"""
import json
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

STARTED = time.time() - 3600


def request(index, now):
    accepted = [129, 60]
    return {
        "request_id": f"req-{index}",
        "completed_at_s": now - (32 - index) * 80,
        "prompt_tokens": 58400,
        "cached_tokens": 42600,
        "new_prefill_tokens": 15800,
        "completion_tokens": 367,
        "generated_tokens": 367,
        "prompt_eval_time_s": 31.9,
        "ttft_s": 34.99,
        "decode_elapsed_s": 46.67,
        "request_elapsed_s": 78.53,
        "decode_tok_s": 7.9,
        "prefill_tok_s": 496.0,
        "finish_reason": "stop",
        "mtp_depth": 2,
        "verify_calls": 177,
        "drafted_tokens": 354,
        "accepted_drafts": 189,
        "drafted_by_depth": [177, 177],
        "accepted_by_depth": accepted,
        "mean_accept_probability_by_depth": [0.72, 0.35],
        "bonus_tokens": 60,
        "correction_tokens": 117,
        "draft_time_s": 20.85,
        "verify_forward_time_s": 0.578,
        "verify_eval_time_s": 24.50,
        "commit_time_s": 0.21,
        "session_cache_hit": True,
        "cache_source": "ram",
        "cache_restore_time_s": 0.014,
        "ssd_cache_hit": False,
        "ssd_cached_tokens": 0,
        "session_id": "97881fe7c0ffee",
        "request_client_label": "openai",
        "request_message_count": 64 - (31 - index) * 2,
        "reasoning_tokens": 120,
        "tool_call_count": 1 if index % 2 else 0,
        "queue_wait_s": 0.02,
        "peak_memory_bytes": 31 * 1024 ** 3,
    }


def snapshot():
    now = time.time()
    recent = [request(i, now) for i in range(32)]
    return {
        "ts": now,
        "model_id": "/models/mtplx-qwen36-35b-a3b-optimized-balance-fp16",
        "profile": {"name": "balance"},
        "context_window": 262144,
        "active_requests": 0,
        "in_flight": [],
        "latest": recent[-1],
        "recent": recent,
        "rolling": {"mean": 7.4, "p50": 7.5, "p95": 8.8, "sticky_all_time_max": 12.3, "history": []},
        "lifetime": {
            "started_at_s": STARTED, "uptime_s": now - STARTED, "requests_total": 32,
            "prompt_tokens_total": 32 * 58400, "completion_tokens_total": 32 * 367,
            "cached_tokens_total": 32 * 42600, "tokens_total": 32 * (58400 + 367), "cancelled_total": 2,
        },
        "session_bank": {
            "entries": 3, "total_nbytes": 6.2 * 1024 ** 3, "prefixes": [],
            "cold_tier": {"enabled": True, "bytes": 12 * 1024 ** 3, "max_bytes": 64 * 1024 ** 3},
        },
        "mem": {"ok": True, "active_memory_bytes": 40 * 1024 ** 3},
        "machine": {"chip": "Apple M3 Max", "unified_memory_bytes": 128 * 1024 ** 3},
        "thermal": {"ok": True, "fans": [{"rpm": 2400}, {"rpm": 2500}]},
        "memory_pressure_level": 1,
    }


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send(self, body, code=200):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        path = self.path.split("?")[0]
        if path == "/v1/mtplx/snapshot":
            self.send(snapshot())
        elif path == "/metrics":
            self.send({"latest": None, "recent": [], "tool_parse_counters": {
                "tool_parse_success": 175, "tool_parse_fallback": 2, "unknown_tool_name": 1,
                "malformed_tool_call": 1, "unclosed_tool_call": 0}})
        elif path == "/health":
            self.send({"ok": True, "model": "mtplx-qwen36"})
        else:
            self.send({"error": "not found"}, 404)


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8000
    ThreadingHTTPServer(("0.0.0.0", port), Handler).serve_forever()
