#!/usr/bin/env python3
"""A stand-in for the LiteLLM proxy, for testing Tokenmeter without one.

    python3 fake_litellm.py [port] [--no-metrics] [--no-db]   (default 4000, master key sk-test)

Answers /health/liveliness (public), and with the key /v1/model/info (two deployments: a local model server on
port 8080 and a cloud model), /health/backlog, /health/readiness/details, /metrics with the prometheus callback's
litellm_ series (unless --no-metrics) and /spend/logs/v2 (unless --no-db). A request finishes every 3 seconds; every other
one also has a paid cloud call, with its key's hash and spend.
"""
import json
import sys
import time
import uuid
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(sys.argv[1]) if len(sys.argv) > 1 and sys.argv[1].isdigit() else 4000
METRICS = "--no-metrics" not in sys.argv
DB = "--no-db" not in sys.argv
KEY = "sk-test"
START = time.time()
DEPLOYMENTS = [
    ("local-qwen", "qwen", "openai/qwen3-30b", "http://localhost:8080/v1", 40960),
    ("cloud-claude", "claude", "anthropic/claude-sonnet-4-5", None, 200000),
]


def done():
    return int((time.time() - START) / 3)


def metrics():
    n = done()
    rows = []
    for i, (mid, name, model, base, _) in enumerate(DEPLOYMENTS):
        k = n if i == 0 else n // 2
        labels = f'model="{model}",model_id="{mid}",requested_model="{name}",api_provider="{model.split("/")[0]}"'
        rows += [
            f"litellm_input_tokens_metric_total{{{labels}}} {k * 1500}",
            f"litellm_output_tokens_metric_total{{{labels}}} {k * 200}",
            f"litellm_input_cached_tokens_metric_total{{{labels}}} {k * 600}",
            f'litellm_deployment_success_responses_total{{litellm_model_name="{model}",model_id="{mid}",requested_model="{name}"}} {k}',
            f'litellm_deployment_failure_responses_total{{litellm_model_name="{model}",model_id="{mid}",requested_model="{name}"}} {1 if i else 0}',
            f"litellm_spend_metric_total{{{labels}}} {k * (0.0 if i == 0 else 0.004)}",
            f'litellm_llm_api_time_to_first_token_metric_bucket{{model_id="{mid}",le="0.5"}} {k // 2}',
            f'litellm_llm_api_time_to_first_token_metric_bucket{{model_id="{mid}",le="1.0"}} {k}',
            f'litellm_llm_api_time_to_first_token_metric_bucket{{model_id="{mid}",le="+Inf"}} {k}',
            f'litellm_llm_api_latency_metric_bucket{{model_id="{mid}",le="5.0"}} {k}',
            f'litellm_llm_api_latency_metric_bucket{{model_id="{mid}",le="+Inf"}} {k}',
            f'litellm_deployment_state{{litellm_model_name="{model}",model_id="{mid}",api_base="{base or ""}"}} 0',
        ]
    return "\n".join(rows) + "\n"


def spend_logs():
    rows = []
    now = datetime.now(timezone.utc)
    for j in range(min(done(), 20)):
        end = now - timedelta(seconds=3 * j)
        start = end - timedelta(seconds=2.5)
        rows.append({
            "request_id": str(uuid.UUID(int=done() - j)), "model_id": "local-qwen", "model_group": "qwen",
            "model": "qwen3-30b", "status": "success", "prompt_tokens": 1500, "completion_tokens": 200,
            "startTime": start.isoformat(), "completionStartTime": (start + timedelta(seconds=0.5)).isoformat(),
            "endTime": end.isoformat(), "spend": 0.0,
            "metadata": {"user_api_key_alias": "laptop", "additional_usage_values": {"prompt_tokens_details": {"cached_tokens": 600}}},
        })
        if j % 2 == 0:
            # A cloud call paid with a key that has no alias: LiteLLM logs its hash and what it cost.
            rows.append({
                "request_id": str(uuid.UUID(int=10_000 + done() - j)), "model_id": "cloud-claude", "model_group": "claude",
                "model": "claude-sonnet-4-5", "status": "success", "prompt_tokens": 1000, "completion_tokens": 100,
                "startTime": start.isoformat(), "endTime": end.isoformat(), "spend": 0.004,
                "api_key": "88dc28d0f030c55ed4ab77ed8faf098196cb1c05df778539800c9f1243fe6b4b", "metadata": {},
            })
    return {"data": rows, "total": len(rows), "page": 1, "page_size": 100, "total_pages": 1}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send(self, code, body, kind="application/json"):
        data = body.encode() if isinstance(body, str) else json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        path = self.path.split("?")[0]
        if path == "/health/liveliness":
            return self.send(200, json.dumps("I'm alive!"))
        if path == "/health/readiness":
            return self.send(200, {"status": "healthy", "db": "connected" if DB else "Not connected"})
        if self.headers.get("Authorization") != f"Bearer {KEY}":
            return self.send(401, {"error": {"message": "Authentication Error, No api key passed in."}})
        if path == "/v1/model/info":
            return self.send(200, {"data": [
                {"model_name": name, "litellm_params": {"model": model, **({"api_base": base} if base else {})},
                 "model_info": {"id": mid, "max_input_tokens": ctx}}
                for mid, name, model, base, ctx in DEPLOYMENTS]})
        if path == "/health/backlog":
            return self.send(200, {"in_flight_requests": 2, "admitted_requests": 0, "queued_requests": 0, "rejected_requests": 0})
        if path == "/health/readiness/details":
            return self.send(200, {"status": "healthy", "db": "connected" if DB else "Not connected",
                                   "litellm_version": "1.110.2", "success_callbacks": ["prometheus"] if METRICS else []})
        if path == "/metrics" and METRICS:
            return self.send(200, metrics(), "text/plain; version=0.0.4")
        if path == "/spend/logs/v2" and DB:
            return self.send(200, spend_logs())
        self.send(404, {"detail": "Not Found"})


ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
