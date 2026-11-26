#!/bin/sh
# Checks Gizmo as a guide on a running service: a first visit pops up once, the presence levels and mutes stick,
# Quiet and Off never pop up, the glossary explains figures and finds them by their words.
#
#   Linux/tests/gizmo-guide.sh [path to the tokenmeter binary]
set -eu

tokenmeter=$(realpath "${1:-.build/release/tokenmeter}")
work=$(mktemp -d)
pid=
trap '[ -n "$pid" ] && kill $pid 2>/dev/null; wait 2>/dev/null; rm -rf "${work:?}" || true' EXIT
base=http://127.0.0.1:7796
fail() {
    echo "FAILED: $1" >&2
    tail -5 "$work/service.log" >&2 || true
    exit 1
}
field() { python3 -c 'import json, sys; d = json.load(sys.stdin); print(('"$1"'))'; }
open_page() { curl -sf -X POST -H 'Content-Type: application/json' -d "{\"page\": \"$1\"}" "$base/gizmo/guide"; }
tell() { curl -sf -X POST -H 'Content-Type: application/json' -d "{\"action\": \"$1\", \"value\": \"$2\"}" "$base/gizmo" >/dev/null; }

env HOME="$work" XDG_DATA_HOME="$work/share" XDG_CONFIG_HOME="$work/config" TOKENMETER_NAME=guide \
    "$tokenmeter" serve --port 7796 >"$work/service.log" 2>&1 &
pid=$!
for _ in $(seq 1 30); do curl -sf -m 2 "$base/status" >/dev/null && break; sleep 1; done

first=$(open_page usage) || fail "POST /gizmo/guide"
[ "$(echo "$first" | field 'd["presence"]')" = helpful ] || fail "Helpful by default"
[ "$(echo "$first" | field 'd["shown"]')" = True ] || fail "Gizmo stands on Usage"
[ "$(echo "$first" | field '(d.get("pop") or {}).get("kind")')" = firstVisit ] || fail "a first visit pops up"
[ "$(open_page usage | field 'd.get("pop")')" = None ] || fail "only the first visit"
[ "$(open_page room | field 'd["shown"]')" = False ] || fail "no dock on the Machine Room"
[ "$(curl -sf "$base/gizmo/notes?page=home" | field 'd["page"]')" = monitor ] || fail "the Mac's home is Monitor"

tell presence quiet
[ "$(open_page insights | field 'd.get("pop")')" = None ] || fail "Quiet never pops up"
[ "$(curl -sf "$base/gizmo" | field 'd["settings"]["presence"]')" = quiet ] || fail "Settings shows Quiet"
tell presence off
[ "$(open_page performance | field 'd["shown"]')" = False ] || fail "Off takes him off the pages"
tell presence chatty
[ "$(open_page sessions | field '(d.get("pop") or {}).get("kind")')" = firstVisit ] || fail "Chatty says the first visit"
[ "$(open_page sessions | field 'd.get("pop") is not None')" = True ] || fail "and always says something"
tell mutePage sessions
[ "$(open_page sessions | field 'd.get("pop") is None and d["muted"]')" = True ] || fail "not on a muted page"
[ "$(curl -sf "$base/gizmo" | field 'd["settings"]["mutedPages"]')" = "['Sessions']" ] || fail "Settings lists the muted page"
tell unmuteAll ""
tell snooze ""
[ "$(open_page lab | field 'd.get("pop") is None and d["snoozed"]')" = True ] || fail "quiet until tomorrow"
curl -s -X POST -H 'Content-Type: application/json' -d '{"action": "presence", "value": "loud"}' "$base/gizmo" | grep -q "chatty, helpful, quiet or off" \
    || fail "an unknown presence is refused"

[ "$(curl -sf "$base/gizmo/glossary?q=where%20is%20first%20token" | field 'd[0]["id"]')" = performance.firstToken ] || fail "the glossary finds a figure"
[ "$(curl -sf "$base/gizmo/glossary?page=monitor" | field 'len(d) >= 10')" = True ] || fail "Monitor's figures"
[ "$(curl -sf "$base/gizmo/explain?figure=monitor.gpu" | field 'd["figure"]["title"]')" = GPU ] || fail "a figure explained"
curl -s -o /dev/null -w '%{http_code}' "$base/gizmo/explain?figure=nope" | grep -qx 404 || fail "an unknown figure is a 404"
tell explained monitor.gpu
[ "$(curl -sf "$base/gizmo/notes?page=usage" | field 'len(d["tour"])')" = 3 ] || fail "Usage has a three-stop tour"
tell tour usage
[ "$(curl -sf "$base/gizmo/notes?page=usage" | field 'd["toured"]')" = True ] || fail "a tour is taken once"
[ "$(curl -sf "$base/gizmo" | field 'd["settings"]["explained"] >= 4 and not d["settings"]["tourGuide"]')" = True ] || fail "a tour's stops count as explained"
ask() { curl -s -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' -d "{\"page\": \"usage\", \"question\": \"$1\"}" "$base/gizmo/ask"; }
[ "$(ask 'why so slow')" = 409 ] || fail "Ask Gizmo is off by default"
curl -s -o /dev/null -w '%{http_code}' "$base/gizmo/ask" | grep -qx 404 || fail "nothing asked yet"
tell ask on
[ "$(curl -sf "$base/gizmo" | field 'd["settings"]["ask"]')" = True ] || fail "Ask Gizmo turns on"
[ "$(ask '')" = 409 ] || fail "an empty question is refused"
[ "$(ask 'why so slow')" = 409 ] || fail "no model to ask, so refused"
echo "Gizmo's guide: ok"
