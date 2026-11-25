#!/bin/sh
# Checks alerts on a phone through ntfy against a stand-in ntfy server on this machine (Linux/tests/fake_ntfy.py,
# port 7792): setting a topic in Settings, refusing an address that isn't one, the access token never read back,
# Send a Test arriving with the token and the machine's name, a refused topic said in words, and the network
# changing none of it.
#
#   Linux/tests/phone-alerts.sh [path to the tokenmeter binary]
set -eu

tokenmeter=$(realpath "${1:-.build/release/tokenmeter}")
here=$(dirname "$(realpath "$0")")
work=$(mktemp -d)
pids=
trap 'for pid in $pids; do kill $pid 2>/dev/null || true; done; wait 2>/dev/null; rm -rf "$work" || true' EXIT
fail() {
    echo "FAILED: $1" >&2
    [ -f "$work/service.log" ] && { echo "--- service" >&2; tail -5 "$work/service.log" >&2; }
    exit 1
}
field() { python3 -c 'import json, sys; d = json.load(sys.stdin); print(('"$1"'))'; }
address=$(python3 -c 'import socket; s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.connect(("10.255.255.255", 1)); print(s.getsockname()[0])')
here_url=http://127.0.0.1:7791; net_url=http://$address:7791

python3 "$here/fake_ntfy.py" 7792 "$work/sent.jsonl" &
pids="$pids $!"
mkdir -p "$work/home"
env HOME="$work/home" XDG_DATA_HOME="$work/home/share" XDG_CONFIG_HOME="$work/home/config" TOKENMETER_NAME="studio" \
    "$tokenmeter" serve --port 7791 >"$work/service.log" 2>&1 &
pids="$pids $!"
for _ in $(seq 30); do curl -sf -m 2 $here_url/settings >/dev/null && break; sleep 1; done
curl -sf $here_url/settings | field 'd["alertNtfyURL"], d["alertNtfyTokenSet"], d.get("alertNtfyStatus")' | grep -q "('', False, None)" \
    || fail "a new service has a phone topic"

# Settings: an address that isn't a topic is refused; one that is is kept, and the token is never read back.
for wrong in "https://ntfy.sh" "https://ntfy.sh/a/b" "ftp://x/y" "https://ntfy.sh/a b"; do
    curl -s -o /dev/null -w '%{http_code}' -X POST $here_url/settings -d "{\"alertNtfyURL\":\"$wrong\"}" | grep -q 400 || fail "took $wrong as a topic"
done
curl -s -o /dev/null -w '%{http_code}' -X POST $here_url/alerts/test -d '{}' | grep -q 400 || fail "a test went out with no topic"
curl -sf -X POST $here_url/settings -d '{"alertNtfyURL":"http://127.0.0.1:7792/tm-test","alertNtfyToken":" tk_secret "}' \
    | field 'd["alertNtfyURL"], d["alertNtfyTokenSet"]' | grep -q "('http://127.0.0.1:7792/tm-test', True)" || fail "the topic and token weren't kept"
curl -sf $here_url/settings | grep -q tk_secret && fail "GET /settings read the token back"
curl -sf $here_url/alerts/new-topic | field 'd["address"]' | grep -Eq '^https://ntfy\.sh/tokenmeter-[a-z0-9]{20}$' || fail "a new private topic"

# Send a Test: it arrives with the token, the machine's name and the text.
curl -sf -X POST $here_url/alerts/test -d '{}' | field 'd["sending"]' | grep -q True || fail "Send a Test"
for _ in $(seq 20); do [ -s "$work/sent.jsonl" ] && break; sleep 0.5; done
[ -s "$work/sent.jsonl" ] || fail "the test alert didn't reach the ntfy server"
head -1 "$work/sent.jsonl" | field 'd["topic"], d["authorization"], d["tags"], d["title"]' \
    | grep -q "('tm-test', 'Bearer tk_secret', \['warning', 'studio'\], 'Tokenmeter can reach this phone')" || fail "what the test alert said"
for _ in $(seq 10); do curl -sf $here_url/settings | field 'd.get("alertNtfyStatus") or ""' | grep -q "^Last sent at" && break; sleep 0.5; done
curl -sf $here_url/settings | field 'd.get("alertNtfyStatus") or ""' | grep -q "^Last sent at" || fail "Settings doesn't say it was sent"

# A topic the server refuses is said in words.
curl -sf -X POST $here_url/settings -d '{"alertNtfyURL":"http://127.0.0.1:7792/locked"}' >/dev/null
curl -sf -X POST $here_url/alerts/test -d '{}' >/dev/null
for _ in $(seq 10); do curl -sf $here_url/settings | field 'd.get("alertNtfyStatus") or ""' | grep -q "access token" && break; sleep 0.5; done
curl -sf $here_url/settings | field 'd.get("alertNtfyStatus") or ""' | grep -q "^Last try at .*access token" || fail "a refused topic isn't explained"

# Another machine changes none of it, and the token goes with an empty value.
curl -s -o /dev/null -w '%{http_code}' -X POST $net_url/settings -d '{"alertNtfyURL":"https://evil.example/x"}' | grep -q 403 || fail "the network set the topic"
curl -s -o /dev/null -w '%{http_code}' -X POST $net_url/alerts/test -d '{}' | grep -q 403 || fail "the network sent a test"
curl -s -o /dev/null -w '%{http_code}' $net_url/alerts/new-topic | grep -q 403 || fail "the network read a new topic"
curl -sf -X POST $here_url/settings -d '{"alertNtfyToken":"","alertNtfyURL":""}' | field 'd["alertNtfyURL"], d["alertNtfyTokenSet"]' \
    | grep -q "('', False)" || fail "the topic and token weren't taken away"
echo "phone alerts: all checks passed"
