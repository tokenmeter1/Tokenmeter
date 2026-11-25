#!/bin/sh
# Checks Gizmo's incident drills on a running service: the drills listed, each one's question given without its
# answer, its room, sessions and slow task answered from its own recording on the /drill/ routes (marked as a
# drill), every figure it rests on still there (so the mystery stays solvable), the reveal, and that nothing of
# a drill reaches this machine's own pages.
#
#   Linux/tests/drills.sh [path to the tokenmeter binary]
set -eu

tokenmeter=$(realpath "${1:-.build/release/tokenmeter}")
work=$(mktemp -d)
pid=
trap '[ -n "$pid" ] && kill $pid 2>/dev/null; wait 2>/dev/null; rm -rf "${work:?}" || true' EXIT
base=http://127.0.0.1:7795
fail() {
    echo "FAILED: $1" >&2
    tail -5 "$work/service.log" >&2 || true
    exit 1
}
field() { python3 -c 'import json, sys; d = json.load(sys.stdin); print(('"$1"'))'; }

env HOME="$work" XDG_DATA_HOME="$work/share" XDG_CONFIG_HOME="$work/config" TOKENMETER_NAME=drills \
    "$tokenmeter" serve --port 7795 >"$work/service.log" 2>&1 &
pid=$!
for _ in $(seq 1 30); do curl -sf -m 2 "$base/status" >/dev/null && break; sleep 1; done

ids=$(curl -sf "$base/drills" | field '" ".join(x["id"] for x in d["drills"])') || fail "GET /drills"
[ -n "$ids" ] || fail "no drills listed"
echo "drills: $ids"

for id in $ids; do
    brief=$(curl -sf "$base/drill?drill=$id") || fail "GET /drill?drill=$id"
    echo "$brief" | field 'd["question"] != "" and len(d["verdicts"]) == 3' | grep -qx True || fail "$id: a question and the three verdicts"
    echo "$brief" | grep -q '"answer"' && fail "$id: the question gives the answer away"

    check=$(curl -sf "$base/drill/check?drill=$id") || fail "GET /drill/check?drill=$id"
    if [ "$(echo "$check" | field 'd["solvable"]')" != "True" ]; then
        echo "$check" | field '"\n".join("  %s (%s): found %s" % (c["label"], c["anchor"], c.get("found")) for c in d["proofs"] + d["herrings"] if not c["holds"])' >&2
        fail "$id: a figure the drill rests on is gone, so it can't be solved"
    fi

    room=$(curl -sf "$base/drill/room/campus?drill=$id") || fail "GET /drill/room/campus?drill=$id"
    echo "$room" | field 'd["drill"]["banner"].startswith("DRILL") and d["replay"]["label"].startswith("Drill")' | grep -qx True \
        || fail "$id: the room is marked as a drill"
    echo "$room" | field 'len(d["scene"]["plots"]) > 0' | grep -qx True || fail "$id: the room has its plots"
    early=$(echo "$brief" | field 'int(d["from"]) - 3600')
    curl -sf "$base/drill/room/campus?drill=$id&at=$early" | field 'd["replay"]["recorded"]' | grep -qx True \
        || fail "$id: a moment before the recording is kept inside it"

    curl -sf "$base/drill/xray?drill=$id" | field 'len(d["sessions"]) > 0 and d["drill"]["id"]' | grep -qx "$id" \
        || fail "$id: its sessions"
    task=$(echo "$brief" | field 'd["task"]')
    curl -sf "$base/drill/xray/session?drill=$id" | field 'd["tasks"]['"$task"' - 1]["breakdown"]["sentence"]' | grep -q "This task took" \
        || fail "$id: its slow task has a wait strip"

    for verdict in model tool unseen; do
        curl -sf "$base/drill/reveal?drill=$id&verdict=$verdict" | field 'd["gizmo"] != "" and len(d["proofs"]) > 0' | grep -qx True \
            || fail "$id: the reveal after $verdict"
    done
    [ "$(curl -s -o /dev/null -w '%{http_code}' "$base/drill/reveal?drill=$id&verdict=guess")" = 400 ] || fail "$id: an unknown verdict is refused"
done
[ "$(curl -s -o /dev/null -w '%{http_code}' "$base/drill?drill=nothing")" = 404 ] || fail "an unknown drill is 404"

# Nothing of a drill reaches this machine's own pages.
curl -sf "$base/xray?days=14" | grep -q "drill-" && fail "a drill's session shows on the live Sessions page"
curl -sf "$base/room/campus" | grep -q '"drill"' && fail "the live room says drill"
echo "Drills: all solvable, marked, and kept apart."
