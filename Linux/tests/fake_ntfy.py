#!/usr/bin/env python3
"""A stand-in for a ntfy server, for Linux/tests/phone-alerts.sh: takes JSON posted to / and writes each message,
with the Authorization header it came with, as a line to the file given. The topic "locked" is refused as ntfy
refuses a topic one may not publish to.

    python3 Linux/tests/fake_ntfy.py PORT FILE
"""
import json
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

port, file = int(sys.argv[1]), sys.argv[2]


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length") or 0)) or b"{}")
        if self.path != "/" or body.get("topic") == "locked":
            answer, code = {"code": 40301, "http": 403, "error": "forbidden"}, 403
        else:
            body["authorization"] = self.headers.get("Authorization")
            with open(file, "a") as out:
                out.write(json.dumps(body) + "\n")
            answer, code = {"id": "x1", "event": "message", "topic": body.get("topic")}, 200
        data = json.dumps(answer).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *args):
        pass


HTTPServer(("127.0.0.1", port), Handler).serve_forever()
