#!/bin/sh
# Checks what the Monitor, Usage and Settings pages ask beyond the status report, against a service already
# running on port 7733 that watches at least one server (CI starts both; by hand: `tokenmeter serve` and
# `python3 Linux/tests/fake_llama.py`). Starts a second service on port 7744, as another machine would run.
#
#   Linux/tests/machines.sh [path to the tokenmeter binary]
set -eu

tokenmeter=${1:-.build/release/tokenmeter}
here=http://127.0.0.1:7733
field() { python3 -c 'import json,sys; d=json.load(sys.stdin); print(eval(sys.argv[1]))' "$1"; }
fail() { echo "FAILED: $1" >&2; exit 1; }

# The Monitor's details: every server has a place, and a saved order comes back.
places=$(curl -sf $here/monitor | field '" ".join(s["place"] for s in d["servers"])')
[ -n "$places" ] || fail "no server in /monitor"
first=${places%% *}
curl -sf -X POST $here/monitor -d '{"order":["elsewhere:1","'"$first"'"]}' | field 'd["order"]' | grep -q "'elsewhere:1', '$first'" || fail "the card order wasn't saved"
curl -sf $here/monitor | field 'd["order"][1]' | grep -q "$first" || fail "the card order wasn't kept"
if curl -sf -X POST $here/monitor -d '{}' >/dev/null; then fail "an order with nothing in it was taken"; fi
curl -sf -X POST $here/monitor -d '{"order":[]}' >/dev/null

# The charts' longer history and the reading comparison answer in the shape the pages read.
curl -sf "$here/history?span=hour" | field 'sorted(d)' | grep -q "'samples', 'series'" || fail "/history"
curl -sf "$here/reading?prompt=5000000&output=200000" | field 'd["headline"] + " / " + d["next"] + " / " + d["wrote"]' | grep -q "A Song of Ice and Fire / The Wheel of Time / about" || fail "/reading"
curl -sf "$here/reading?prompt=999999999999999999999&output=-5" | field 'd["time"]' >/dev/null || fail "/reading with wild numbers"

# Another machine: a second service, with its own settings, on another port.
address=$(python3 -c 'import socket; s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.connect(("10.255.255.255", 1)); print(s.getsockname()[0])')
other=$(mktemp -d)
HOME=$other XDG_DATA_HOME=$other/share XDG_CONFIG_HOME=$other/config "$tokenmeter" serve --port 7744 &
service=$!
# The service saves what it counted as it stops, so it is waited for before its folder goes.
trap 'kill $service 2>/dev/null; wait $service 2>/dev/null; rm -rf "$other" || true' EXIT
sleep 4

# It answers other machines from the start. Kept to itself it answers this machine only; open, others read
# /status and /metrics and nothing else. It stays out of the mesh here (see mesh.sh), so what follows is what
# a machine that is only read gives away.
curl -sf -m 3 http://$address:7744/status >/dev/null || fail "a new service didn't answer the network"
curl -sf -X POST http://127.0.0.1:7744/settings -d '{"shareStatus":false,"meshInvitations":false}' | field 'd["shareStatus"], d["meshInvitations"]' | grep -q "(False, False)" || fail "the service wasn't kept to itself"
if curl -sf -m 3 http://$address:7744/status >/dev/null; then fail "the endpoint answered the network while kept to itself"; fi
curl -sf -X POST http://127.0.0.1:7744/settings -d '{"shareStatus":true}' | field 'd["shareStatus"], d["shareForced"], d["statusPort"]' | grep -q "(True, False, 7744)" || fail "sharing wasn't switched on"
curl -sf -m 3 http://$address:7744/status | field 'd["app"]' | grep -q Tokenmeter || fail "the shared endpoint didn't answer the network"
curl -sf -m 3 http://$address:7744/metrics >/dev/null || fail "/metrics wasn't shared"
for path in /usage /engines /settings /machines /monitor /agents /gizmo; do
  if curl -sf -m 3 http://$address:7744$path >/dev/null; then fail "$path was readable from the network"; fi
done
if curl -sf -m 3 -X POST http://$address:7744/settings -d '{"shareStatus":false}' >/dev/null; then fail "a setting was changed from the network"; fi

# This service watches it: added by address, it shows online with its status report.
curl -s -X DELETE "$here/machines?address=$address:7744" >/dev/null || true   # left by a run that stopped early
curl -sf -X POST $here/machines -d '{"address":"'"$address"':7744"}' | field 'd["machines"][0]["address"]' | grep -q ":7744" || fail "the machine wasn't added"
if curl -sf -X POST $here/machines -d '{"address":"not a host"}' >/dev/null; then fail "a bad address was taken"; fi
if curl -sf -X POST $here/machines -d '{"address":"'"$address"':7744"}' >/dev/null; then fail "a machine was added twice"; fi
# This machine's own endpoint isn't another machine; another Tokenmeter on another port of it is.
for self in "$address" "$address:7733" 127.0.0.1 localhost "[::1]:7733" "$(hostname)"; do
  if curl -sf -X POST $here/machines -d '{"address":"'"$self"'"}' >/dev/null; then fail "this machine was added as $self"; fi
