#!/usr/bin/env python3
"""A stand-in inference server for the Engine Proxy's stream heartbeat: answers POST /v1/chat/completions with a
stream whose shape the request's first message names, and nothing else (so Tokenmeter doesn't watch it as an
engine and the proxy's own rows stand).

    "freeze": a role piece, thinking 0.3 s in, answer pieces every 50 ms, quiet 3 s, more answer, finish + [DONE]
    "slow":   a role piece at once, then nothing for 3 s, then the answer
    "cut":    two answer pieces, then the connection closes with no finish
    "secret": thinking, five answer pieces carrying a marker word 0.2 s apart, a tool call, finish (for Watch live)

    python3 fake_stream.py [port]      (default 18960)
"""
import json
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"

    def log_message(self, *args):
        pass

    def do_GET(self):
        self.send_error(404)

    def send(self, piece):
        self.wfile.write(f"data: {json.dumps(piece)}\n\n".encode())
        self.wfile.flush()

    def do_POST(self):
        length = int(self.headers.get("Content-Length") or 0)
        request = json.loads(self.rfile.read(length) or b"{}")
        shape = (request.get("messages") or [{}])[0].get("content", "freeze")
        model = request.get("model", "stream-model")
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()

        def delta(**fields):
            return {"model": model, "choices": [{"index": 0, "delta": fields}]}
        self.send(delta(role="assistant", content=""))
        if shape == "slow":
            time.sleep(3)
        if shape == "secret":
            self.send(delta(reasoning_content="plotting"))
            for word in range(5):
                time.sleep(0.2)
                self.send(delta(content=f" quokka7731-{word}"))
            self.send(delta(tool_calls=[{"index": 0, "function": {"name": "read_file", "arguments": "{}"}}]))
            usage = {"prompt_tokens": 12, "completion_tokens": 9, "total_tokens": 21}
            self.send({"model": model, "choices": [{"index": 0, "delta": {}, "finish_reason": "tool_calls"}], "usage": usage})
            self.wfile.write(b"data: [DONE]\n\n")
            return
        if shape == "freeze":
            time.sleep(0.3)
            self.send(delta(reasoning_content="thinking"))
        for word in range(10):
            time.sleep(0.05)
            self.send(delta(content=f" w{word}"))
            if shape == "cut" and word == 1:
                return
        if shape == "freeze":
            time.sleep(3)
            for word in range(10):
                time.sleep(0.05)
                self.send(delta(content=f" v{word}"))
        usage = {"prompt_tokens": 30, "completion_tokens": 20, "total_tokens": 50}
        self.send({"model": model, "choices": [{"index": 0, "delta": {}, "finish_reason": "stop"}], "usage": usage})
        self.wfile.write(b"data: [DONE]\n\n")


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 18960
    ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
