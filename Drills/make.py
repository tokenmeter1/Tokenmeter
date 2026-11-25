#!/usr/bin/env python3
"""Writes the drill packs in Drills/<id>/: the files Tokenmeter itself records (room-history.jsonl,
requests.jsonl, agent-replies.jsonl) for a made-up stretch of time on made-up machines, and drill.json, the
question, the answer and the figures that prove it.

The lines use the same keys as RoomFrame, LoggedRequest and SavedReply write them, and Tests/DrillTests.swift
reads them back with those types, so a change to a format shows up as a failing test. Run it again after such a
change (python3 Drills/make.py), then scripts/embed-drills.sh.

Times are written on a fixed day, 2026-03-11, in UTC; Tokenmeter shifts them by the viewer's time zone when it
loads a pack, so "14:02" in a drill reads 14:02 everywhere.
"""
import json, os, random

HERE = os.path.dirname(os.path.abspath(__file__))
DAY = 1_773_187_200            # 2026-03-11 00:00:00 UTC
REFERENCE = 978_307_200        # Foundation's Date encodes seconds since 2001-01-01


def at(clock):
    """Seconds since 1970 of "HH:MM:SS" on the drill's day."""
    h, m, s = (int(x) for x in clock.split(":"))
    return DAY + h * 3600 + m * 60 + s


def write_lines(folder, name, rows):
    with open(os.path.join(folder, name), "w") as out:
        for row in rows:
            out.write(json.dumps({k: v for k, v in row.items() if v is not None}, sort_keys=True, separators=(",", ":")) + "\n")


def write_json(folder, name, value):
    with open(os.path.join(folder, name), "w") as out:
        json.dump(value, out, indent=1, sort_keys=True, ensure_ascii=False)
        out.write("\n")


def reply(time, session, server, model, prompt, cached, output, duration, ttft, stop, agent="oh-my-pi",
          project="/home/dev/shop-api"):
    return {"t": time, "a": agent, "ss": session, "pj": project, "s": server, "m": model, "p": prompt, "k": cached,
            "o": output, "d": duration, "ft": ttft, "st": stop}


def event(time, session, kind, server, model, agent="oh-my-pi", **more):
    row = {"t": time, "a": agent, "ss": session, "s": server, "m": model, "p": 0, "k": 0, "o": 0, "ev": kind}
    row.update(more)
    return row


# MARK: Drill 1, the queue that looked like a slow GPU

