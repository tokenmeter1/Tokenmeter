#!/usr/bin/env python3
"""Stand-ins for a webhook receiver, a Gotify server and a mail server, for Linux/tests/alert-channels.sh.
HTTP on PORT takes any POST (or GET, for the heartbeat) and writes a line to FILE: {"kind": "http", "path", "signature", "gotifyKey", "body"}.
The path /refuse answers 401. SMTP on PORT + 1 (no TLS, no login) writes {"kind": "mail", "from", "to", "message"}.

    python3 Linux/tests/fake_hooks.py PORT FILE
"""
import json
import socketserver
import sys
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer

port, file = int(sys.argv[1]), sys.argv[2]
lock = threading.Lock()


def note(entry):
    with lock, open(file, "a") as out:
        out.write(json.dumps(entry) + "\n")


class Web(BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode()
        if self.path == "/refuse":
            code = 401
        else:
            note({"kind": "http", "path": self.path, "signature": self.headers.get("X-Tokenmeter-Signature"),
                  "gotifyKey": self.headers.get("X-Gotify-Key"), "body": body})
            code = 200
        self.send_response(code)
        self.send_header("Content-Length", "2")
        self.end_headers()
        self.wfile.write(b"{}")

    def do_GET(self):
        note({"kind": "http", "path": self.path, "signature": None, "gotifyKey": None, "body": ""})
        self.send_response(200)
        self.send_header("Content-Length", "2")
        self.end_headers()
        self.wfile.write(b"OK")

    def log_message(self, *args):
        pass


class Mail(socketserver.StreamRequestHandler):
    def handle(self):
        def say(line):
            self.wfile.write((line + "\r\n").encode())
        say("220 fake ESMTP")
        sender, recipients = None, []
        while True:
            line = self.rfile.readline().decode(errors="replace").rstrip("\r\n")
            if not line:
                return
            verb = line.split(" ")[0].upper()
            if verb in ("EHLO", "HELO"):
                say("250 fake")
            elif verb == "MAIL":
                sender = line.split(":", 1)[1].strip().strip("<>")
                say("250 OK")
            elif verb == "RCPT":
                recipients.append(line.split(":", 1)[1].strip().strip("<>"))
                say("250 OK")
            elif verb == "DATA":
                say("354 go on")
                lines = []
                while True:
                    data = self.rfile.readline().decode(errors="replace")
                    if data.rstrip("\r\n") == ".":
                        break
                    lines.append(data)
                note({"kind": "mail", "from": sender, "to": recipients, "message": "".join(lines)})
                say("250 queued")
            elif verb == "QUIT":
                say("221 bye")
                return
            else:
                say("250 OK")


class Threaded(socketserver.ThreadingMixIn, socketserver.TCPServer):
    allow_reuse_address = True
    daemon_threads = True


threading.Thread(target=Threaded(("127.0.0.1", port + 1), Mail).serve_forever, daemon=True).start()
HTTPServer(("127.0.0.1", port), Web).serve_forever()
