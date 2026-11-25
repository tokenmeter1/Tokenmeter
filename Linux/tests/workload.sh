#!/bin/sh
# The Tuning Lab's workload test, end to end: a stretch with a chat (an agent's turns with tool pauses) and a
# nightly batch (three waves of four) is picked, previewed, and sent again to a stand-in llama.cpp server with
# synthetic text, the batch capped at two at once. The clock runs twenty times faster and the quiet wait is a
# second (TOKENMETER_LAB_SCALE, TOKENMETER_LAB_QUIET). The stretch's requests are posted as the agents' reporters
# would write them; only the lab's own requests go to the stand-in, on this machine.
#
#   Linux/tests/workload.sh [path to the tokenmeter binary]
set -eu

tokenmeter=$(realpath "${1:-.build/release/tokenmeter}")
here=$(dirname "$(realpath "$0")")
work=$(mktemp -d)
pids=
trap 'for pid in $pids; do kill $pid 2>/dev/null || true; done; wait 2>/dev/null; rm -rf "${work:?}" || true' EXIT
fail() {
    echo "FAILED: $1" >&2
    [ -f "$work/service.log" ] && { echo "--- service" >&2; tail -5 "$work/service.log" >&2; }
    exit 1
}
field() { python3 -c 'import json, sys; d = json.load(sys.stdin); print(('"$1"'))'; }
url=http://127.0.0.1:7797
until_is() { # url expression expected what
    for _ in $(seq 1 40); do
        got=$(curl -sf -m 5 "$1" | field "$2" 2>/dev/null || true)
        [ "$got" = "$3" ] && return 0
        sleep 2
    done
    fail "$4 (got: $got)"
}

python3 "$here/fake_llama.py" 18090 quiet &
pids="$pids $!"
mkdir -p "$work/home"
env HOME="$work/home" XDG_DATA_HOME="$work/home/share" XDG_CONFIG_HOME="$work/home/config" TOKENMETER_NAME=lab \
    TOKENMETER_LAB_QUIET=1 TOKENMETER_LAB_SCALE=0.05 "$tokenmeter" serve --port 7797 >"$work/service.log" 2>&1 &
pids="$pids $!"
until_is $url/mesh 'len(d["members"])' 1 "the service didn't start"
curl -sf -m 10 -X POST $url/engines -d '{"kind":"llamacpp","name":"Stand-in","port":18090}' >/dev/null || fail "the stand-in wasn't added"
until_is $url/lab '[s["server"] for s in d["servers"]]' "['localhost:18090']" "the lab doesn't offer the stand-in"
server=$(curl -sf $url/lab | field 'd["servers"][0]["id"]')

# The stretch: from four minutes ago to now. The chat asks, waits 15 s for a tool, asks again, three times; the
# batch sends three waves of four requests, each 20 s, with 1,500 of their 2,000 prompt tokens cached.
now=$(python3 -c 'import time; print(int(time.time() * 1000))')
python3 - "$now" > "$work/reports" <<'PY'
import json, sys
now = int(sys.argv[1])
start = now - 230_000
base = {"v": 2, "baseUrl": "http://127.0.0.1:18090/v1", "model": "test-model-q4", "project": "/work"}
lines = [dict(base, event="task_start", agent="chat-agent", session="c1", time=start, askChars=400)]
t = start
for turn in range(4):
    t += 10_000
    lines.append(dict(base, event="reply", agent="chat-agent", session="c1", time=t, promptTokens=3000 + turn * 400,
                      cachedTokens=0 if turn == 0 else 2800 + (turn - 1) * 400, outputTokens=120, durationMs=10_000, ttftMs=2000,
                      stop="stop" if turn == 3 else "toolUse"))
    if turn < 3:
        lines.append(dict(base, event="tool_start", agent="chat-agent", session="c1", time=t, tool="read", callId="r%d" % turn))
        lines.append(dict(base, event="tool_end", agent="chat-agent", session="c1", time=t + 15_000, tool="read", callId="r%d" % turn, ok=True))
        t += 15_000
lines.append(dict(base, event="task_end", agent="chat-agent", session="c1", time=t + 500, ok=True))
for wave in range(3):
    for slot in range(4):
        lines.append(dict(base, event="reply", agent="nightly", session="n%d" % (wave * 4 + slot), time=start + 60_000 + wave * 20_000,
                          promptTokens=2000, cachedTokens=1500, outputTokens=60, durationMs=20_000, ttftMs=900, stop="stop"))
print("\n".join(json.dumps(line) for line in lines))
PY
curl -sf -m 10 $url/v1/agent-reports --data-binary @"$work/reports" >/dev/null || fail "the service didn't take the reports"
from=$(( now / 1000 - 240 )); to=$(( now / 1000 + 5 ))
until_is "$url/room/stretch?from=$from&to=$to" 'sorted((l["name"], l["kind"]) for l in d["lanes"])' \
    "[('chat-agent', 'interactive'), ('nightly', 'batch')]" "the stretch doesn't hold the chat and the batch"

# What would be sent, and what can't be copied.
curl -sf "$url/lab/workload/preview?server=$server&from=$from&to=$to" > "$work/preview" || fail "no preview"
python3 - "$work/preview" <<'PY' || fail "the preview: $(head -c 800 "$work/preview")"
import json, sys
d = json.load(open(sys.argv[1]))
plan = d["plan"]
assert plan["requests"] == 16 and plan["calls"] == [], plan
assert [l["kind"] for l in plan["lanes"]] == ["interactive", "batch"] or [l["kind"] for l in plan["lanes"]] == ["batch", "interactive"], plan["lanes"]
assert plan["cannot"][0].startswith("Cache reuse"), plan["cannot"][:2]
assert d["settings"]["verdict"] == "first", d["settings"]
PY
batch=$(field '[l["id"] for l in d["plan"]["lanes"] if l["kind"] == "batch"][0]' < "$work/preview")

