#!/usr/bin/env python3
"""Stand-ins for servers that speak the OpenAI API and are not one of Tokenmeter's named kinds, for testing the
"Other (OpenAI-compatible)" engine without a model.

    python3 fake_openai.py <port> plain    only /v1/models, with one model (mlx-lm, Jan and the like)
    python3 fake_openai.py <port> tgi      /v1/models and a Prometheus /metrics page with TGI's series, growing
    python3 fake_openai.py <port> kobold   /v1/models signed by KoboldCpp, and its /api/extra/perf
    python3 fake_openai.py <port> tabby    /v1/models with two models signed by TabbyAPI, /v1/model with the loaded one
    python3 fake_openai.py <port> keyed    as plain, but everything wants "Authorization: Bearer sesame"

It counts the questions it is asked by path, and says them at /asked, so a test can see how often it is read.
"""
import json
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

START = time.time()
KIND = sys.argv[2] if len(sys.argv) > 2 else "plain"
ASKED = {}


def models(ids, owner):
    return {"object": "list", "data": [{"id": name, "object": "model", "owned_by": owner} for name in ids]}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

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
        path = self.path.split("?")[0]
        if path == "/asked":
            return self.answer(ASKED)
        ASKED[path] = ASKED.get(path, 0) + 1
        if KIND == "keyed" and self.headers.get("Authorization") != "Bearer sesame":
            return self.answer({"error": "a key is needed"}, code=401)
        seconds = time.time() - START
        if path == "/v1/models":
            if KIND == "kobold":
                return self.answer(models(["koboldcpp/Mistral-Small-24B"], "koboldcpp"))
            if KIND == "tabby":
                return self.answer(models(["Qwen3-30B-exl3", "Gemma-3-12B-exl3"], "tabbyAPI"))
            if KIND == "tgi":
                return self.answer(models(["meta-llama/Llama-3.3-70B-Instruct"], "tgi"))
            return self.answer(models(["mlx-community/Qwen3-8B-4bit"], "organization"))
        if path == "/metrics" and KIND == "tgi":
            done = int(seconds * 2)
            return self.answer("\n".join([
                "# TYPE tgi_request_success counter",
                "tgi_request_success %d" % done,
                "tgi_queue_size 1",
                "tgi_batch_current_size 2",
                "tgi_request_input_length_sum %d" % (done * 900),
                "tgi_request_input_length_count %d" % done,
                "tgi_request_generated_tokens_sum %d" % int(seconds * 60),
                "tgi_request_generated_tokens_count %d" % done,
                "tgi_request_queue_duration_sum %.1f" % (done * 0.25),
                "tgi_request_queue_duration_count %d" % done,
                'tgi_request_duration_bucket{le="2"} %d' % done,
                'tgi_request_duration_bucket{le="+Inf"} %d' % done,
                ""]), kind="text/plain; version=0.0.4")
        if path == "/api/extra/perf" and KIND == "kobold":
            return self.answer({"last_process": 1.5, "last_eval": 4.0, "last_token_count": 200, "total_gens": 17, "queue": 2,
                                "idle": 0, "uptime": seconds})
        if path == "/v1/model" and KIND == "tabby":
            return self.answer({"id": "Qwen3-30B-exl3", "parameters": {"max_seq_len": 32768}})
        self.answer({"detail": "Not Found"}, code=404)


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()
