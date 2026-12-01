#!/usr/bin/env python3
"""A stand-in for an OpenTelemetry collector: keeps what is posted to /v1/metrics, and tells it back.

  fake_collector.py <port> [key]

POST /v1/metrics is kept (its body and its headers) and answered {"partialSuccess": {}}; with a key, a post
without the header `x-key: <key>` is answered 401 and counted apart. GET /got tells how many posts came, how many
were refused, and the last body and headers. Nothing else is answered.
"""
import json
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(sys.argv[1])
KEY = sys.argv[2] if len(sys.argv) > 2 else None
got = {"posts": 0, "refused": 0, "paths": [], "last": None, "headers": {}}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def answer(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/got":
            self.answer(200, got)
        else:
            self.answer(404, {})

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        got["paths"].append(self.path)
        if self.path != "/v1/metrics":
            return self.answer(404, {})
        if KEY and self.headers.get("x-key") != KEY:
            got["refused"] += 1
            return self.answer(401, {"message": "no key"})
        got["posts"] += 1
        got["headers"] = {k.lower(): v for k, v in self.headers.items()}
        try:
            got["last"] = json.loads(body)
        except ValueError:
            got["last"] = None
        self.answer(200, {"partialSuccess": {}})


ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
