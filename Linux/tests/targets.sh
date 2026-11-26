#!/bin/sh
# Checks targets on one service (port 7786) watching a stand-in llama.cpp server (port 18095): `tokenmeter targets`
# adds and lists them, refuses what is wrong, Start From Normal says when there are too few requests, a
# "server answering" target notes the server's uptime, /metrics has the Grafana lines, and removing one works.
#
#   Linux/tests/targets.sh [path to the tokenmeter binary]
set -eu

tokenmeter=$(realpath "${1:-.build/release/tokenmeter}")
here=$(dirname "$(realpath "$0")")
work=$(mktemp -d)
pids=
trap 'for pid in $pids; do kill $pid 2>/dev/null || true; done; wait 2>/dev/null; rm -rf "$work" || true' EXIT
fail() { echo "FAILED: $1" >&2; tail -8 "$work/tm.log" >&2; exit 1; }
field() { python3 -c 'import json, sys; d = json.load(sys.stdin); print(('"$1"'))'; }
until_is() { # url expression expected what [tries]
    for _ in $(seq "${5:-45}"); do
        value=$(curl -sf -m 5 "$1" | field "$2" 2>/dev/null || true)
        [ "$value" = "$3" ] && return 0
        sleep 2
    done
    fail "$4 (got: $value)"
}
tm=http://127.0.0.1:7786
targets() { "$tokenmeter" targets "$@" --port 7786; }

python3 "$here/fake_llama.py" 18095 quiet &
pids="$pids $!"
mkdir -p "$work/home"
env HOME="$work/home" XDG_DATA_HOME="$work/home/share" XDG_CONFIG_HOME="$work/home/config" TOKENMETER_NAME=spark \
    "$tokenmeter" serve --port 7786 >"$work/tm.log" 2>&1 &
pids="$pids $!"
until_is $tm/targets 'd["targets"]' "[]" "the service didn't start"
curl -sf -m 10 -X POST $tm/engines -d '{"kind":"llamacpp","name":"Stand-in","port":18095}' >/dev/null || fail "the stand-in wasn't added"
until_is $tm/targets '"localhost:18095" in [s["server"] for s in d["servers"]]' "True" "the server isn't listed for targets"

targets | grep -q "None yet" || fail "tokenmeter targets with none"
targets add first-token --server localhost:18095 2>&1 | grep -q "Say the seconds" || fail "took a time with no seconds"
targets add first-token 2 --server localhost:18095 --percent 100 2>&1 | grep -q "50 up to" || fail "took 100%"
targets add up --server localhost:18095 --model x 2>&1 | grep -q "whole server" || fail "took a model for up"
targets add first-token 2 --server localhost:18095 --model test-model-q4 | grep -q "First token under 2 s for 95% of requests (test-model-q4 on localhost:18095)" \
    || fail "tokenmeter targets add first-token"
targets add first-token 3 --server localhost:18095 --model test-model-q4 2>&1 | grep -q "already has" || fail "took the same target twice"
targets add up --server localhost:18095 | grep -q "Server answering 99.5% of the time (every model on localhost:18095)" || fail "tokenmeter targets add up"
targets | grep -q "Nothing to judge yet" || fail "a target with no requests isn't green"
targets normal first-token --server localhost:18095 --model test-model-q4 | grep -q "Fewer than 20 requests" || fail "Start From Normal with too few"

curl -sf -X POST $tm/targets/check -d '{"server":"localhost:18095","model":"test-model-q4","figure":"firstToken","threshold":2,"percent":95}' \
    | field 'd["sentence"]' | grep -q "Nothing in the last 7 days" || fail "Check Against Last Week with nothing"
curl -s -X POST $tm/targets/check -d '{"server":"localhost:18095","figure":"firstToken","percent":95}' | grep -q "seconds" || fail "Check Against Last Week took a time with no seconds"
curl -sf $tm/targets | field 'len(d["targets"])' | grep -qx 2 || fail "Check Against Last Week added a target"

# The server answering is noted, and judged within a minute; the Grafana lines follow.
until_is $tm/targets '[t["status"]["state"] for t in d["targets"] if t["figure"] == "up"]' "['tooFew']" "uptime wasn't noted" 100
curl -sf $tm/metrics | grep -q 'tokenmeter_target_burn_rate{target=".*",server="localhost:18095",model="",figure="up",window="5m"} 0' || fail "/metrics burn rate"
curl -sf $tm/metrics | grep -q 'tokenmeter_target_budget_remaining{.*figure="up"} 1' || fail "/metrics budget"

id=$(curl -sf $tm/targets | field '[t["id"] for t in d["targets"] if t["figure"] == "firstToken"][0]')
targets alert "$id" off | grep -q ", no alert" || fail "tokenmeter targets alert off"
curl -s -X POST $tm/targets -d "{\"action\":\"update\",\"id\":\"$id\",\"percent\":120}" | grep -q "50 up to" || fail "an update out of bounds"
targets remove "$id" | grep -q "First token" && fail "the target wasn't removed"
curl -s -o /dev/null -w '%{http_code}' -X POST $tm/targets -d '{"action":"remove","id":"nope"}' | grep -qx 404 || fail "removing a target that isn't there"
echo "targets: all checks passed"
