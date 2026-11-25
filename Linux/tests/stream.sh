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
ask freeze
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
for _ in $(seq 1 45); do check 2>"$work/check.err" && exit 0; sleep 2; done
cat "$work/check.err" >&2
fail "the heartbeat wasn't on the requests"
