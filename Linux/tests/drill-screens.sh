#!/bin/sh
# Checks that each of Gizmo's incident drills can still be solved on screen in the KDE app: opens the app on the
# drill against a running service, walks its pages as a player would (every Machine Room drawer, then Sessions),
# and checks that every figure the drill rests on (GET /drill/check: the ones that prove the answer and the red
# herring) is offered to pin. A change to the pages that hides one fails here: if a UI change makes a mystery
# impossible to solve, we want to know.
#
#   Linux/tests/drill-screens.sh [path to the tokenmeter binary] [path to Linux/kde]
#
# Needs qml (qml-qt6), the Qt Quick modules the app uses, Xvfb, python3 and curl.
set -eu

tokenmeter=$(realpath "${1:-.build/release/tokenmeter}")
kde=$(realpath "${2:-$(dirname "$0")/../kde}")
work=$(mktemp -d)
pids=
trap 'for pid in $pids; do kill $pid 2>/dev/null || true; done; wait 2>/dev/null; rm -rf "${work:?}" || true' EXIT
fail() { echo "FAILED: $1" >&2; exit 1; }
field() { python3 -c 'import json, sys; d = json.load(sys.stdin); print(('"$1"'))'; }

qml=
for candidate in qml6 qml-qt6 /usr/lib/qt6/bin/qml /usr/lib64/qt6/bin/qml; do
    if command -v "$candidate" >/dev/null 2>&1; then qml=$candidate; break; fi
done
[ -n "$qml" ] || fail "Qt 6's qml tool isn't installed"
command -v Xvfb >/dev/null 2>&1 || fail "Xvfb isn't installed"

port=7796
env HOME="$work" XDG_DATA_HOME="$work/share" XDG_CONFIG_HOME="$work/config" TOKENMETER_NAME=drills \
    "$tokenmeter" serve --port $port >"$work/service.log" 2>&1 &
pids="$pids $!"
for _ in $(seq 1 30); do curl -sf -m 2 "http://127.0.0.1:$port/status" >/dev/null && break; sleep 1; done

Xvfb :96 -screen 0 1400x900x24 >/dev/null 2>&1 &
pids="$pids $!"
sleep 1

# The window asks the service at Backend.base; point it at this one.
mkdir -p "$work/kde"
cp -r "$kde/ui" "$kde/app" "$work/kde/"
sed -i "s#property string base: \"http://127.0.0.1:7733\"#property string base: \"http://127.0.0.1:$port\"#" "$work/kde/ui/Backend.qml"
grep -q "127.0.0.1:$port" "$work/kde/ui/Backend.qml" || fail "couldn't point the window at the test service"

for id in $(curl -sf "http://127.0.0.1:$port/drills" | field '" ".join(x["id"] for x in d["drills"])'); do
    log="$work/$id.log"
    DISPLAY=:96 XDG_RUNTIME_DIR="$work" XDG_CONFIG_HOME="$work/config" QT_QUICK_CONTROLS_STYLE=RoomStyle QML_IMPORT_PATH="$work/kde/ui" \
        timeout 90 "$qml" "$work/kde/app/main.qml" -- --drill "$id" --drill-check >"$log" 2>&1 || true
    offered=$(sed -n 's/.*DRILL-ANCHORS //p' "$log" | tail -1)
    [ -n "$offered" ] || { tail -20 "$log" >&2; fail "$id: the window never walked the drill's pages"; }
    missing=$(curl -sf "http://127.0.0.1:$port/drill/check?drill=$id" | OFFERED="$offered" python3 -c '
import json, os, sys
offered = set(json.loads(os.environ["OFFERED"]))
d = json.load(sys.stdin)
gone = [c["label"] + " (" + c["anchor"] + ")" for c in d["proofs"] + d["herrings"] if c["anchor"] not in offered]
print("; ".join(gone))')
    [ -z "$missing" ] || fail "$id: the window no longer offers: $missing"
    echo "$id: every figure the drill rests on can be pinned on screen"
done
