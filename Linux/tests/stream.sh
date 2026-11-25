#!/bin/sh
# The Engine Proxy's stream heartbeat, end to end: three streamed answers from a stand-in server through the
# proxy (one that freezes 3 s mid-answer, one that waits 3 s to start, one cut off with no finish) and one the
# client gives up on. Each must end up on its request with its first content, its quiet stretch and how it ended.
#
#   Linux/tests/stream.sh [path to the tokenmeter binary]
set -eu

tokenmeter=$(realpath "${1:-.build/release/tokenmeter}")
here=$(dirname "$(realpath "$0")")
work=$(mktemp -d)
pids=
trap 'for pid in $pids; do kill $pid 2>/dev/null || true; done; wait 2>/dev/null; rm -rf "${work:?}" || true' EXIT
fail() {
    echo "FAILED: $1" >&2
    [ -f "$work/service.log" ] && tail -5 "$work/service.log" >&2
    exit 1
}
url=http://127.0.0.1:7797
env HOME="$work" XDG_DATA_HOME="$work/share" XDG_CONFIG_HOME="$work/config" "$tokenmeter" serve --port 7797 >"$work/service.log" 2>&1 &
pids="$pids $!"
python3 "$here/fake_stream.py" 18960 &
pids="$pids $!"
for _ in $(seq 1 30); do curl -sf -m 2 $url/proxies >/dev/null && break; sleep 1; done
curl -sf -m 10 -X POST $url/proxies -H 'Content-Type: application/json' -d '{"listenPort":18961,"target":"127.0.0.1:18960"}' >/dev/null \
    || fail "the proxy wasn't added"
sleep 1
ask() { # shape [curl options]
    shape=$1; shift
    curl -s -N "$@" http://127.0.0.1:18961/v1/chat/completions -H 'Content-Type: application/json' \
        -d "{\"model\":\"stream-model\",\"stream\":true,\"messages\":[{\"role\":\"user\",\"content\":\"$shape\"}]}" >"$work/$shape.out" || true
}
ms() { python3 -c 'import time; print(int(time.time() * 1000))'; }
began=$(ms)
ask freeze
ended=$(ms)
grep -q '\[DONE\]' "$work/freeze.out" || fail "the stream didn't come through the proxy whole"
ask slow
ask cut
ask slow -m 1
mv "$work/slow.out" "$work/given-up.out"

# The proxy's own rows settle 30 s after each request (an engine could still log the same one).
check() {
    python3 - "$url" <<'PY'
import json, sys, urllib.parse, urllib.request
url = sys.argv[1]
def get(path):
    return json.load(urllib.request.urlopen(url + path, timeout=10))
rows = get("/dig?days=1")["requests"]
beats = []
for row in rows:
    report = get("/dig/request?request=" + urllib.parse.quote(row["id"]))
    beats.append(report.get("stream"))
beats = [b for b in beats if b]
ends = sorted(b["e"] for b in beats)
if ends != ["cancelled", "cut", "done", "done"]:
    print("ends so far:", ends); sys.exit(1)
freeze = next(b for b in beats if b["e"] == "done" and b.get("st", 0) == 1)
assert 250 <= freeze["fc"] < 1500, ("first content is the thinking, not the role piece", freeze)
assert abs(freeze["g"] - 3000) < 600, ("quiet 3 s", freeze)
assert freeze["gp"] == "answer" and freeze["f"] == "stop", freeze
slow = next(b for b in beats if b["e"] == "done" and b is not freeze)
assert slow["fc"] >= 2900, ("waited 3 s to start; the role piece came at once", slow)
assert slow.get("st", 0) == 0, slow
cancelled = next(b for b in beats if b["e"] == "cancelled")
assert "fc" not in cancelled, ("gave up before any content", cancelled)
print("stream heartbeat: freeze, slow start, cut and cancel all told")
PY
}
told=
for _ in $(seq 1 45); do check 2>"$work/check.err" && { told=1; break; }; sleep 2; done
[ -n "$told" ] || { cat "$work/check.err" >&2; fail "the heartbeat wasn't on the requests"; }

# The Performance page's card: how the answers through the proxy streamed.
python3 - "$url" <<'PY' || fail "the Performance page has no streams card"
import json, sys, urllib.request
streams = json.load(urllib.request.urlopen(sys.argv[1] + "/performance?range=last7Days", timeout=10)).get("streams") or {}
assert streams.get("requests") == 4 and streams.get("stalled") == 1 and streams.get("cancelled") == 1 and streams.get("cut") == 1, streams
assert streams["sentence"].startswith("Of 4 requests through the Engine Proxy (") and "1 was cancelled" in streams["sentence"], streams["sentence"]
print("Performance: " + streams["sentence"])
PY

# The one-minute test's model part: an agent reports the frozen answer as one reply of a task; Sessions splits the
# model's time into waiting to start, writing and frozen from the proxy's heartbeat, and says who saw it.
cat > "$work/agent" <<EOF
{"v":2,"event":"task_start","agent":"stream-agent","session":"s1","time":$((began - 1000))}
{"v":2,"event":"reply","agent":"stream-agent","session":"s1","time":$ended,"baseUrl":"http://127.0.0.1:18961/v1","model":"stream-model","promptTokens":30,"outputTokens":20,"durationMs":$((ended - began)),"stop":"stop"}
{"v":2,"event":"task_end","agent":"stream-agent","session":"s1","time":$((ended + 500)),"ok":true}
EOF
curl -sf -m 10 $url/v1/agent-reports --data-binary @"$work/agent" >/dev/null || fail "the agent's report wasn't taken"
python3 - "$url" <<'PY' || fail "Sessions didn't split the model's time"
import json, re, sys, time, urllib.parse, urllib.request
url = sys.argv[1]
def get(path):
    return json.load(urllib.request.urlopen(url + path, timeout=10))
