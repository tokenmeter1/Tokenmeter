#!/usr/bin/env python3
"""A stand-in for Strata's, Basalt's or Adamant's server, for testing Tokenmeter without their GPUs.

Answers /health, /metrics, /props and /slots the way Strata's serve/server.py and Basalt's serve/handler.py do (the
JSON shapes of their `metrics()`), with totals and finished requests that grow, so the service finds it and reads
speed, tokens, requests and the rest. With a key, everything but /health needs it as a bearer token.

    python3 fake_strata.py [strata|basalt|adamant] [port] [key]      (default strata 8095, no key)

Adamant is Basalt's server on Ada or Ampere GPUs: it says "service": "basalt" too, and differs only in the GPUs
/metrics names (two RTX 4090s, the second a peer expert tier) and the pack's quant.
"""
import json
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

FLAVOUR = sys.argv[1] if len(sys.argv) > 1 else "strata"
SERVICE = "basalt" if FLAVOUR == "adamant" else FLAVOUR
PORT = int(sys.argv[2]) if len(sys.argv) > 2 else (8095 if SERVICE == "strata" else 8080)
KEY = sys.argv[3] if len(sys.argv) > 3 else ""
START = time.time()
MODEL = "Qwen3.8-Flash-Next-IQ3_S" if SERVICE == "strata" else "models/Qwen3.8-FN-NVFP4-DQ6_K.basalt"
GIB = 1 << 30


def finished():
    """One request finishes every 3 seconds."""
    rows = []
    for n in range(int((time.time() - START) / 3)):
        at = START + n * 3
        row = {"id": f"r_{n + 1:04d}", "time": at, "duration_s": 2.5, "finish": "stop", "prompt_tokens": 900,
               "reused": 400, "output_tokens": 120, "prompt_ms": 300.0, "decode_tok_s": 60.0, "hit_rate": 0.91,
               "pcie_share": 0.04, "drafts_offered": 90, "drafts_accepted": 60}
        if SERVICE == "basalt":
            row.update(ttft_s=0.35, draft_len=2.4, ssd_share=0.01, slot=0)
        else:
            row.update(first_engine_token_s=0.33, decode_ms=2000.0)
        rows.append(row)
    return rows


def metrics():
    rows = finished()
    n = len(rows)
    generating = int(time.time() - START) % 3 < 2
    live = {"state": "generating" if generating else "idle", "queued": 0, "tok_s": 58.5 if generating else None,
            "prompt_tokens": 900 if generating else None, "generated": 40 if generating else None,
            "prefill_tok_s_mean": None, "phase": None}
    engine = {"model": MODEL, "max_context": 262144, "version": "0.4.1", "kv": "int8", "expert_slots": 9000,
              "expert_cache_mib": 20480, "drafting": "mtp"}
    if SERVICE == "basalt":
        live["slots"] = {"total": 2, "active": 1 if generating else 0, "queue_depth": 0}
        live["queue"] = []
        engine.update(spill={"experts": 120, "total": 15360, "bytes": 3 * GIB}, expert_total=15360)
        totals = {"since": int(START) - 60, "requests": n, "prompt": 900 * n, "reused": 400 * n, "written": 120 * n,
                  "prompt_ms": 300.0 * n, "decode_ms": 2000.0 * n}
        hardware = {"gpus": [{"index": 0, "util": 87, "mem_used": 28 * GIB, "mem_total": 32 * GIB, "temp": 64, "power": 410.0},
                             {"index": 1, "util": 40, "mem_used": 20 * GIB, "mem_total": 32 * GIB, "temp": 58, "power": 210.0}],
                    "cpu": 12.0, "ram_used": 80 * GIB, "ram_total": 128 * GIB}
        card = "NVIDIA GeForce RTX 4090" if FLAVOUR == "adamant" else "NVIDIA GeForce RTX 5090"
        static = {"gpus": [{"index": 0, "name": card}, {"index": 1, "name": card}]}
        if FLAVOUR == "adamant":
            engine.update(expert_slots_primary=6000, quant="GSQ-RCO-IQ3_S")
        extra = {"best": {"decode": {"tok_s": 71.2}, "prefill": {"tok_s": 2400.0}}, "conversation": {},
                 "models": [{"id": "qwen3.8-flash-next", "status": {"value": "loaded"}},
                            {"id": "deepseek-v4.1-flash", "status": {"value": "unloaded"}}], "swap": None}
    else:
        totals = {"since": START - 60, "requests": n, "prompt_tokens": 900 * n, "reused": 400 * n, "output_tokens": 120 * n,
                  "prompt_ms": 300.0 * n, "decode_ms": 2000.0 * n, "drafts_offered": 90 * n, "drafts_accepted": 60 * n,
                  "tool_args_repaired": 1}
        hardware = {"gpu_util": 87, "gpu_mem_used": 22 * GIB, "gpu_mem_total": 24 * GIB, "gpu_temp": 66, "gpu_power": 300.0,
                    "cpu": 10.0, "ram_used": 70 * GIB, "ram_total": 96 * GIB}
        static = {"gpu_name": "NVIDIA GeForce RTX 4090", "gpu_count": 1}
        extra = {"conversation_cache": {"enabled": True, "requests": n, "requests_reused": n}, "requests_kept": n}
    return {"engine": engine, "live": live, "requests": rows[::-1][:12], "totals": totals, "hardware": hardware,
            "hardware_static": static, "history": {}, "time": time.time(), **extra}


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
        path = self.path.split("?")[0].rstrip("/")
        if path in ("/health", "/api/health"):
            self.answer(200, {"status": "ok", "max_context": 262144, "model": MODEL, "images": False,
                              "api_key": bool(KEY), "loaded": True, "service": SERVICE})
            return
        if KEY and self.headers.get("Authorization", "") != f"Bearer {KEY}":
            self.answer(401, {"error": {"type": "authentication_error", "message": "missing or wrong API key"}})
            return
        if path == "/metrics":
            self.answer(200, metrics())
        elif path == "/props":
            self.answer(200, {"default_generation_settings": {"n_ctx": 262144}, "total_slots": 1,
                              "model_alias": MODEL, "build_info": f"{SERVICE.title()} 0.4.1"})
        elif path == "/slots":
            self.answer(200, [{"id": 0, "n_ctx": 262144, "is_processing": False, "n_prompt_tokens": 0}])
        else:
            self.answer(404, {"error": {"message": "not found"}})


ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