def queue():
    folder = os.path.join(HERE, "queue")
    os.makedirs(folder, exist_ok=True)
    rng = random.Random(1)
    server, model, facility = "127.0.0.1:8080", "qwen3-coder-30b", "here|127.0.0.1:8080|llama.cpp"

    def waiting_at(t):
        """Requests waiting in line for a desk: six agents arrive at 13:58 and leave by 14:07."""
        steps = [("13:58:00", 2), ("13:59:00", 3), ("14:00:00", 4), ("14:01:00", 5), ("14:04:30", 4),
                 ("14:05:30", 3), ("14:06:30", 1), ("14:07:00", 0)]
        value = 0
        for clock, count in steps:
            if t >= at(clock):
                value = count
        return value

    def busy_at(t):
        if at("13:58:00") <= t < at("14:07:30"):
            return 4
        # One agent alone: a desk is busy while its replies are written.
        for start, end in [("13:42:01", "13:42:09"), ("13:42:10", "13:42:22"), ("13:42:24", "13:42:38")]:
            if at(start) <= t < at(end):
                return 1
        return 0

    frames, served = [], 0
    t = at("13:40:00")
    while t <= at("14:10:00"):
        busy, waiting = busy_at(t), waiting_at(t)
        crowded = busy == 4
        served += busy * 2 if t > at("13:40:00") else 0
        gpu = (97.0 + rng.random() * 2) if crowded else (58.0 + rng.random() * 4 if busy else 3.0 + rng.random())
        hottest = 77.0 + rng.random() * 1.5 if crowded else (64.0 if busy else 46.0)
        watts = 340.0 + rng.random() * 10 if crowded else (210.0 if busy else 62.0)
        frames.append({
            "at": t - REFERENCE,
            "plots": [{
                "id": "here", "name": "anvil", "online": True, "gpu": round(gpu, 1), "watts": round(watts, 1),
                "hottest": round(hottest, 1), "throttling": False, "memoryShare": 0.62, "memoryGB": 64,
                "gpus": [{"name": "RTX 4090", "vendor": "NVIDIA", "percent": round(gpu, 1), "cores": 128, "coreKind": "SM"}],
            }],
            "facilities": [{
                "id": facility, "machine": "anvil", "engine": "llama.cpp", "state": "online", "models": [model],
                "active": busy, "desks": 4, "waiting": waiting, "served": served,
                "tps": round(busy * (38.0 + rng.random()) if crowded else (44.0 if busy else 0.0), 1), "memory": 19.4,
            }],
        })
        t += 20
    frames[0]["start"] = True
    write_lines(folder, "room-history.jsonl", frames)

    session = "drill-queue"
    replies, rows = [], []

    def call(start, end, ttft, prompt, output, stop):
        replies.append(reply(at(end), session, server, model, prompt, int(prompt * 0.8), output,
                             (at(end) - at(start)) * 1000.0, ttft, stop))
        # The engine's own row of the same request, timed from outside by the Engine Proxy: llama.cpp says it
        # read the prompt in 0.6 s, the proxy saw the first token much later. The difference is the queue.
        rows.append({"t": at(end), "s": server, "e": "llama.cpp", "m": model, "c": "oh-my-pi", "n": 1, "p": prompt,
                     "k": int(prompt * 0.8), "o": output, "pf": 600.0, "dc": output / 38.0 * 1000, "ft": 600.0,
                     "tps": 38.4 if ttft > 2000 else 44.1, "f": "tool_calls" if stop == "toolUse" else "stop",
                     "pr": True, "tt": (at(end) - at(start)) * 1000.0, "ss": session, "ob": "proxy",
                     "oft": ttft, "ot": (at(end) - at(start)) * 1000.0})

    def tool(start, end, name, number):
        replies.append(event(at(start), session, "tool_start", server, model, tl=name, ci=f"call-{number}"))
        replies.append(event(at(end), session, "tool_end", server, model, tl=name, ci=f"call-{number}", ok=True))

    # Task 1, alone on the server: under 40 seconds.
    replies.append(event(at("13:42:00"), session, "task_start", server, model, ac=180))
    call("13:42:01", "13:42:09", 450.0, 9_800, 240, "toolUse")
    tool("13:42:09", "13:42:10", "read_file", 1)
    call("13:42:10", "13:42:22", 520.0, 12_400, 380, "toolUse")
    tool("13:42:22", "13:42:24", "edit_file", 2)
    call("13:42:24", "13:42:38", 480.0, 13_100, 420, "stop")
    replies.append(event(at("13:42:39"), session, "task_end", server, model, st="stop", ok=True))

    # Task 2, the same kind of ask while five other agents share the four desks: over four minutes.
    replies.append(event(at("14:00:00"), session, "task_start", server, model, ac=210))
    call("14:00:01", "14:01:05", 11_800.0, 10_200, 260, "toolUse")
    tool("14:01:05", "14:01:07", "read_file", 3)
    call("14:01:07", "14:02:20", 12_400.0, 12_900, 410, "toolUse")
    tool("14:02:20", "14:02:24", "run_tests", 4)
    call("14:02:24", "14:03:32", 10_900.0, 14_300, 380, "toolUse")
    tool("14:03:32", "14:03:34", "edit_file", 5)
    call("14:03:34", "14:04:08", 6_200.0, 15_000, 450, "stop")
    replies.append(event(at("14:04:09"), session, "task_end", server, model, st="stop", ok=True))

    # The other five agents, seen only as the Engine Proxy's rows: the line they stand in.
    for worker in range(1, 6):
        t = at("13:58:00") + worker * 7
        while t < at("14:07:00"):
            length = 45 + rng.randint(0, 30)
            first = 9_000.0 + rng.random() * 4_000
            output = 300 + rng.randint(0, 200)
            rows.append({"t": t + length, "s": server, "e": "llama.cpp", "m": model, "c": f"worker-{worker}", "n": 1,
                         "p": 11_000 + rng.randint(0, 4_000), "k": 8_000, "o": output, "pf": 600.0,
                         "dc": output / 38.0 * 1000, "ft": 600.0, "tps": 38.0 + rng.random(), "f": "stop", "pr": True,
                         "tt": length * 1000.0, "ob": "proxy", "oft": round(first, 1), "ot": length * 1000.0})
            t += length + 3
    rows.sort(key=lambda row: row["t"])
    replies.sort(key=lambda row: row["t"])
    write_lines(folder, "requests.jsonl", rows)
    write_lines(folder, "agent-replies.jsonl", replies)

    write_json(folder, "drill.json", {
        "id": "queue",
        "number": 1,
        "title": "The queue that looked like a slow GPU",
        "summary": "An agent's task that took 40 seconds takes over four minutes, and the graphics card is flat out.",
        "machines": ["anvil"],
        "from": at("13:40:00"), "to": at("14:10:00"), "moment": at("14:02:00"),
        "session": session, "task": 2,
        "question": "At 14:00 oh-my-pi started the same kind of task that took 39 seconds at 13:42. This time it took 4 minutes 9 seconds. Where did the time go?",
        "verdict": "model",
        "answer": "In the model's server, but not in the graphics card: the requests were waiting in line. llama.cpp on anvil has 4 desks (slots) and six agents shared them from 13:58, so 5 requests stood in line at 14:02. Each reply waited about 11 seconds for its first token, though llama.cpp read the prompt in 0.6 s, and once a desk was free it wrote at the usual 38 tokens a second.",
        "herring": "The graphics card at 98% and 78 °C looks like the bottleneck, but it was busy because four desks were writing at once, not slow: it never throttled, and each request wrote as fast as before.",
        "doctor": "Requests are waiting in line",
        "fix": "Give llama.cpp more slots (--parallel) if memory allows, or let fewer agents run at once.",
        "lookHere": "On your own machines: the desks and the line on each building in the Machine Room, and the first-token wait against the prompt time on the Performance page.",
        "hints": [
            "Open the Machine Room at 14:02 and look at the llama.cpp building.",
            "In Sessions, open task 2 and compare each reply's first token with how long the prompt took to read.",
        ],
        "proofs": [
            {"id": "desks", "label": "All 4 desks of llama.cpp busy at 14:02", "page": "room", "anchor": "facility.activity.answering",
             "source": "campus", "path": ["facilities", {"id": facility}, "active", "value"], "op": "==", "value": 4},
            {"id": "line", "label": "5 requests waiting in line at 14:02", "page": "room", "anchor": "facility.activity.waiting",
             "source": "campus", "path": ["facilities", {"id": facility}, "waiting", "value"], "op": ">=", "value": 4},
            {"id": "firstToken", "label": "11.8 s to the first token of task 2's first reply", "page": "sessions",
             "anchor": "call.firstToken", "source": "session", "path": ["calls", 3, "firstToken"], "op": ">=", "value": 8},
            {"id": "model", "label": "Task 2 spent almost all its time on model requests, not tools", "page": "sessions",
             "anchor": "waitPart.model", "source": "session",
             "path": ["tasks", 1, "breakdown", "parts", {"key": "model"}, "seconds"], "op": ">=", "value": 200},
        ],
        "herrings": [
            {"id": "gpu", "label": "The graphics card at 98%", "page": "room", "anchor": "machine.resources.graphics-card", "also": ["facility.resources.graphics-card"],
             "source": "campus", "path": ["plots", {"id": "here"}, "gpuPercent", "value"], "op": ">=", "value": 95},
            {"id": "throttle", "label": "The card never slowed down to cool off", "page": "room", "anchor": "machine.resources.cooling-off",
             "source": "campus", "path": ["plots", {"id": "here"}, "throttling"], "op": "==", "value": False},
        ],
    })


if __name__ == "__main__":
    queue()
