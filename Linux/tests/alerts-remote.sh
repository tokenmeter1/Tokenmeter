#!/bin/sh
# Checks setting another machine's alerts across a mesh of two services, ada (7784) and bo (7785): ada reads and
# changes bo's switches, rate limit and channels through `tokenmeter alerts --machine bo`; secrets cross sealed and
# are never read back; a question not sealed with a member's key is refused; and `tokenmeter alerts copy` puts
# ada's channels, secrets included, on bo, which then sends with them (a stand-in webhook on 7797).
#
#   Linux/tests/alerts-remote.sh [path to the tokenmeter binary]
set -eu

tokenmeter=$(realpath "${1:-.build/release/tokenmeter}")
here=$(dirname "$(realpath "$0")")
work=$(mktemp -d)
pids=
trap 'for pid in $pids; do kill $pid 2>/dev/null || true; done; wait 2>/dev/null; rm -rf "$work" || true' EXIT
fail() {
    echo "FAILED: $1" >&2
    for name in ada bo; do [ -f "$work/$name.log" ] && { echo "--- $name" >&2; tail -8 "$work/$name.log" >&2; }; done
    [ -f "$work/got.jsonl" ] && { echo "--- received" >&2; cat "$work/got.jsonl" >&2; }
    exit 1
}
field() { python3 -c 'import json, sys; d = json.load(sys.stdin); print(('"$1"'))'; }
got() { python3 -c 'import json, os, sys; d = [json.loads(l) for l in open(sys.argv[1])] if os.path.exists(sys.argv[1]) else []; print(('"$1"'))' "$work/got.jsonl"; }
address=$(python3 -c 'import socket; s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.connect(("10.255.255.255", 1)); print(s.getsockname()[0])')
serve() { # name port
    mkdir -p "$work/$1"
    env HOME="$work/$1" XDG_DATA_HOME="$work/$1/share" XDG_CONFIG_HOME="$work/$1/config" TOKENMETER_NAME="$1" \
        "$tokenmeter" serve --port "$2" >"$work/$1.log" 2>&1 &
    pids="$pids $!"
}
until_is() { # url expression expected what
    for _ in $(seq 40); do
        value=$(curl -sf -m 5 "$1" | field "$2" 2>/dev/null || true)
        [ "$value" = "$3" ] && return 0
        sleep 2
    done
    fail "$4 (got: $value)"
}
ada=http://127.0.0.1:7784; bo=http://127.0.0.1:7785
alerts() { "$tokenmeter" alerts "$@" --port 7784; }

python3 "$here/fake_hooks.py" 7797 "$work/got.jsonl" &
pids="$pids $!"
serve ada 7784
serve bo 7785
for url in $ada $bo; do until_is $url/mesh 'len(d["members"])' 1 "a service didn't start"; done
alerts --machine bo 2>&1 | grep -q "No machine of the mesh is called bo" || fail "asked bo before it was a member"
HOME="$work/bo" "$tokenmeter" join "$address:7784" --port 7785 >/dev/null || fail "tokenmeter join"
until_is $ada/mesh '[r["name"] for r in d["requests"]]' "['bo']" "bo's request didn't reach ada"
HOME="$work/ada" "$tokenmeter" mesh allow bo --port 7784 >/dev/null || fail "tokenmeter mesh allow"
until_is $ada/mesh 'sorted(m["name"] for m in d["members"] if m["online"])' "['ada', 'bo']" "bo didn't join"
until_is $bo/mesh 'sorted(m["name"] for m in d["members"] if m["online"])' "['ada', 'bo']" "bo doesn't know ada yet"
until_is $ada/alerts/machines '[(m["name"], m["here"]) for m in d["machines"]]' "[('ada', True), ('bo', False)]" "the machines to set"

# ada reads and changes bo's alerts.
alerts --machine bo | grep -q "^Alerts on bo:" || fail "tokenmeter alerts --machine bo"
alerts on too-hot --machine bo | grep -q "on   too-hot" || fail "switching bo's alert"
curl -sf $bo/settings | field 'd["alertTooHot"]' | grep -qx True || fail "bo's switch didn't change"
curl -sf $ada/settings | field 'd["alertTooHot"]' | grep -qx False || fail "ada's switch changed too"
alerts rate 0 1 --machine bo 2>&1 | grep -q "1 to 60 alerts" || fail "bo's refusal wasn't passed on"
alerts rate 4 10 --machine bo | grep -q "4 alerts every 10 minutes" || fail "bo's rate limit"
TOKENMETER_SECRET=bo-gotify-token alerts add gotify --url http://127.0.0.1:7797/ --name BoPhone --machine bo | grep -q "BoPhone  Gotify" \
    || fail "adding a channel on bo"
curl -sf $bo/settings | field '[(c["name"], c["secretSet"]) for c in d["alertChannels"]]' | grep -qx "\[('BoPhone', True)\]" || fail "bo's new channel"
curl -sf -X POST $ada/alerts/remote -d '{"machine":"bo"}' | grep -q "bo-gotify-token" && fail "bo's secret was read back"
alerts test BoPhone --machine bo | grep -q "Last sent at" || fail "testing bo's channel from ada"
got '[(x["path"], x["gotifyKey"]) for x in d]' | grep -qx "\[('/message', 'bo-gotify-token')\]" || fail "bo's test didn't use its token"

# Only a member, with its own key, may ask; a question in the clear or sealed with another key is refused.
curl -s -o /dev/null -w '%{http_code}' -X POST $bo/mesh/alerts -d '{"sealed":"x"}' | grep -qx 403 || fail "a stranger asked bo"

# ada's channels on every machine: a signed webhook replaces bo's Gotify, secret included, and bo sends with it.
TOKENMETER_SECRET=shared-hook-secret alerts add webhook --url http://127.0.0.1:7797/hook --name Hook --sign yes >/dev/null || fail "ada's webhook"
alerts copy | grep -qx "bo: now uses this machine's channels." || fail "tokenmeter alerts copy"
curl -sf $bo/settings | field '[(c["name"], c["secretSet"]) for c in d["alertChannels"]], d["alertRateCount"]' | grep -qx "(\[('Hook', True)\], 1)" \
    || fail "bo didn't take ada's channels and rate limit"
: >"$work/got.jsonl"
"$tokenmeter" alerts test Hook --port 7785 | grep -q "Last sent at" || fail "bo's copied channel"
python3 - "$work/got.jsonl" <<'PY' || fail "bo signed with the copied secret"
import hashlib, hmac, json, sys
x = [json.loads(l) for l in open(sys.argv[1])][-1]
assert x["path"] == "/hook" and x["signature"] == "sha256=" + hmac.new(b"shared-hook-secret", x["body"].encode(), hashlib.sha256).hexdigest(), x
PY
grep -q "ada changed this machine's alert settings (copy)" "$work/bo.log" || fail "bo's log doesn't say who changed it"
echo "alerts from another machine: all checks passed"
