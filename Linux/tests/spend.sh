#!/bin/sh
# Checks the cost ledger on one service (port 7788): a stand-in LiteLLM (port 14000) whose spend logs carry a key
# alias and a paid cloud call with only its key's hash, and the Engine Proxy (port 18971) in front of a stand-in
# server (port 18970) passing two different keys. GET /spend must count each key apart, keep the reported spend,
# show only fingerprints (never a key), `tokenmeter spend name` must name one, and a daily cap must alert.
#
#   Linux/tests/spend.sh [path to the tokenmeter binary]
set -eu

tokenmeter=$(realpath "${1:-.build/release/tokenmeter}")
here=$(dirname "$(realpath "$0")")
work=$(mktemp -d)
pids=
trap 'for pid in $pids; do kill $pid 2>/dev/null || true; done; wait 2>/dev/null; rm -rf "${work:?}" || true' EXIT
fail() { echo "FAILED: $1" >&2; tail -8 "$work/tm.log" >&2; curl -s -m 5 "$tm/spend" >&2 || true; exit 1; }
field() { python3 -c 'import json, sys; d = json.load(sys.stdin); print(('"$1"'))'; }
until_is() { # url expression expected what [tries]
    for _ in $(seq "${5:-45}"); do
        value=$(curl -sf -m 5 "$1" | field "$2" 2>/dev/null || true)
        [ "$value" = "$3" ] && return 0
        sleep 2
    done
    fail "$4 (got: $value)"
}
tm=http://127.0.0.1:7788

python3 "$here/fake_litellm.py" 14000 --no-metrics &
pids="$pids $!"
python3 "$here/fake_stream.py" 18970 &
pids="$pids $!"
mkdir -p "$work/home"
env HOME="$work/home" XDG_DATA_HOME="$work/home/share" XDG_CONFIG_HOME="$work/home/config" TOKENMETER_NAME=spark \
    "$tokenmeter" serve --port 7788 >"$work/tm.log" 2>&1 &
pids="$pids $!"
until_is $tm/spend 'd["by"]' "key" "the service didn't start"
curl -sf -m 10 -X POST $tm/engines -d '{"kind":"litellm","name":"Gateway","port":14000,"apiKey":"sk-test"}' >/dev/null || fail "LiteLLM wasn't added"
curl -sf -m 10 -X POST $tm/proxies -H 'Content-Type: application/json' -d '{"listenPort":18971,"target":"127.0.0.1:18970"}' >/dev/null \
    || fail "the proxy wasn't added"

# LiteLLM's spend logs: the alias, and the paid call under the end of LiteLLM's hash with its spend kept.
until_is $tm/spend '"laptop" in [r["name"] for r in d["rows"]] and "key fe6b4b" in [r["key"] for r in d["rows"]]' "True" "LiteLLM's keys aren't in the ledger" 60
curl -sf $tm/spend | field '[(r["spent"] > 0, r.get("wouldCost"), r["with"]) for r in d["rows"] if r["key"] == "key fe6b4b"]' \
    | grep -q "(True, None, \['claude'\])" || fail "the reported spend wasn't kept apart"
curl -sf $tm/spend | field 'd["spent"] > 0' | grep -qx True || fail "no total spent"

# Two keys through the Engine Proxy: two fingerprints, and neither key anywhere in the answer.
ask() { curl -s -N http://127.0.0.1:18971/v1/chat/completions -H 'Content-Type: application/json' -H "Authorization: Bearer $1" \
            -d '{"model":"stream-model","stream":true,"messages":[{"role":"user","content":"slow"}]}' >/dev/null || true; }
ask sk-proxy-one-SECRET
ask sk-proxy-two-SECRET
ask sk-proxy-one-SECRET
until_is $tm/spend 'sorted(r["requests"] for r in d["rows"] if r["key"].startswith("key ") and r["key"] != "key fe6b4b")' "[1, 2]" \
    "the proxy's keys aren't counted apart" 60
curl -sf "$tm/spend?hours=48&by=model" | grep -q SECRET && fail "a key itself is in the answer"
grep -rq SECRET "$work/home" && fail "a key itself was written to disk"

# A daily cap: the paid key is over $0.01 already, so the cap is Critical at once, and alerts.
"$tokenmeter" spend cap "key fe6b4b" 0.01 --port 7788 | grep -q "CRITICAL: key fe6b4b at" || fail "a cap reached isn't Critical"
until_is "$tm/alerts/log" 'any("daily cap" in e["title"] for e in d["entries"])' True "the cap didn't alert" 20
"$tokenmeter" spend rules --factor 5 --port 7788 | grep -q "a spike is 5×" || fail "tokenmeter spend rules"
"$tokenmeter" spend rules --factor 50 --port 7788 2>&1 | grep -q "1.5 to 20" || fail "a factor of 50 was taken"
"$tokenmeter" spend cap "key fe6b4b" 0 --port 7788 | grep -q "no caps" || fail "a cap of 0 didn't remove it"

# Naming a key.
one=$(curl -sf $tm/spend | field '[r["key"] for r in d["rows"] if r["key"].startswith("key ") and r["requests"] == 2][0]')
"$tokenmeter" spend name "$one" CI bot --port 7788 | grep -q "CI bot ($one)" || fail "tokenmeter spend name"
"$tokenmeter" spend --by model --port 7788 | grep -q "stream-model" || fail "tokenmeter spend --by model"
"$tokenmeter" spend name "$one" --port 7788 | grep -q "CI bot" && fail "an empty name didn't forget it"
echo "spend: all checks passed"
