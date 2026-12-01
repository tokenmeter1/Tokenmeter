#!/bin/sh
# The "Other (OpenAI-compatible)" engine kind, against stand-ins for servers Tokenmeter has no name for
# (Linux/tests/fake_openai.py): one that only lists its model, one with TGI's Prometheus page, a KoboldCpp, a TabbyAPI
# and one that wants a key. Each is added by hand, as the kind is never looked for on its own; its card must show what
# the server reports, say plainly what needs the Engine Proxy, and a server without a /metrics page must not be asked
# for one at every reading. Starts its own service on port 7794. No model is asked to work.
#
#   Linux/tests/other-engine.sh [path to the tokenmeter binary]
set -eu

tokenmeter=$(realpath "${1:-.build/release/tokenmeter}")
here=$(dirname "$(realpath "$0")")
work=$(mktemp -d)
pids=
trap 'for pid in $pids; do kill $pid 2>/dev/null || true; done; wait 2>/dev/null; rm -rf "${work:?}" || true' EXIT
fail() {
    echo "FAILED: $1" >&2
    [ -f "$work/service.log" ] && { echo "--- service" >&2; tail -5 "$work/service.log" >&2; }
    exit 1
}
field() { python3 -c 'import json, sys; d = json.load(sys.stdin); print(('"$1"'))'; }
url=http://127.0.0.1:7794
# The card of the server on a port, from the status report.
card='[s for s in d["servers"] if s["port"] == PORT][0]'
until_is() { # url expression expected what
    for _ in $(seq 1 40); do
        got=$(curl -sf -m 5 "$1" | field "$2" 2>/dev/null || true)
        [ "$got" = "$3" ] && return 0
        sleep 1
    done
    fail "$4 (got: $got)"
}
on() { echo "$card" | sed "s/PORT/$1/"; }

n=0
for kind in plain tgi kobold tabby keyed; do
    python3 "$here/fake_openai.py" $((18070 + n)) $kind &
    pids="$pids $!"
    n=$((n + 1))
done
mkdir -p "$work/home"
env HOME="$work/home" XDG_DATA_HOME="$work/home/share" XDG_CONFIG_HOME="$work/home/config" TOKENMETER_NAME=other \
    "$tokenmeter" serve --port 7794 >"$work/service.log" 2>&1 &
pids="$pids $!"
until_is $url/mesh 'len(d["members"])' 1 "the service didn't start"

# The kind is offered last in the Add Engine sheet, with a note that says what it reads.
curl -sf $url/engines | field '[(k["id"], k["name"]) for k in d["kinds"]][-1]' | grep -q "('openai', 'Other (OpenAI-compatible)')" \
    || fail "the kind isn't offered: $(curl -sf $url/engines | field '[k["id"] for k in d["kinds"]]')"
curl -sf $url/engines | field '[k for k in d["kinds"] if k["id"] == "openai"][0]["note"]' | grep -q "Engine Proxy" || fail "the kind's note"

# Nothing is found on its own: five servers listen, and none has a card until it is added.
sleep 5
curl -sf $url/status | field 'len([s for s in d["servers"] if 18070 <= s["port"] <= 18074])' | grep -q "^0$" || fail "a server was found without being added"

add() { curl -sf -m 10 -X POST $url/engines -d "$1" >/dev/null || fail "an engine wasn't added: $1"; }
add '{"kind":"openai","name":"Plain","port":18070}'
add '{"kind":"openai","name":"TGI","port":18071}'
add '{"kind":"openai","name":"Kobold","port":18072}'
add '{"kind":"openai","name":"Tabby","port":18073}'
add '{"kind":"openai","name":"Keyed","port":18074}'