done
curl -s -X POST $here/machines -d '{"address":"localhost"}' | grep -q "is this computer itself" || fail "no reason given for this machine"
for try in 1 2 3 4 5 6; do
  sleep 3
  curl -sf $here/machines | field 'd["machines"][0]["online"]' | grep -q True && break
done
curl -sf $here/machines | field 'd["machines"][0]["online"], d["machines"][0]["report"]["app"], d["machines"][0]["report"]["schema"]' | grep -q "(True, 'Tokenmeter', 1)" || fail "the machine didn't show online"

# The Servers section: this machine first, then that one with its own figures and charts, read over the
# network from /machine/history, which other machines may read like /status.
curl -sf $here/servers | field '[s["id"] for s in d["servers"]][0], d["servers"][0]["local"], d["servers"][0]["supported"]' | grep -q "('here', True, True)" || fail "/servers didn't list this machine first"
curl -sf "$here/server?id=here&span=minutes" | field 'd["stats"]["memory"]["totalGB"] > 0, len(d["stats"]["cpu"]["cores"]) > 0, len(d["points"]) > 0, len(d["engines"]) > 0' | grep -q "(True, True, True, True)" || fail "this machine's Servers page"
curl -sf "$here/server?id=here&span=minutes" | field '"memoryGB" in d["stats"]["headroom"], type(d["stats"]["processes"]).__name__, d["todayOutput"] >= 0, d["cloudOutput"] > 0, "tps" in d["points"][-1]' | grep -q "(True, 'list', True, True, True)" || fail "tokens per watt, headroom or processes on this machine's page"
curl -sf "$here/server?id=here&span=minutes" | field '[p["port"] for p in d["stats"]["processes"]]' | grep -q 8080 || fail "the engine's process wasn't in the process table"
curl -sf -m 3 "http://$address:7744/machine/history?since=0" | field 'sorted(d)' | grep -q "'minutes', 'recent'" || fail "/machine/history wasn't shared"
for try in 1 2 3 4 5 6; do
  sleep 3
  curl -sf "$here/server?id=$address:7744" | field 'len(d["points"]) > 0' | grep -q True && break
done
curl -sf "$here/server?id=$address:7744&span=minutes" | field 'd["online"], d["supported"], len(d["points"]) > 0, d["stats"]["info"]["cores"] > 0' | grep -q "(True, True, True, True)" || fail "the other machine's Servers page"
curl -sf "$here/server?id=$address:7744&span=day" | field 'type(d["points"]).__name__' | grep -q list || fail "the other machine's day of charts"
# The Monitor's GPU Load chart: this machine first, then that one. Graphics only: memory has its own chart on
# the Servers page, and a machine without a graphics card (as on CI) has a line with no points.
curl -sf "$here/gpu?span=minutes" | field '[l["id"] for l in d["lines"]], [l["memory"] for l in d["lines"]], type(d["lines"][0]["points"]).__name__' \
  | grep -q "(\['here', '$address:7744'\], \[False, False\], 'list')" || fail "/gpu didn't list both machines, graphics only"
curl -sf "$here/gpu?span=minutes" | field '[l for l in d["lines"] if l["id"] == "'"$address"':7744"][0]["online"]' | grep -q True || fail "/gpu didn't show the other machine online"
curl -sf "$here/gpu?span=day" | field 'type(d["lines"][0]["points"]).__name__' | grep -q list || fail "/gpu for a day"
if curl -sf -m 3 http://$address:7744/gpu >/dev/null; then fail "/gpu was readable from the network"; fi
if curl -sf "$here/server?id=nowhere" >/dev/null; then fail "a machine that isn't listed got a page"; fi
curl -sf -X POST $here/servers -d '{"rate":0.25,"currency":"€"}' | field 'd["rate"], d["currency"]' | grep -q "(0.25, '€')" || fail "the electricity price wasn't saved"
if curl -sf -X POST $here/servers -d '{"rate":-1}' >/dev/null; then fail "a negative price was taken"; fi
if curl -sf -m 3 -X POST http://$address:7744/servers -d '{"rate":1}' >/dev/null; then fail "the price was changed from the network"; fi
curl -sf -X POST $here/servers -d '{"rate":0}' >/dev/null

# An engine saved there comes along in its report, without its API key, and goes when it is removed there.
curl -sf -X POST http://127.0.0.1:7744/engines -d '{"kind":"llamacpp","name":"Shared one","server":"127.0.0.1","port":8099,"apiKey":"sk-not-to-be-shared"}' >/dev/null || fail "an engine wasn't saved on the other machine"
for try in 1 2 3 4 5 6; do
  sleep 3
  curl -sf $here/machines | field 'len(d["machines"][0]["report"].get("engines", []))' | grep -q 1 && break
