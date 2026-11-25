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



# MARK: Drill 2, the tool that looked like a slow model

def tool():
    folder = os.path.join(HERE, "tool")
    os.makedirs(folder, exist_ok=True)
    rng = random.Random(2)
    server, model, facility = "127.0.0.1:8000", "qwen3-coder-next-80b", "here|127.0.0.1:8000|oMLX"
    session, mcp = "drill-tool", "m:5e1a2b3c4d5e"

    # Task 2's search calls: (start, seconds). The MCP server "search" runs on anvil, which indexes the whole
    # monorepo for every call.
    searches = [("10:20:07", 38.4), ("10:20:52", 41.2), ("10:21:42", 36.9), ("10:22:28", 44.6)]
    searches = [(at(start), seconds) for start, seconds in searches]
    # Every reply: (start, seconds, first token in ms, prompt, output, stop).
    replies_plan = [
        # Task 1, a quick one: one small search.
        ("10:12:00", 5.2, 820.0, 9_400, 210, "toolUse"),
        ("10:12:08", 6.1, 870.0, 10_100, 260, "toolUse"),
        ("10:12:17", 7.4, 910.0, 11_300, 330, "stop"),
        # Task 2.
        ("10:20:01", 5.8, 840.0, 10_800, 240, "toolUse"),
        ("10:20:46", 5.1, 880.0, 12_200, 210, "toolUse"),
        ("10:21:35", 6.0, 900.0, 13_900, 250, "toolUse"),
        ("10:22:20", 7.2, 930.0, 15_100, 300, "toolUse"),
        ("10:23:13", 6.3, 950.0, 16_800, 280, "toolUse"),
        ("10:23:22", 8.9, 990.0, 17_400, 420, "stop"),
    ]

    def writing_at(t):
        return any(at(start) <= t < at(start) + seconds for start, seconds, *_ in replies_plan)

    def searching_at(t):
        return any(start <= t < start + seconds for start, seconds in searches) or at("10:12:06") <= t < at("10:12:07")

    frames, served = [], 0
    t = at("10:10:00")
    while t <= at("10:40:00"):
        writing, searching = writing_at(t), searching_at(t)
        if writing:
            served += 1
        gpu = 88.0 + rng.random() * 6 if writing else 2.0 + rng.random() * 2
        cpu = [round(95.0 + rng.random() * 4) if searching else round(4 + rng.random() * 6) for _ in range(16)]
        frames.append({
            "at": t - REFERENCE,
            "plots": [
                {"id": "here", "name": "kiln", "online": True, "gpu": round(gpu, 1), "watts": round(170.0 if writing else 38.0, 1),
                 "hottest": round(61.0 if writing else 44.0, 1), "throttling": False, "memoryShare": 0.93, "memoryGB": 96,
                 "gpuCores": 60, "gpuCoreKind": "core"},
                {"id": "anvil", "name": "anvil", "online": True, "gpu": round(1.0 + rng.random(), 1), "watts": round(240.0 if searching else 70.0, 1),
                 "hottest": round(84.0 if searching else 49.0, 1), "throttling": False, "memoryShare": 0.41, "memoryGB": 64,
                 "cpu": [{"name": "", "kind": "", "loads": cpu}]},
            ],
            "facilities": [{
                "id": facility, "machine": "kiln", "engine": "oMLX", "state": "online", "models": [model],
                "active": 1 if writing else 0, "waiting": 0, "served": served,
                "tps": round(46.0 + rng.random() * 3, 1) if writing else 0.0, "memory": 84.6,
            }],
            "tools": [{"plot": "anvil", "servers": [{"name": "search", "detail": "port 18931", "agents": ["oh-my-pi"], "runs": 0, "failed": 0, "seconds": 0.0,
                                                      "running": 1 if searching else 0, "from": ["here"] if searching else []}]}],
        })
        t += 20
    frames[0]["start"] = True
    write_lines(folder, "room-history.jsonl", frames)

    replies, rows = [], []
    for start, seconds, ttft, prompt, output, stop in replies_plan:
        end = at(start) + seconds
        replies.append(reply(end, session, server, model, prompt, int(prompt * 0.85), output, seconds * 1000.0, ttft, stop,
                             project="/home/dev/monorepo"))
        rows.append({"t": end, "s": server, "e": "oMLX", "m": model, "c": "oh-my-pi", "n": 1, "p": prompt,
                     "k": int(prompt * 0.85), "o": output, "pf": ttft - 60, "dc": seconds * 1000.0 - ttft, "ft": ttft,
                     "tps": round(output / (seconds - ttft / 1000), 1), "f": "tool_calls" if stop == "toolUse" else "stop",
                     "ss": session})

    def call(number, name, start, seconds, proxied):
        """A tool call as oh-my-pi's reporter timed it, and, for a search, as the MCP Proxy here saw it go by."""
        end = start + seconds
        replies.append(event(start, session, "tool_start", server, model, tl=name, ci=f"call-{number}"))
        replies.append(event(end + 0.05, session, "tool_end", server, model, tl=name, ci=f"call-{number}", ok=True))
        if proxied:
            replies.append({"t": round(end, 3), "a": "oh-my-pi", "ss": mcp, "s": "", "m": "", "p": 0, "k": 0, "o": 0,
                            "ev": "tool_call", "tl": name, "ci": f"mcp-proxy-{number}", "vi": "mcp-proxy",
                            "d": round(seconds * 1000 - 20), "ok": True, "bi": 412, "bo": 18_400 + number * 731,
                            "fm": round(seconds * 1000 - 60), "bk": 38, "rt": 1.6, "rp": str(number)})

    replies.append(event(at("10:11:58"), session, "task_start", server, model, ac=160))
    call(1, "mcp__search__find_code", at("10:12:05") + 0.3, 1.1, True)
    call(2, "read_file", at("10:12:14") + 0.2, 0.4, False)
    replies.append(event(at("10:12:25"), session, "task_end", server, model, st="stop", ok=True))

    replies.append(event(at("10:20:00"), session, "task_start", server, model, ac=190))
    for number, (start, seconds) in enumerate(searches, start=3):
        call(number, "mcp__search__find_code", start, seconds, True)
    call(7, "read_file", at("10:23:19") + 0.6, 0.5, False)
    replies.append(event(at("10:23:31") + 0.2, session, "task_end", server, model, st="stop", ok=True))

    rows.sort(key=lambda row: row["t"])
    replies.sort(key=lambda row: row["t"])
    write_lines(folder, "requests.jsonl", rows)
    write_lines(folder, "agent-replies.jsonl", replies)

    write_json(folder, "drill.json", {
        "id": "tool",
        "number": 2,
        "title": "The tool that looked like a slow model",
        "summary": "A big model on a Mac Studio, an agent that sits for minutes \"thinking\", and a machine whose memory is almost full.",
        "machines": ["kiln", "anvil"],
        "from": at("10:10:00"), "to": at("10:40:00"), "moment": at("10:21:00"),
        "session": session, "task": 2,
        "question": "At 10:20 oh-my-pi started a task on kiln's 80B model. It sat there for 3 and a half minutes, against 27 seconds for the task at 10:12. Where did the time go?",
        "verdict": "tool",
        "answer": "In a tool: the search MCP server on anvil. Task 2 made four find_code calls of 37 to 45 seconds each, 2 min 41 s of its 3 min 31 s, and the MCP Proxy saw almost all of that time in the server, not on the way there and back. The model answered each reply in under a second and wrote at its usual 47 tokens a second, and at 10:21 it was answering nothing at all.",
        "herring": "kiln's memory at 93% with an 85 GB model in it looks like a machine that swaps, but the model answered each reply in under a second: the memory is the model, held, not a model struggling.",
        "doctor": "Waiting on a tool host",
        "fix": "Give the search server room on anvil (its processor was at 97% during each call), or ask it to search less at a time.",
        "lookHere": "On your own machines: the wait strip of a slow task in Sessions, the MCP servers' workshop on each machine in the Machine Room, and the Work and Wire switch to see whether a call's time is in the server or on the way.",
        "hints": [
            "Open the Machine Room at 10:21 and look at what oMLX on kiln is doing, then at the workshop on anvil.",
            "In Sessions, open task 2 and look at what its time went to.",
        ],
        "proofs": [
            {"id": "server", "label": "2 min 41 s of task 2 in the search server", "page": "sessions", "anchor": "waitPart.server",
             "source": "session", "path": ["tasks", 1, "breakdown", "parts", {"key": "server"}, "seconds"], "op": ">=", "value": 120},
            {"id": "running", "label": "A search call running on anvil at 10:21", "page": "room", "anchor": "tools.servers.search",
             "source": "campus", "path": ["tools", {"plot": "anvil"}, "servers", {"name": "search"}, "running"], "op": ">=", "value": 1},
            {"id": "idle", "label": "oMLX on kiln answering nothing at 10:21", "page": "room", "anchor": "facility.activity.answering",
             "source": "campus", "path": ["facilities", {"id": facility}, "active", "value"], "op": "==", "value": 0},
            {"id": "firstToken", "label": "Under a second to each reply's first token", "page": "sessions", "anchor": "call.firstToken",
             "source": "session", "path": ["calls", 4, "firstToken"], "op": "<=", "value": 1.5},
        ],
        "herrings": [
            {"id": "memory", "label": "kiln's memory 93% in use", "page": "room", "anchor": "machine.resources.memory",
             "also": ["facility.resources.machine-memory"],
             "source": "campus", "path": ["plots", {"id": "here"}, "memoryUsedShare", "value"], "op": ">=", "value": 0.9},
            {"id": "modelMemory", "label": "An 85 GB model", "page": "room", "anchor": "facility.resources.model-memory",
             "source": "campus", "path": ["facilities", {"id": facility}, "memoryGB", "value"], "op": ">=", "value": 80},
        ],
    })


