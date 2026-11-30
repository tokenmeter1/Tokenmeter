#!/bin/sh
# The service's main line stays free while a long work history is told. A service on port 7794 is started on two
# weeks of saved agent work (about 40,000 lines, written here; no traffic is made). The session list, a session,
# the tool stats and the alike tasks are asked for the first time, which takes the service seconds, and all the
# while `GET /status` must answer at once: before 0.8.102 those answers were worked out on the main line, and the
# live figures waited behind them.
#
#   Linux/tests/history-line.sh [path to the tokenmeter binary]
set -eu

tokenmeter=$(realpath "${1:-.build/release/tokenmeter}")
work=$(mktemp -d)
pids=
trap 'rm -f "$work/asking"; for pid in $pids; do kill $pid 2>/dev/null || true; done; wait 2>/dev/null; rm -rf "${work:?}" || true' EXIT
fail() {
    echo "FAILED: $1" >&2
    [ -f "$work/log" ] && tail -5 "$work/log" >&2
    exit 1
}
url=http://127.0.0.1:7794

mkdir -p "$work/home/share/Tokenmeter"
python3 - "$work/home/share/Tokenmeter/agent-replies.jsonl" <<'PY'
import json, random, sys, time
now = int(time.time()); random.seed(7); lines = []
for day in range(14):
    for task in range(120):
        t = now - day * 86400 - random.randint(600, 86399)
        base = {"a": "test-agent", "k": 0, "m": "m", "o": 0, "p": 0, "s": "127.0.0.1:8080", "ss": "s-%d-%d" % (day, task // 4)}
        lines.append((t, dict(base, ac=200, ev="task_start", t=t)))
        prompt = 9000
        for step in range(random.randint(4, 12)):
            t += random.randint(4, 30); prompt += random.randint(200, 2500); out = random.randint(100, 600)
            lines.append((t, dict(base, d=out * 26.0, ft=500.0, k=int(prompt * 0.8), o=out, p=prompt, pj="/work", st="toolUse", t=t)))
            call = "c-%d-%d-%d" % (day, task, step)
            lines.append((t, dict(base, ci=call, ev="tool_start", t=t, tl="read_file")))
            t += random.randint(1, 8)
            lines.append((t, dict(base, ci=call, ev="tool_end", ok=True, t=t, tl="read_file")))
        lines.append((t + 1, dict(base, ev="task_end", ok=True, st="stop", t=t + 1)))
lines.sort(key=lambda line: line[0])
with open(sys.argv[1], "w") as f:
    for _, line in lines: f.write(json.dumps(line, sort_keys=True, separators=(",", ":")) + "\n")
PY

env HOME="$work/home" XDG_DATA_HOME="$work/home/share" XDG_CONFIG_HOME="$work/home/config" "$tokenmeter" serve --port 7794 >"$work/log" 2>&1 &
pids="$pids $!"
for _ in $(seq 1 60); do curl -sf -m 2 -o /dev/null $url/status && break; sleep 0.5; done
curl -sf -m 5 -o /dev/null $url/status || fail "the service didn't start"
sleep 3

# /status over and over while the history is told: each read's time, one a line.
touch "$work/asking"
( while [ -f "$work/asking" ]; do curl -s -m 30 -o /dev/null -w '%{time_total}\n' "$url/status?watch=0"; sleep 0.05; done >"$work/status" ) &
pids="$pids $!"
sleep 0.5

started=$(date +%s.%N)
curl -sf -m 120 "$url/xray?machine=here&days=14" >"$work/list" || fail "the session list wasn't answered"
sessions=$(python3 -c 'import json, sys; print(len(json.load(open(sys.argv[1]))["sessions"]))' "$work/list")
[ "$sessions" -gt 100 ] || fail "the list told $sessions sessions of two weeks of work"
id=$(python3 -c 'import json, sys, urllib.parse; print(urllib.parse.quote(json.load(open(sys.argv[1]))["sessions"][0]["id"]))' "$work/list")
curl -sf -m 120 "$url/xray/session?machine=here&id=$id" | grep -q '"tasks"' || fail "a session wasn't told"
curl -sf -m 120 "$url/xray/trace?machine=here&id=$id&task=1" | grep -q '"rows"' || fail "a task's trace wasn't told"
curl -sf -m 120 "$url/xray/tools?machine=here&days=14" | grep -q '"read_file"' || fail "the tool stats didn't name the tool"
curl -sf -m 120 "$url/xray/compare?machine=here&days=7" | grep -q '"sides"' || fail "the alike tasks weren't compared"
[ "$(curl -s -m 20 -o /dev/null -w '%{http_code}' "$url/xray/session?machine=here&id=nobody")" = 404 ] || fail "a session nobody had wasn't a 404"
# Through the feed, as the window reads them.
curl -sf -m 120 "$url/feed?p=%2Fxray%3Fmachine%3Dhere%26days%3D14&h=&wait=0" | grep -q '"sessions"' || fail "the feed didn't carry the session list"
took=$(python3 -c 'import sys, time; print("%.1f" % (time.time() - float(sys.argv[1])))' "$started")
rm -f "$work/asking"
sleep 0.5

reads=$(wc -l <"$work/status")
longest=$(sort -n "$work/status" | tail -1)
[ "$reads" -ge 5 ] || fail "the status was read only $reads times"
python3 -c 'import sys; sys.exit(0 if float(sys.argv[1]) < 1.0 else 1)' "$longest" \
    || fail "the status waited $longest s behind the work history; it is to be told on the history line"
echo "The history line: $sessions sessions, a session, its trace, the tool stats and the alike tasks told in $took s; the status answered $reads times meanwhile, never slower than $longest s."