# 1. Only a model list: the model, online, no figure made up, and the note about the Engine Proxy.
until_is $url/status "$(on 18070)[\"status\"]" online "the plain server's card"
curl -sf $url/status > "$work/status"
field "$(on 18070)[\"model\"]" < "$work/status" | grep -q "^mlx-community/Qwen3-8B-4bit$" || fail "the plain server's model"
field "$(on 18070)[\"engine\"]" < "$work/status" | grep -q "^Other (OpenAI-compatible)$" || fail "the plain server's engine name"
field "'Engine Proxy' in ($(on 18070).get(\"warning\") or '')" < "$work/status" | grep -q True || fail "the plain card doesn't say what needs the Engine Proxy"

# 2. TGI's Prometheus page: requests, queue, tokens, and a writing speed from the totals (about 60 a second).
until_is $url/status "$(on 18071).get(\"generationTPS\", 0) > 20" True "the TGI stand-in's speed from its totals"
curl -sf $url/status > "$work/status"
field "$(on 18071)[\"model\"]" < "$work/status" | grep -q "Llama-3.3-70B-Instruct" || fail "the TGI model"
field "($(on 18071)[\"activeRequests\"], $(on 18071)[\"deferredRequests\"])" < "$work/status" | grep -q "(2, 1)" \
    || fail "TGI's running and waiting: $(field "$(on 18071)" < "$work/status")"
field "$(on 18071)[\"tokensGenerated\"] > 0" < "$work/status" | grep -q True || fail "TGI's tokens"

# 3. KoboldCpp: finished requests, the queue and its last speed while it writes.
until_is $url/status "$(on 18072).get(\"generationTPS\")" 50 "KoboldCpp's last speed"
curl -sf $url/status > "$work/status"
field "($(on 18072)[\"activeRequests\"], $(on 18072)[\"deferredRequests\"], $(on 18072)[\"requestsServed\"])" < "$work/status" | grep -q "(1, 2, 17)" \
    || fail "KoboldCpp's figures: $(field "$(on 18072)" < "$work/status")"

# 4. TabbyAPI: the loaded model of the two it lists, and its context.
until_is $url/status "$(on 18073)[\"model\"]" Qwen3-30B-exl3 "TabbyAPI's loaded model"
curl -sf $url/status > "$work/status"
field "$(on 18073).get(\"usableContext\")" < "$work/status" | grep -q "^32768$" || fail "TabbyAPI's context"
field "'which is loaded' in ($(on 18073).get(\"warning\") or '')" < "$work/status" | grep -q False || fail "TabbyAPI names its loaded model, and the card says it doesn't"

# 5. A server that wants a key says so, and answers once it has it.
until_is $url/status "'key' in ($(on 18074).get(\"warning\") or '').lower()" True "the keyed server doesn't ask for its key"
id=$(curl -sf $url/engines | field '[e["id"] for e in d["engines"] if e["name"] == "Keyed"][0]')
add '{"id":"'"$id"'","kind":"openai","name":"Keyed","port":18074,"apiKey":"sesame"}'
until_is $url/status "$(on 18074)[\"model\"]" mlx-community/Qwen3-8B-4bit "the keyed server with its key"

# 6. A server without a Prometheus page is asked for one once, not at every reading; the model list is read each time.
sleep 8
curl -sf http://127.0.0.1:18070/asked > "$work/asked"
field 'd.get("/metrics", 0) <= 2 and d["/v1/models"] >= 4' < "$work/asked" | grep -q True || fail "the plain server was asked: $(cat "$work/asked")"
curl -sf http://127.0.0.1:18072/asked | field 'd.get("/api/extra/perf", 0) >= 2' | grep -q True || fail "KoboldCpp's perf page wasn't read"
curl -sf http://127.0.0.1:18070/asked | field 'sorted(k for k in d if k not in ("/v1/models", "/metrics"))' | grep -q "^\[\]$" \
    || fail "the plain server was asked for more than its models and metrics: $(cat "$work/asked")"

echo "ok: Other (OpenAI-compatible) reads a plain server, TGI, KoboldCpp and TabbyAPI, and asks for a key when one is wanted"
