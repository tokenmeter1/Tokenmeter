#!/usr/bin/env python3
"""A stand-in for llama.cpp's llama-server, for testing the Linux service without a model.

Answers /health, /props, /slots, /metrics and /v1/models the way llama-server does, with token counters that
grow, so `tokenmeter serve` finds it on its port and reads speed, tokens and slots from it. It also answers
POST /v1/chat/completions with a few words and a usage block, streamed when asked, for trying the proxy.

    python3 fake_llama.py [port]      (default 8080)
    python3 fake_llama.py port quiet  (no work of its own: idle slots, still counters, and each answer's usage
                                       as big as what was asked, for the Tuning Lab's workload test)
"""
import json
import os
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

START = time.time()
QUIET = len(sys.argv) > 2 and sys.argv[2] == "quiet"
# The context it says it has (FAKE_CONTEXT, default 8192), for the standard runs' long-context steps.
CONTEXT = int(os.environ.get("FAKE_CONTEXT", "8192"))


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def answer(self, body, kind="application/json", headers=()):
        data = body.encode() if isinstance(body, str) else json.dumps(body).encode()
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        for name, value in headers:
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        path = self.path.split("?")[0]
        elapsed = 0.0 if QUIET else time.time() - START
        generated = int(elapsed * 42)
        if path == "/health":
            self.answer({"status": "ok"})
        elif path == "/props":
            self.answer({"build_info": "b6123-fake", "total_slots": 4, "model_alias": "test-model-q4",
                         "model_path": "/models/test-model-q4.gguf",
                         "default_generation_settings": {"n_ctx": CONTEXT}})
        elif path == "/slots" and QUIET:
            self.answer([{"id": i, "id_task": -1, "is_processing": False, "n_ctx": CONTEXT} for i in range(4)])
        elif path == "/slots":
            # A new task every few seconds, so requests finish and are counted as usage.
            self.answer([{"id": 0, "id_task": 7 + int(elapsed // 4), "is_processing": True, "n_ctx": CONTEXT, "n_prompt_tokens": 2048,
                          "next_token": {"n_decoded": 300}}] +
                        [{"id": i, "id_task": -1, "is_processing": False, "n_ctx": CONTEXT} for i in (1, 2, 3)])
        elif path == "/metrics":
            lines = [
                f"llamacpp:prompt_tokens_total {int(elapsed * 400)}",
                f"llamacpp:prompt_tokens_cached_total {int(elapsed * 300)}",
                f"llamacpp:tokens_predicted_total {generated}",
                f"llamacpp:tokens_predicted_seconds_total {elapsed:.2f}",
                f"llamacpp:prompt_seconds_total {elapsed / 4:.2f}",
                "llamacpp:predicted_tokens_seconds 42.0",
                "llamacpp:prompt_tokens_seconds 1600.0",
                f"llamacpp:requests_processing {0 if QUIET else 1}",
                "llamacpp:requests_deferred 0",
                "llamacpp:n_tokens_max 4096",
            ]
            self.answer("\n".join(lines) + "\n", "text/plain; version=0.0.4",
                        [("Process-Start-Time-Unix", str(int(START)))])
        elif path == "/v1/models":
            self.answer({"object": "list", "data": [{"id": "test-model-q4", "object": "model"}]})
        else:
            self.send_error(404)

    def do_POST(self):
        """A chat completion, streamed or whole, with a usage block, for trying the proxy."""
        length = int(self.headers.get("Content-Length") or 0)
        request = json.loads(self.rfile.read(length) or b"{}")
        if self.path.split("?")[0] != "/v1/chat/completions":
            return self.send_error(404)
        words = ["Hello", " from", " the", " stand-in."]
        usage = {"prompt_tokens": 12, "completion_tokens": len(words), "total_tokens": 12 + len(words)}
        if QUIET:
            # About a token for every four characters asked, and as many written as allowed.
            text = "".join(m.get("content", "") for m in request.get("messages", []))
            prompt, written = max(1, len(text) // 4), int(request.get("max_tokens") or len(words))
            usage = {"prompt_tokens": prompt, "completion_tokens": written, "total_tokens": prompt + written}
        model = request.get("model", "test-model-q4")
        if not request.get("stream"):
            return self.answer({"model": model, "usage": usage,
                                "choices": [{"index": 0, "finish_reason": "stop",
                                             "message": {"role": "assistant", "content": "".join(words)}}]})
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        for word in words:
            chunk = {"model": model, "choices": [{"index": 0, "delta": {"content": word}}]}
            self.wfile.write(f"data: {json.dumps(chunk)}\n\n".encode())
            self.wfile.flush()
            time.sleep(0.05)
        last = {"model": model, "choices": [{"index": 0, "delta": {}, "finish_reason": "stop"}], "usage": usage}
        self.wfile.write(f"data: {json.dumps(last)}\n\ndata: [DONE]\n\n".encode())


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8080
    ThreadingHTTPServer(("0.0.0.0", port), Handler).serve_forever()
