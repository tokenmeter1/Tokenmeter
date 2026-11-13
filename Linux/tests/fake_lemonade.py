#!/usr/bin/env python3
"""A stand-in for Lemonade Server, for testing the Linux service without a model.

Answers /api/v1/health, /api/v1/stats and /api/v1/system-stats the way Lemonade does (shapes from its API docs),
with request and token totals that grow, so `tokenmeter serve` finds it on its port and reads it. With a key,
every route wants it as a bearer token, as Lemonade does when LEMONADE_API_KEY is set.

    python3 fake_lemonade.py [port] [key]      (default 13305, no key)
"""
import json
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

START = time.time()
KEY = sys.argv[2] if len(sys.argv) > 2 else ""


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def answer(self, body, code=200):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        path = self.path.split("?")[0]
        if KEY and self.headers.get("Authorization") != "Bearer " + KEY:
            self.answer({"error": {"message": "Invalid API key"}}, 401)
            return
        elapsed = time.time() - START
        requests = int(elapsed / 2)
        if path in ("/api/v1/health", "/v1/health"):
            self.answer({
                "status": "ok",
                "version": "2026.47.0~fake",
                "model_loaded": "Qwen3-8B-GGUF",
                "all_models_loaded": [
                    {"model_name": "nomic-embed-text-v1-GGUF", "type": "embedding", "device": "gpu",
                     "recipe": "llamacpp", "status": "ready", "is_busy": False,
                     "backend_url": "http://127.0.0.1:8005/v1"},
                    {"model_name": "Qwen3-8B-GGUF", "type": "llm", "device": "gpu", "recipe": "llamacpp",
                     "recipe_options": {"ctx_size": 16384}, "status": "ready", "is_busy": False,
                     "launch_command": ["llama-server", "--ctx-size", "16384", "--port", "8006", "--parallel", "2"],
                     "backend_url": "http://127.0.0.1:8006/v1", "max_context_window": 40960},
                ],
                "max_models": {"llm": 1, "embedding": 1},
            })
        elif path in ("/api/v1/stats", "/v1/stats"):
            self.answer({
                "time_to_first_token": 0.12, "tokens_per_second": 61.5,
                "input_tokens": 20, "output_tokens": 100, "prompt_tokens": 120, "cache_tokens": 100,
                "request_count_total": requests, "input_tokens_total": requests * 20,
                "output_tokens_total": requests * 100, "prompt_tokens_total": requests * 120,
                "cache_tokens_total": requests * 100,
                "live": {"active_requests": 1, "estimated_tokens_per_second": 58.0},
            })
        elif path in ("/api/v1/system-stats", "/v1/system-stats"):
            self.answer({
                "cpu_percent": 4.0, "memory_gb": 20.0, "gpu_percent": 70.0, "vram_gb": 12.5,
                "primary_gpu_id": "amd:0000:c5:00.0",
                "gpus": [{"id": "amd:0000:c5:00.0", "vendor": "amd", "name": "Radeon 8060S Graphics",
                          "memory_type": "shared", "memory_total_gb": 96.0, "memory_used_gb": 12.5}],
                "npu_percent": 0.0,
            })
        else:
            self.answer({"error": {"message": "not found"}}, 404)


port = int(sys.argv[1]) if len(sys.argv) > 1 else 13305
ThreadingHTTPServer(("0.0.0.0", port), Handler).serve_forever()
