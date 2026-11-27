#!/bin/sh
# Checks targets across a mesh of two services, ada (7787) and bo (7788), where only bo watches a stand-in
# llama.cpp server (18096): ada's GET /targets lists bo's servers and offers them, ada adds a target on bo through
# `tokenmeter targets add … --machine bo` (bo judges it and lists it as its own), changes and removes it from ada,
# adds an "every server" target on every machine at once, and a question not sealed with a member's key is refused.
#
#   Linux/tests/targets-remote.sh [path to the tokenmeter binary]
set -eu

tokenmeter=$(realpath "${1:-.build/release/tokenmeter}")
here=$(dirname "$(realpath "$0")")
work=$(mktemp -d)
pids=
trap 'for pid in $pids; do kill $pid 2>/dev/null || true; done; wait 2>/dev/null; rm -rf "$work" || true' EXIT
fail() {
    echo "FAILED: $1" >&2
    for name in ada bo; do [ -f "$work/$name.log" ] && { echo "--- $name" >&2; tail -8 "$work/$name.log" >&2; }; done
    exit 1
}
field() { python3 -c 'import json, sys; d = json.load(sys.stdin); print(('"$1"'))'; }
address=$(python3 -c 'import socket; s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.connect(("10.255.255.255", 1)); print(s.getsockname()[0])')
serve() { # name port
    mkdir -p "$work/$1"
    env HOME="$work/$1" XDG_DATA_HOME="$work/$1/share" XDG_CONFIG_HOME="$work/$1/config" TOKENMETER_NAME="$1" \
        "$tokenmeter" serve --port "$2" >"$work/$1.log" 2>&1 &
    pids="$pids $!"
}
until_is() { # url expression expected what
    for _ in $(seq 40); do
        value=$(curl -sf -m 15 "$1" | field "$2" 2>/dev/null || true)
        [ "$value" = "$3" ] && return 0
        sleep 2
    done
    fail "$4 (got: $value)"
}
ada=http://127.0.0.1:7787; bo=http://127.0.0.1:7788
targets() { "$tokenmeter" targets "$@" --port 7787; }

python3 "$here/fake_llama.py" 18096 quiet &
pids="$pids $!"
serve ada 7787
serve bo 7788
for url in $ada $bo; do until_is $url/mesh 'len(d["members"])' 1 "a service didn't start"; done
curl -sf -m 10 -X POST $bo/engines -d '{"kind":"llamacpp","name":"Stand-in","port":18096}' >/dev/null || fail "the stand-in wasn't added"
until_is $bo/targets '"localhost:18096" in [s["server"] for s in d["servers"]]' "True" "bo doesn't list its server"
targets add success --server localhost:18096 --machine bo 2>&1 | grep -q "No machine of the mesh is called bo" || fail "set bo before it was a member"

HOME="$work/bo" "$tokenmeter" join "$address:7787" --port 7788 >/dev/null || fail "tokenmeter join"
until_is $ada/mesh '[r["name"] for r in d["requests"]]' "['bo']" "bo's request didn't reach ada"
HOME="$work/ada" "$tokenmeter" mesh allow bo --port 7787 >/dev/null || fail "tokenmeter mesh allow"
until_is $ada/mesh 'sorted(m["name"] for m in d["members"] if m["online"])' "['ada', 'bo']" "bo didn't join"
until_is $bo/mesh 'sorted(m["name"] for m in d["members"] if m["online"])' "['ada', 'bo']" "bo doesn't know ada yet"

# ada lists bo with its server, and can set it.
until_is $ada/targets '[(m["name"], m["here"], m["canSet"], [s["server"] for s in m["servers"]]) for m in d["machines"]]' \
    "[('ada', True, True, []), ('bo', False, True, ['localhost:18096'])]" "ada doesn't offer bo's servers"
targets | grep -q "Servers on bo: localhost:18096" || fail "tokenmeter targets lists bo's servers"

# A target on bo, added from ada: bo keeps and judges it; ada shows it under bo.
targets add first-token 2 --server localhost:18096 --model test-model-q4 --machine bo \
    | grep -q "First token under 2 s for 95% of requests (test-model-q4 on localhost:18096 on bo)" || fail "adding a target on bo"
curl -sf $bo/targets | field '[(t["server"], t["figure"], t.get("machine")) for t in d["targets"]]' | grep -qx "\[('localhost:18096', 'firstToken', None)\]" \
    || fail "bo doesn't have the target as its own"
curl -sf $ada/targets | field '[t["server"] for t in d["targets"] if "machine" not in t]' | grep -qx "\[\]" || fail "ada kept bo's target as its own"
targets add first-token 3 --server localhost:18096 --model test-model-q4 --machine bo 2>&1 | grep -q "already has" || fail "bo's refusal wasn't passed on"
curl -sf "$ada/targets/normal?server=localhost:18096&figure=firstToken&machine=bo" | field 'd["why"]' | grep -q "Fewer than 20" || fail "Start From Normal on bo"
curl -sf -X POST $ada/targets/check -d '{"machine":"bo","server":"localhost:18096","figure":"firstToken","threshold":2,"percent":95}' \
    | field 'd["sentence"]' | grep -q "Nothing in the last 7 days" || fail "Check Against Last Week on bo"

id=$(curl -sf $bo/targets | field 'd["targets"][0]["id"]')
targets alert "$id" off --machine bo | grep -q ", no alert" || fail "switching bo's target's alert from ada"
curl -sf $bo/targets | field 'd["targets"][0]["alert"]' | grep -qx False || fail "bo's alert switch didn't change"

# Every server on every machine at once; each machine keeps one and judges it on its own.
targets add success --machine all --percent 99 | grep -q "Added on 2 of 2 machines." || fail "adding on every machine"
for url in $ada $bo; do
    curl -sf $url/targets | field '[(t["server"], t["scope"]) for t in d["targets"] if "machine" not in t and t["figure"] == "success"]' \
        | grep -qx "\[('\*', 'every model on every server')\]" || fail "$url didn't get the every-server target"
done
curl -s -X POST $ada/targets -d "{\"action\":\"remove\",\"id\":\"$id\",\"machine\":\"all\"}" | grep -q "can only be added" || fail "removed on every machine at once"
targets remove "$id" --machine bo >/dev/null || fail "removing bo's target from ada"
curl -sf $bo/targets | field '[t["figure"] for t in d["targets"]]' | grep -qx "\['success'\]" || fail "bo's target wasn't removed"

# Only this machine changes targets, and only a member, with its own key, may ask another's.
curl -s -o /dev/null -w '%{http_code}' -X POST $bo/mesh/targets -d '{"sealed":"x"}' | grep -qx 403 || fail "a stranger asked bo"
grep -q "ada changed this machine's targets (add)" "$work/bo.log" || fail "bo's log doesn't say who changed it"
echo "targets on every machine: all checks passed"
