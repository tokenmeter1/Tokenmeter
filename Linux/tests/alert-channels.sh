#!/bin/sh
# Checks the alert channels besides ntfy on one service (port 7783), with stand-ins for a webhook receiver, a
# Gotify server (port 7795) and a mail server (port 7796), and a stand-in llama.cpp server (port 18094):
# `tokenmeter alerts add` sets each up, secrets are never read back, a test reaches one channel only, a stopped
# server reaches all three (the webhook signed, Gotify with its key in a header, the mail with its subject),
# a refusing channel shows why, and removing one stops it.
#
#   Linux/tests/alert-channels.sh [path to the tokenmeter binary]
set -eu

tokenmeter=$(realpath "${1:-.build/release/tokenmeter}")
here=$(dirname "$(realpath "$0")")
work=$(mktemp -d)
pids=
trap 'for pid in $pids; do kill $pid 2>/dev/null || true; done; wait 2>/dev/null; rm -rf "$work" || true' EXIT
fail() {
    echo "FAILED: $1" >&2
    [ -f "$work/tm.log" ] && { echo "--- service" >&2; tail -8 "$work/tm.log" >&2; }
    [ -f "$work/got.jsonl" ] && { echo "--- received" >&2; cat "$work/got.jsonl" >&2; }
    exit 1
}
field() { python3 -c 'import json, sys; d = json.load(sys.stdin); print(('"$1"'))'; }
got() { # expression over what the stand-ins took
    python3 -c 'import json, os, sys; d = [json.loads(l) for l in open(sys.argv[1])] if os.path.exists(sys.argv[1]) else []; print(('"$1"'))' "$work/got.jsonl"
}
until_got() { # expression expected what
    for _ in $(seq 40); do [ "$(got "$1")" = "$2" ] && return 0; sleep 1; done
    fail "$3 (got: $(got "$1"))"
}
until_is() { # url expression expected what
    for _ in $(seq 40); do
        value=$(curl -sf -m 5 "$1" | field "$2" 2>/dev/null || true)
        [ "$value" = "$3" ] && return 0
        sleep 2
    done
    fail "$4 (got: $value)"
}
tm=http://127.0.0.1:7783
alerts() { "$tokenmeter" alerts "$@" --port 7783; }

python3 "$here/fake_hooks.py" 7795 "$work/got.jsonl" &
pids="$pids $!"
python3 "$here/fake_llama.py" 18094 quiet &
llama=$!
pids="$pids $llama"
mkdir -p "$work/home"
env HOME="$work/home" XDG_DATA_HOME="$work/home/share" XDG_CONFIG_HOME="$work/home/config" TOKENMETER_NAME=spark \
    "$tokenmeter" serve --port 7783 >"$work/tm.log" 2>&1 &
pids="$pids $!"
until_is $tm/settings 'd["alertChannels"]' "[]" "the service didn't start"

# Setting them up; what is wrong is refused with the reason.
alerts add webhook --url ftp://x 2>&1 | grep -q "https://" || fail "took an ftp webhook"
alerts add pushover --user short </dev/null 2>&1 | grep -q "user key" || fail "took a short Pushover user key"
TOKENMETER_SECRET=hook-secret alerts add webhook --url http://127.0.0.1:7795/hook --name Hook --sign yes | grep -q "Hook  Webhook: 127.0.0.1 · Generic JSON" \
    || fail "tokenmeter alerts add webhook"
TOKENMETER_SECRET=GotifyToken1 alerts add gotify --url http://127.0.0.1:7795/ --name Phone --min critical | grep -q "Phone  Gotify: 127.0.0.1 (Critical and up)" \
    || fail "tokenmeter alerts add gotify"
alerts add email --server 127.0.0.1 --smtp-port 7796 --security none --from spark@example.com --to me@example.com,you@example.com --name Mail \
    --quiet 00:00-23:59 | grep -q "Mail  Email: 127.0.0.1:7796 → me@example.com, you@example.com (quiet 00:00-23:59 except Critical)" \
    || fail "tokenmeter alerts add email"
curl -sf $tm/settings | grep -q "hook-secret\|GotifyToken1" && fail "a secret was read back"
until_is $tm/settings '[(c["name"], c["secretSet"]) for c in d["alertChannels"]]' "[('Hook', True), ('Phone', True), ('Mail', False)]" "the channels' secrets"

# A test reaches that channel only.
alerts test Hook | grep -q "Last sent at" || fail "tokenmeter alerts test Hook"
got '[(x["kind"], x["path"], json.loads(x["body"])["id"]) for x in d]' | grep -qx "\[('http', '/hook', 'test')\]" || fail "the test went elsewhere too"
alerts test Mail | grep -q "Last sent at" || fail "tokenmeter alerts test Mail"
until_got '[x["kind"] for x in d]' "['http', 'mail']" "the test mail"
got 'd[1]["to"], "Subject: [Info] spark: Tokenmeter can reach you here" in d[1]["message"]' | grep -qx "(\['me@example.com', 'you@example.com'\], True)" \
    || fail "the test mail's recipients"
: >"$work/got.jsonl"

# A server stops: Critical, so it reaches all three (Mail despite its quiet hours, Phone at its lowest).
curl -sf -X POST $tm/settings -d '{"alertServerDown":true,"alertRateMinutes":0}' >/dev/null
curl -sf -m 10 -X POST $tm/engines -d '{"kind":"llamacpp","name":"Stand-in","port":18094}' >/dev/null || fail "the stand-in wasn't added"
until_is $tm/status '[s["status"] for s in d["servers"]]' "['online']" "the stand-in isn't online"
sleep 35
kill $llama
until_got 'sorted(x.get("path") or x["kind"] for x in d)' "['/hook', '/message', 'mail']" "the stop didn't reach all three"
python3 - "$work/got.jsonl" <<'PY' || fail "what each channel was sent"
import hashlib, hmac, json, sys
d = [json.loads(l) for l in open(sys.argv[1])]
hook = next(x for x in d if x.get("path") == "/hook")
body = json.loads(hook["body"])
assert body["status"] == "firing" and body["severity"] == "critical" and body["machine"] == "spark", body
assert hook["signature"] == "sha256=" + hmac.new(b"hook-secret", hook["body"].encode(), hashlib.sha256).hexdigest(), hook["signature"]
gotify = next(x for x in d if x.get("path") == "/message")
assert gotify["gotifyKey"] == "GotifyToken1" and json.loads(gotify["body"])["priority"] == 8, gotify
mail = next(x for x in d if x["kind"] == "mail")
assert "Subject: [Critical] spark: test-model-q4 stopped" in mail["message"], mail["message"][:400]
PY
until_is "$tm/alerts/log" 'd["entries"][0]["outcomeText"]' "Sent to Hook, Phone, Mail" "the log's answer"

# A channel that refuses shows why; removing one stops it.
alerts remove Hook | grep -q "Hook" && fail "Hook still listed after remove"
TOKENMETER_SECRET=x alerts add webhook --url http://127.0.0.1:7795/refuse --name Refuser >/dev/null || fail "adding Refuser"
alerts test Refuser | grep -q "Refused (HTTP 401)" || fail "the refusal's reason"
alerts heartbeat ftp://x 2>&1 | grep -q "https://" || fail "took an ftp heartbeat"
alerts heartbeat http://127.0.0.1:7795/ping >/dev/null || fail "tokenmeter alerts heartbeat"
until_got '[x["path"] for x in d if x["kind"] == "http"][-1:]' "['/ping']" "the heartbeat didn't call"
echo "alert channels: all checks passed"