# MARK: Drill 3, the engine that was healthy but barely observable

def unseen():
    folder = os.path.join(HERE, "unseen")
    os.makedirs(folder, exist_ok=True)
    rng = random.Random(3)
    server, model, facility = "127.0.0.1:1234", "devstral-small-24b", "here|127.0.0.1:1234|LM Studio"
    session = "drill-unseen"

    replies_plan = [
        ("16:31:00", 4.6, 610.0, 8_200, 190, "toolUse"),
        ("16:31:07", 5.2, 640.0, 9_000, 230, "toolUse"),
        ("16:31:15", 6.1, 660.0, 9_900, 300, "stop"),
        ("16:40:01", 4.9, 620.0, 8_900, 210, "toolUse"),
        ("16:41:12", 5.5, 650.0, 10_200, 250, "toolUse"),
        ("16:42:31", 5.3, 640.0, 11_400, 240, "toolUse"),
        ("16:43:58", 5.8, 680.0, 12_600, 270, "toolUse"),
        ("16:44:47", 6.4, 700.0, 13_500, 330, "stop"),
    ]
    # Task 2's commands: (asked at, approved at, seconds it ran). oh-my-pi asks before it runs a shell command; the
    # wait for the approval is no model request and no tool running.
    commands = [("16:40:06", "16:41:10", 1.2, "bash"), ("16:41:18", "16:42:29", 1.4, "bash"),
                ("16:42:37", "16:43:55", 1.9, "bash"), ("16:44:04", "16:44:44", 2.1, "bash")]

    def writing_at(t):
        return any(at(start) <= t < at(start) + seconds for start, seconds, *_ in replies_plan)

    frames = []
    t = at("16:30:00")
    while t <= at("17:00:00"):
        writing = writing_at(t)
        gpu = 81.0 + rng.random() * 8 if writing else 3.0 + rng.random() * 2
        frames.append({
            "at": t - REFERENCE,
            "plots": [{"id": "here", "name": "loom", "online": True, "gpu": round(gpu, 1), "watts": round(290.0 if writing else 48.0, 1),
                       "hottest": round(68.0 if writing else 45.0, 1), "throttling": False, "memoryShare": 0.38, "memoryGB": 64,
                       "gpus": [{"name": "RTX 3090", "vendor": "NVIDIA", "percent": round(gpu, 1), "cores": 82, "coreKind": "SM"}]}],
            # LM Studio says which models it holds and how much memory they take: nothing of the work on them.
            "facilities": [{"id": facility, "machine": "loom", "engine": "LM Studio", "state": "online", "models": [model],
                            "memory": 14.3}],
        })
        t += 20
    frames[0]["start"] = True
    write_lines(folder, "room-history.jsonl", frames)

    replies = []
    for start, seconds, ttft, prompt, output, stop in replies_plan:
        replies.append(reply(at(start) + seconds, session, server, model, prompt, int(prompt * 0.7), output, seconds * 1000.0,
                             ttft, stop, project="/home/dev/garden-app"))

    def run(number, name, start, seconds):
        replies.append(event(start, session, "tool_start", server, model, tl=name, ci=f"call-{number}"))
        replies.append(event(start + seconds, session, "tool_end", server, model, tl=name, ci=f"call-{number}", ok=True))

    replies.append(event(at("16:30:58"), session, "task_start", server, model, ac=140))
    run(1, "read_file", at("16:31:05") + 0.1, 0.6)
    run(2, "read_file", at("16:31:13") + 0.1, 0.5)
    replies.append(event(at("16:31:22"), session, "task_end", server, model, st="stop", ok=True))

    replies.append(event(at("16:40:00"), session, "task_start", server, model, ac=170))
    for number, (_, approved, seconds, name) in enumerate(commands, start=3):
        run(number, name, at(approved), seconds)
    replies.append(event(at("16:44:54"), session, "task_end", server, model, st="stop", ok=True))
    replies.sort(key=lambda row: row["t"])
    # LM Studio lists no finished requests and nothing went through an Engine Proxy: no request rows.
    write_lines(folder, "requests.jsonl", [])
    write_lines(folder, "agent-replies.jsonl", replies)

    write_json(folder, "drill.json", {
        "id": "unseen",
        "number": 3,
        "title": "The engine that was healthy but barely observable",
        "summary": "LM Studio on loom: a bare building with no desks and no speeds, and a task that took five minutes.",
        "machines": ["loom"],
        "from": at("16:30:00"), "to": at("17:00:00"), "moment": at("16:42:00"),
        "session": session, "task": 2,
        "question": "At 16:40 oh-my-pi started a task on LM Studio. It took almost 5 minutes, against 24 seconds for the one at 16:31, and the Machine Room shows LM Studio with no desks and no speeds. Where did the time go?",
        "verdict": "unseen",
        "answer": "Somewhere Tokenmeter couldn't see: 4 min 19 s of task 2's 4 min 54 s had no model request and no tool call running. Each reply took about 5 seconds as oh-my-pi clocked it, and each command ran in under 2.5 seconds once it started. The time went between them: after each reply asked to run a command, a minute passed before the command started, which is oh-my-pi waiting for you to say yes. Nothing that reports to Tokenmeter watches that.",
        "herring": "LM Studio's building with no desks, no line and no speeds looks broken or stuck, but LM Studio simply doesn't report those: it says what it holds, not the work on it. The graphics card idle at 4% isn't an engine stuck either; there was nothing to write.",
        "doctor": "",
        "fix": "Let oh-my-pi run the commands you always approve without asking, or stay near while it works. To see LM Studio's side of each reply, send its requests through the Engine Proxy.",
        "lookHere": "On your own machines: \"Not seen\" in a slow task's wait strip in Sessions, and what each engine reports in its Machine Room drawer (\"What this engine reports\").",
        "hints": [
            "Open LM Studio's building and read what it reports. Then ask what else could have been watching.",
            "In Sessions, open task 2: compare the replies and tools with the whole task.",
        ],
        "proofs": [
            {"id": "unseen", "label": "4 min 19 s of task 2 with no request and no tool running", "page": "sessions", "anchor": "waitPart.unseen",
             "source": "session", "path": ["tasks", 1, "breakdown", "parts", {"key": "unseen"}, "seconds"], "op": ">=", "value": 200},
            {"id": "model", "label": "Under 30 seconds of task 2 on the model", "page": "sessions", "anchor": "waitPart.model",
             "source": "session", "path": ["tasks", 1, "breakdown", "parts", {"key": "model"}, "seconds"], "op": "<=", "value": 30},
            {"id": "reply", "label": "Under a second to each reply's first token, as oh-my-pi clocked it", "page": "sessions",
             "anchor": "call.firstToken", "source": "session", "path": ["calls", 4, "firstToken"], "op": "<=", "value": 1.5},
        ],
        "herrings": [
            {"id": "bare", "label": "LM Studio reports no desks and no speeds", "page": "room", "anchor": "facility.overview.the-room-can-show",
             "source": "campus", "path": ["facilities", {"id": facility}, "active", "availability", "state"], "op": "==", "value": "notSupported"},
            {"id": "gpu", "label": "The graphics card idle at 4%", "page": "room", "anchor": "machine.resources.graphics-card",
             "also": ["facility.resources.graphics-card"],
             "source": "campus", "path": ["plots", {"id": "here"}, "gpuPercent", "value"], "op": "<=", "value": 10},
        ],
    })


if __name__ == "__main__":
    queue()
    tool()
    unseen()