for _ in range(20):
    ids = [s["id"] for s in get("/xray?days=1")["sessions"] if s["name"] == "stream-agent"]
    if ids:
        task = get("/xray/session?id=" + urllib.parse.quote(ids[0]))["tasks"][0]["breakdown"]
        if task.get("modelSplit"):
            break
    time.sleep(2)
else:
    sys.exit("no model split")
sentence, split = task["sentence"], task["modelSplit"]
assert re.search(r"model [0-9.]+ s \([0-9]+ ms waiting to start, [0-9.]+ m?s writing, 3\.[0-9] s frozen\)", sentence), sentence
model = [p for p in task["parts"] if p["key"] == "model"][0]
assert abs(split["start"] + split["writing"] + split["frozen"] + split["unsplit"] - model["seconds"]) < 0.01, split
assert "the Engine Proxy" in task["watching"], task["watching"]
assert any("(proxy-observed)" in line and "quiet 3." in line for line in model["evidence"]), model["evidence"]
print("Sessions: " + sentence)
PY
# Watch live (the token waterfall): an answer's pieces while it streams, held in memory only, the text for this
# machine's own programs alone, and nothing of it on disk.
curl -sf -m 5 $url/live/streams | grep -q '"on":false' || fail "Watch live wasn't off at first"
code=$(curl -s -o /dev/null -w '%{http_code}' -m 5 -X POST $url/live/watch -H 'X-Forwarded-For: 10.0.0.9' -d '{"on":true}')
[ "$code" = 403 ] || fail "another machine could switch Watch live on ($code)"
curl -sf -m 5 -X POST $url/live/watch -d '{"on":true,"text":true}' | grep -q '"on":true' || fail "Watch live didn't switch on"
( sleep 1; curl -s -N -m 20 http://127.0.0.1:18961/v1/chat/completions -H 'Content-Type: application/json' \
    -d '{"model":"stream-model","stream":true,"messages":[{"role":"user","content":"secret"}]}' >/dev/null ) &
pids="$pids $!"
python3 - "$url" <<'PY' || fail "Watch live didn't show the answer as it streamed"
import json, sys, time, urllib.request
url = sys.argv[1]
def get(path, headers={}):
    return json.load(urllib.request.urlopen(urllib.request.Request(url + path, headers=headers), timeout=30))
seq, pieces, polls, stream = None, [], 0, None
deadline = time.time() + 20
while time.time() < deadline:
    answer = get("/live/streams?wait=5" + ("" if seq is None else "&since=%d" % seq))
    seq = answer["seq"]
    for s in answer["streams"]:
        if s["model"] != "stream-model":
            continue
        assert s["from"] == len(pieces), ("only what is new", s["from"], len(pieces))
        if s["pieces"]:
            polls += 1
        pieces += s["pieces"]
        stream = s
    if stream and stream.get("end"):
        break
assert stream and stream["end"] == "done", stream
assert polls >= 2, ("pieces came while it streamed, not only at the end", polls)
kinds = [p[1] for p in pieces]
assert kinds == ["t"] + ["a"] * 5 + ["x"], kinds
text = "".join(p[3] for p in pieces if len(p) > 3)
assert "quokka7731-4" in text and "read_file" in text, text
assert stream["prompt"] == 12 and stream["output"] == 9 and stream["firstMs"] > 0, stream
assert all(p[0] >= stream["firstMs"] for p in pieces), "ticks on the request's clock"
# A program on this machine behind a proxy, as another machine would be, is refused.
try:
    get("/live/streams", {"X-Forwarded-For": "10.0.0.9"})
    sys.exit("another machine read the streams")
except urllib.error.HTTPError as error:
    assert error.code == 403, error.code
print("Watch live: %d pieces as they streamed (%d polls), thinking, answer and a tool call, text on this machine only" % (len(pieces), polls))
PY
curl -sf -m 5 -X POST $url/live/watch -d '{"on":true,"text":false}' >/dev/null
python3 - "$url" <<'PY' || fail "the text stayed after Show text was switched off"
import json, sys, urllib.request
answer = json.load(urllib.request.urlopen(sys.argv[1] + "/live/streams", timeout=10))
assert answer["textShown"] is False and all(len(p) == 3 for s in answer["streams"] for p in s["pieces"]), answer
PY
curl -sf -m 5 -X POST $url/live/watch -d '{"on":false}' | grep -q '"streams":\[\]' || fail "switching off didn't forget the streams"
sleep 2
if grep -rl quokka7731 "$work" 2>/dev/null; then fail "the answer's text reached the disk"; fi
echo "Watch live: off forgets, and no piece of the answer's text was written anywhere"
echo "stream heartbeat: told on each request, and in Sessions as waiting to start, writing and frozen; Watch live in memory only"
