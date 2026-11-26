#!/bin/sh
# Checks alerts across a mesh of two services, ada and bo, on ports 7781 and 7782, with a stand-in ntfy server
# (port 7793) and a stand-in llama.cpp server on bo (port 18093): bo hands its alert to ada, the mesh's sender
# (first by name), which sends it with bo's name; the all clear waits for the rate limit and goes once it is
# lifted; the alert log says what happened on both; and with ada gone, bo sends its own alerts.
# `tokenmeter alerts` shows and changes the settings.
#
#   Linux/tests/alerts.sh [path to the tokenmeter binary]
set -eu

tokenmeter=$(realpath "${1:-.build/release/tokenmeter}")
here=$(dirname "$(realpath "$0")")
work=$(mktemp -d)
pids=
trap 'for pid in $pids; do kill $pid 2>/dev/null || true; done; wait 2>/dev/null; rm -rf "$work" || true' EXIT
fail() {
    echo "FAILED: $1" >&2
    for name in ada bo; do [ -f "$work/$name.log" ] && { echo "--- $name" >&2; tail -8 "$work/$name.log" >&2; }; done
    [ -f "$work/sent.jsonl" ] && { echo "--- ntfy" >&2; cat "$work/sent.jsonl" >&2; }
    exit 1
}
field() { python3 -c 'import json, sys; d = json.load(sys.stdin); print(('"$1"'))'; }
address=$(python3 -c 'import socket; s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.connect(("10.255.255.255", 1)); print(s.getsockname()[0])')
serve() { # name port
    mkdir -p "$work/$1"
    env HOME="$work/$1" XDG_DATA_HOME="$work/$1/share" XDG_CONFIG_HOME="$work/$1/config" TOKENMETER_NAME="$1" \
        "$tokenmeter" serve --port "$2" >"$work/$1.log" 2>&1 &
    eval "pid_$1=$!"
    pids="$pids $!"
}
until_is() { # url expression expected what [tries]
    for _ in $(seq "${5:-40}"); do
        got=$(curl -sf -m 5 "$1" | field "$2" 2>/dev/null || true)
        [ "$got" = "$3" ] && return 0
        sleep 2
    done
    fail "$4 (got: $got)"
}
sent() { # expression over the lines ntfy took
    python3 -c 'import json, sys; d = [json.loads(l) for l in open(sys.argv[1])] if __import__("os").path.exists(sys.argv[1]) else []; print(('"$1"'))' "$work/sent.jsonl"
}
until_sent() { # expression expected what
    for _ in $(seq 40); do [ "$(sent "$1")" = "$2" ] && return 0; sleep 2; done
    fail "$3 (got: $(sent "$1"))"
}
ada=http://127.0.0.1:7781; bo=http://127.0.0.1:7782

python3 "$here/fake_ntfy.py" 7793 "$work/sent.jsonl" &
pids="$pids $!"
python3 "$here/fake_llama.py" 18093 quiet &
llama=$!
pids="$pids $llama"
serve ada 7781
serve bo 7782
for url in $ada $bo; do until_is $url/mesh 'len(d["members"])' 1 "a service didn't start"; done

# The defaults: 1 alert every 2 minutes, this machine the sender.
"$tokenmeter" alerts --port 7782 | grep -q "Rate limit: 1 alert every 2 minutes" || fail "tokenmeter alerts: the default rate limit"
"$tokenmeter" alerts --port 7782 | grep -q "This machine sends the mesh's alerts" || fail "alone, bo sends its own"
"$tokenmeter" alerts rate 0 1 --port 7782 2>/dev/null && fail "took 0 alerts"
"$tokenmeter" alerts on nothing --port 7782 2>/dev/null && fail "switched on an alert that doesn't exist"

# bo joins ada's mesh; ada comes first by name, so it sends.
HOME="$work/bo" "$tokenmeter" join "$address:7781" --port 7782 >/dev/null || fail "tokenmeter join"
until_is $ada/mesh '[r["name"] for r in d["requests"]]' "['bo']" "bo's request didn't reach ada"
HOME="$work/ada" "$tokenmeter" mesh allow bo --port 7781 >/dev/null || fail "tokenmeter mesh allow"
until_is $bo/mesh 'sorted(m["name"] for m in d["members"] if m["online"])' "['ada', 'bo']" "bo didn't join"
until_is $bo/settings 'd["alertSender"], d["alertSenderIsHere"]' "('ada', False)" "bo doesn't see ada as the sender"
curl -sf $ada/settings | field 'd["alertSenderIsHere"]' | grep -q True || fail "ada doesn't see itself as the sender"
"$tokenmeter" alerts --port 7782 | grep -q "ada sends the mesh's alerts" || fail "tokenmeter alerts names the sender"

# ntfy is set on ada only. bo watches a server, which stops.
curl -sf -X POST $ada/settings -d '{"alertNtfyURL":"http://127.0.0.1:7793/tm-ada"}' >/dev/null || fail "ada's topic"
"$tokenmeter" alerts on server-down --port 7782 | grep -q "on   server-down" || fail "tokenmeter alerts on"
curl -sf -m 10 -X POST $bo/engines -d '{"kind":"llamacpp","name":"Stand-in","port":18093}' >/dev/null || fail "the stand-in wasn't added"
until_is $bo/status '[s["status"] for s in d["servers"]]' "['online']" "the stand-in isn't online"
sleep 35
kill $llama
until_sent 'len(d), d[0]["title"] if d else None' "(1, 'test-model-q4 stopped')" "the stop didn't reach ntfy through ada"
sent 'd[0]["topic"], d[0]["tags"], d[0]["priority"]' | grep -q "('tm-ada', \['rotating_light', 'bo'\], 5)" || fail "the alert is Critical and names bo"
until_is "$bo/alerts/log" '[(e["outcome"], e["outcomeText"]) for e in d["entries"]][:1]' "[('handed', 'Handed to ada')]" "bo's log"
until_is "$ada/alerts/log" '[(e["machine"], e["outcome"], e["outcomeText"]) for e in d["entries"]][:1]' "[('bo', 'sent', 'Sent to ntfy')]" "ada's log"

# It comes back: the all clear is held by the rate limit, and goes once the limit is lifted.
python3 "$here/fake_llama.py" 18093 quiet &
pids="$pids $!"
until_is "$ada/alerts/log" '[(e["outcome"], e["resolved"]) for e in d["entries"]][:1]' "[('held', True)]" "the all clear wasn't held"
sent 'len(d)' | grep -qx 1 || fail "the all clear went out within the rate limit"
"$tokenmeter" alerts rate 5 0 --port 7781 | grep -q "Rate limit: No limit" || fail "tokenmeter alerts rate"
until_sent 'len(d), d[-1]["title"], d[-1]["tags"][0]' "(2, 'test-model-q4 is answering again', 'white_check_mark')" "the held all clear didn't go"
"$tokenmeter" alerts log --port 7781 | grep -q "Clear .*test-model-q4 is answering again (bo): Sent to ntfy" || fail "tokenmeter alerts log"

# ada stops: bo can't hand on, so it sends its own (here: that ada stopped answering).
curl -sf -X POST $bo/settings -d '{"alertNtfyURL":"http://127.0.0.1:7793/tm-bo","alertMachineOffline":true}' >/dev/null
kill $pid_ada
until_sent '[(x["topic"], x["title"]) for x in d][2:]' "[('tm-bo', 'ada stopped answering')]" "bo didn't send its own with ada gone"
until_is $bo/settings 'd["alertSender"]' "bo" "bo didn't take over as the sender" 30
echo "alerts: all checks passed"