done
curl -sf $here/machines | field '[(e["name"], e["kind"], e["kindName"], e["host"], e["port"]) for e in d["machines"][0]["report"]["engines"]]' | grep -q "\[('Shared one', 'llamacpp', 'llama.cpp', '127.0.0.1', 8099)\]" || fail "the other machine's engine wasn't listed"
if curl -sf $here/machines | grep -q "sk-not-to-be-shared\|apiKey"; then fail "an API key came along with the engine"; fi
if curl -sf -m 3 http://$address:7744/status | grep -q "sk-not-to-be-shared\|apiKey"; then fail "the status report carries an API key"; fi
curl -sf $here/engines | field '[e["name"] for e in d["engines"]]' | grep -q "Shared one" && fail "the other machine's engine was saved here"
shared=$(curl -sf http://127.0.0.1:7744/engines | field 'd["engines"][0]["id"]')
curl -sf -X DELETE "http://127.0.0.1:7744/engines?id=$shared" >/dev/null || fail "the engine wasn't removed on the other machine"
for try in 1 2 3 4 5 6; do
  sleep 3
  curl -sf $here/machines | field '"engines" in d["machines"][0]["report"]' | grep -q False && break
done
curl -sf $here/machines | field '"engines" in d["machines"][0]["report"]' | grep -q False || fail "a removed engine stayed listed"

# Its usage history stays its own until it is shared. Shared, this service shows it by machine, and "all"
# counts the server both services watch once.
if curl -sf -m 3 "http://$address:7744/shared/history" >/dev/null; then fail "the usage history was readable before it was shared"; fi
total='sum(day["prompt"] + day["output"] for day in d["days"].values())'
curl -sf -X POST http://127.0.0.1:7744/settings -d '{"shareHistory":true}' | field 'd["shareHistory"]' | grep -q True || fail "sharing the history wasn't switched on"
curl -sf -m 5 "http://$address:7744/shared/history?since=0" | field 'all(k in d for k in ["activity", "days", "gizmo", "host", "rows", "schema", "servers"])' | grep -q True || fail "the shared history didn't answer"
if curl -sf -m 3 -X POST http://$address:7744/settings -d '{"shareHistory":false}' >/dev/null; then fail "history sharing was changed from the network"; fi
for try in 1 2 3 4 5 6 7 8 9 10 11 12 13 14; do
  sleep 3
  curl -sf $here/machines | field 'd["machines"][0]["sharesHistory"]' | grep -q True && break
done
curl -sf $here/machines | field 'd["machines"][0]["sharesHistory"]' | grep -q True || fail "the machine's history didn't arrive"
curl -sf $here/machines | field 'd["machines"][0]["cards"]' | grep -q "\[\]" || fail "a server this machine watches itself got a second card"
theirs=$(curl -sf "$here/usage?machine=$address:7744" | field "$total")
[ "$theirs" -gt 0 ] || fail "the machine's usage was empty"
mine=$(curl -sf "$here/usage?machine=here" | field "$total")
both=$(curl -sf "$here/usage?machine=all" | field "$total")
[ "$both" -ge "$mine" ] && [ "$both" -lt $((mine + theirs)) ] || fail "a server both machines watch was counted twice ($mine here, $theirs there, $both together)"
curl -sf "$here/performance?range=all&machine=$address:7744" | field 'd["logged"] > 0' | grep -q True || fail "the machine's requests weren't in Performance"
curl -sf "$here/costs?range=all&machine=all" | field 'd["cost"] >= 0' | grep -q True || fail "/costs with a machine"
curl -sf -X POST http://127.0.0.1:7744/settings -d '{"shareHistory":false}' | field 'd["shareHistory"]' | grep -q False || fail "sharing the history wasn't switched off"
if curl -sf -m 3 "http://$address:7744/shared/history" >/dev/null; then fail "the usage history was still readable"; fi
for try in 1 2 3 4 5 6 7 8 9 10 11 12 13 14; do
  sleep 3
  curl -sf $here/machines | field 'd["machines"][0]["sharesHistory"]' | grep -q False && break
done
curl -sf $here/machines | field 'd["machines"][0]["sharesHistory"]' | grep -q False || fail "the history was kept after sharing stopped"

# Switched off again, the port answers this machine only, and the setting holds.
curl -sf -X POST http://127.0.0.1:7744/settings -d '{"shareStatus":false}' | field 'd["shareStatus"]' | grep -q False || fail "sharing wasn't switched off"
if curl -sf -m 3 http://$address:7744/status >/dev/null; then fail "the endpoint still answered the network"; fi
curl -sf http://127.0.0.1:7744/status >/dev/null || fail "the endpoint stopped answering this machine"
curl -sf -X DELETE "$here/machines?address=$address:7744" | field 'd["machines"]' | grep -q "\[\]" || fail "the machine wasn't removed"
echo "Other machines, their Servers pages, their engines and shared history, sharing, the Monitor's details, history and reading: all as expected."