curl -s -o /dev/null -w '%{http_code}' -X POST $url/lab/workload -d '{"server":"'"$server"'"}' | grep -q "^400$" \
    || fail "a workload test with no stretch isn't refused"
curl -sf -m 10 -X POST $url/lab/workload \
    -d '{"server":"'"$server"'","from":'"$from"',"to":'"$to"',"caps":{"'"$batch"'":2},"note":"batch capped at 2"}' >/dev/null \
    || fail "the workload test didn't start"
curl -s -o /dev/null -w '%{http_code}' -X POST $url/lab/workload -d '{"server":"'"$server"'","from":'"$from"',"to":'"$to"'}' | grep -q "^409$" \
    || fail "a second test started while one ran"
until_is $url/lab 'len(d["workloads"])' 1 "the workload test didn't finish"
curl -sf $url/lab > "$work/lab"
python3 - "$work/lab" <<'PY' || fail "the run: $(python3 -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1]))["workloads"])[:1500])' "$work/lab")"
import json, sys
d = json.load(open(sys.argv[1]))
assert d.get("progress") is None and d.get("problem") is None, (d.get("progress"), d.get("problem"))
run = d["workloads"][0]
assert run.get("stopped") is None and run["note"] == "batch capped at 2", run
lanes = {l["kind"]: l for l in run["lanes"]}
assert lanes["interactive"]["sent"] == 4 and lanes["batch"]["sent"] == 12, lanes
assert lanes["interactive"]["failed"] == 0 and lanes["batch"]["failed"] == 0, lanes
assert lanes["batch"]["peak"] <= 2, lanes["batch"]
assert lanes["interactive"]["firstMiddle"] is not None and lanes["batch"]["span"] > 0, lanes
assert run["caps"] == {[l["id"] for l in run["lanes"] if l["kind"] == "batch"][0]: 2}, run["caps"]
assert run["fidelity"][0]["label"] == "Requests" and run["fidelity"][0]["verdict"] == "close", run["fidelity"]
assert run["plan"]["calls"] == [] and "chat-agent (chat): 4 of 4 sent" in run["sentence"], run["sentence"]
assert [f["stretch"].endswith(" (rebuilt)") for f in run["fidelity"] if f["label"] == "Most at once"] == [True], run["fidelity"]
PY

# A second run with no cap, and the two compared.
curl -sf -m 10 -X POST $url/lab/workload -d '{"server":"'"$server"'","from":'"$from"',"to":'"$to"'}' >/dev/null || fail "the second test didn't start"
until_is $url/lab 'len(d["workloads"])' 2 "the second workload test didn't finish"
ids=$(curl -sf $url/lab | field '"a=%s&b=%s" % (d["workloads"][1]["id"], d["workloads"][0]["id"])')
curl -sf "$url/lab/workload/compare?$ids" | field 'sorted(set(r["label"] for r in d["rows"]))' \
    | grep -q "^\['All done in', 'First token, middle', 'First token, slowest 5%'\]$" || fail "the two runs weren't compared"
# `WORKLOAD_SAMPLES=<folder>` keeps these answers: the KDE app's sample answers (Linux/kde/mock/lab/workload).
if [ -n "${WORKLOAD_SAMPLES:-}" ]; then
    mkdir -p "$WORKLOAD_SAMPLES"
    cp "$work/preview" "$WORKLOAD_SAMPLES/preview.json"
    curl -sf "$url/lab/workload/compare?$ids" > "$WORKLOAD_SAMPLES/compare.json"
    curl -sf $url/lab | field 'json.dumps(d["workloads"], indent=1)' > "$WORKLOAD_SAMPLES/workloads.json"
fi
# The slots question: the stretch as it is, then with the batch at half its most at once, saved as a pair and
# answered.
curl -sf -m 10 -X POST $url/lab/workload -d '{"server":"'"$server"'","from":'"$from"',"to":'"$to"',"question":"slots"}' >/dev/null \
    || fail "the slots question didn't start"
until_is $url/lab 'len(d["workloads"])' 4 "the slots question didn't run twice"
curl -sf $url/lab > "$work/lab"
python3 - "$work/lab" <<'PY' || fail "the slots pair: $(head -c 600 "$work/lab")"
import json, sys
d = json.load(open(sys.argv[1]))
newer, older = d["workloads"][0], d["workloads"][1]
assert newer["pair"] and newer["pair"] == older["pair"], (newer.get("pair"), older.get("pair"))
assert (older["role"], newer["role"]) == ("as is", "capped"), (older["role"], newer["role"])
assert older.get("caps") is None and list(newer["caps"].values()) == [2], (older.get("caps"), newer["caps"])
PY
pair=$(curl -sf $url/lab | field '"a=%s&b=%s" % (d["workloads"][1]["id"], d["workloads"][0]["id"])')
curl -sf "$url/lab/workload/compare?$pair" | field 'd["answer"].split(":")[0]' | grep -qE "^(Yes|No|Partly)$" || fail "the slots question wasn't answered"

first=$(curl -sf $url/lab | field 'd["workloads"][3]["id"]')
curl -sf -X DELETE "$url/lab/workload?id=$first" >/dev/null || fail "a workload test couldn't be removed"
until_is $url/lab 'len(d["workloads"])' 3 "the removed test is still listed"

echo "A workload test: a picked stretch's chat and batch previewed with what can't be copied, sent again to a stand-in with synthetic text (the chat turn by turn, the batch held to two at once), saved with how close it came, run again without the cap, compared, the slots question run as a pair and answered, and a test removed: all as expected."
