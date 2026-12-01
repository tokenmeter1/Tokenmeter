#!/bin/sh
# The OpenTelemetry export (GET and POST /otlp), against a stand-in collector (Linux/tests/fake_collector.py) and a
# stand-in llama.cpp: nothing is sent until the export is switched on; then the figures of /metrics arrive as OTLP
# JSON under the same names, with the headers given; a collector that refuses says so in Settings; a header's value
# is never given back; and switching it off stops the sending. Starts its own service on port 7789.
#
#   Linux/tests/otlp.sh [path to the tokenmeter binary]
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
url=http://127.0.0.1:7789
collector=http://127.0.0.1:14318
until_is() { # url expression expected what
    for _ in $(seq 1 40); do
        got=$(curl -sf -m 5 "$1" | field "$2" 2>/dev/null || true)
        [ "$got" = "$3" ] && return 0
        sleep 1
    done
    fail "$4 (got: $got)"
}
set_otlp() { curl -s -m 10 -o "$work/answer" -w '%{http_code}' -X POST $url/otlp -d "$1"; }

python3 "$here/fake_collector.py" 14318 sesame &
pids="$pids $!"
python3 "$here/fake_llama.py" 18089 &
pids="$pids $!"
mkdir -p "$work/home"
env HOME="$work/home" XDG_DATA_HOME="$work/home/share" XDG_CONFIG_HOME="$work/home/config" TOKENMETER_NAME=exporter \
    "$tokenmeter" serve --port 7789 >"$work/service.log" 2>&1 &
pids="$pids $!"
until_is $url/mesh 'len(d["members"])' 1 "the service didn't start"
curl -sf -m 10 -X POST $url/engines -d '{"kind":"llamacpp","name":"Stand-in","port":18089}' >/dev/null || fail "the engine wasn't added"
until_is $url/status 'len([s for s in d["servers"] if s["port"] == 18089 and s["status"] == "online"])' 1 "the stand-in server's card"

# 1. Off by default, and nothing is sent.
curl -sf $url/otlp | field '(d["enabled"], d["endpoint"], d["headerNames"], d["seconds"], d.get("status"))' | grep -q "^(False, '', \[\], 60, None)$" \
    || fail "the export isn't off at first: $(curl -sf $url/otlp)"
[ "$(set_otlp '{"enabled":true}')" = 400 ] || fail "switched on without an address"
[ "$(set_otlp '{"endpoint":"collector:4318"}')" = 400 ] || fail "an address without http was kept"
[ "$(set_otlp '{"seconds":2}')" = 400 ] || fail "sending every 2 seconds was kept"
# An address alone doesn't start it.
[ "$(set_otlp '{"endpoint":"'$collector'","seconds":10}')" = 200 ] || fail "the address wasn't kept: $(cat "$work/answer")"
field '(d["enabled"], d["target"], d["seconds"])' < "$work/answer" | grep -q "^(False, '$collector/v1/metrics', 10)$" || fail "the address as kept: $(cat "$work/answer")"
sleep 12
curl -sf $collector/got | field 'd["paths"]' | grep -q "^\[\]$" || fail "something was sent while the export was off: $(curl -sf $collector/got)"

# 2. Switched on without the collector's key: it is refused, and Settings says so.
[ "$(set_otlp '{"enabled":true}')" = 200 ] || fail "the export wasn't switched on: $(cat "$work/answer")"
until_is $url/otlp '"HTTP 401" in (d.get("status") or "")' True "the refusal isn't told"

# 3. With the key: the figures arrive, under the names of /metrics.
[ "$(set_otlp '{"headers":"x-key: sesame\nX-Scope-OrgID=tenant-1"}')" = 200 ] || fail "the headers weren't kept"
field 'd["headerNames"]' < "$work/answer" | grep -q "^\['x-key', 'X-Scope-OrgID'\]$" || fail "the headers' names: $(cat "$work/answer")"
grep -q sesame "$work/answer" && fail "a header's value was given back"
curl -sf $url/otlp | grep -q sesame && fail "a header's value was given back by GET /otlp"
until_is $collector/got 'd["posts"] >= 1' True "nothing arrived at the collector"
until_is $url/otlp '(d.get("status") or "").startswith("Last sent at") and "values" in d["status"]' True "the sending isn't told"
curl -sf $collector/got > "$work/got"
field '(d["headers"].get("x-scope-orgid"), d["headers"].get("content-type"))' < "$work/got" | grep -q "^('tenant-1', 'application/json')$" || fail "the headers sent: $(field 'd["headers"]' < "$work/got")"
names='sorted(m["name"] for m in d["last"]["resourceMetrics"][0]["scopeMetrics"][0]["metrics"])'
curl -sf $url/metrics | grep '^# TYPE tokenmeter_' | grep -v 'tokenmeter_target_' | cut -d' ' -f3 | sort > "$work/prometheus"
field "'\n'.join($names)" < "$work/got" | sort > "$work/otlp"
cmp -s "$work/prometheus" "$work/otlp" || fail "the names differ from /metrics: $(diff "$work/prometheus" "$work/otlp" | tr '\n' ' ')"
resource='{a["key"]: a["value"]["stringValue"] for a in d["last"]["resourceMetrics"][0]["resource"]["attributes"]}'
field "($resource[\"service.name\"], $resource[\"host.name\"])" < "$work/got" | grep -q "^('tokenmeter', 'exporter')$" || fail "the resource: $(field "$resource" < "$work/got")"
metric='[m for m in d["last"]["resourceMetrics"][0]["scopeMetrics"][0]["metrics"] if m["name"] == "NAME"][0]'
up=$(echo "$metric" | sed 's/NAME/tokenmeter_server_up/')
field "[(p[\"asDouble\"], sorted(a[\"key\"] for a in p[\"attributes\"])) for p in $up[\"gauge\"][\"dataPoints\"]]" < "$work/got" \
    | grep -q "^\[(1, \['engine', 'host', 'model', 'port'\])\]$" || fail "the server's point: $(field "$up" < "$work/got")"
total=$(echo "$metric" | sed 's/NAME/tokenmeter_tokens_generated_total/')
field "($total[\"sum\"][\"isMonotonic\"], $total[\"sum\"][\"aggregationTemporality\"], 'startTimeUnixNano' in $total[\"sum\"][\"dataPoints\"][0])" < "$work/got" \
    | grep -q "^(True, 2, True)$" || fail "a count isn't a cumulative sum: $(field "$total" < "$work/got")"
# Counts only: no client's name and no text of a request is among what was sent.
field 'sorted({a["key"] for m in d["last"]["resourceMetrics"][0]["scopeMetrics"][0]["metrics"] for k in ("gauge", "sum") if k in m for p in m[k]["dataPoints"] for a in p.get("attributes", [])})' < "$work/got" \
    | grep -q "^\['engine', 'host', 'kind', 'model', 'port'\]$" || fail "the attributes sent"

# 4. It keeps sending at its pace, and stops when switched off.
first=$(field 'd["posts"]' < "$work/got")
sleep 22
second=$(curl -sf $collector/got | field 'd["posts"]')
[ "$second" -ge $((first + 1)) ] && [ "$second" -le $((first + 4)) ] || fail "every 10 seconds: $first posts, then $second after 22 s"
[ "$(set_otlp '{"enabled":false}')" = 200 ] || fail "the export wasn't switched off"
sleep 6
before=$(curl -sf $collector/got | field 'd["posts"]')
sleep 14
[ "$(curl -sf $collector/got | field 'd["posts"]')" = "$before" ] || fail "it went on sending after it was switched off"
curl -sf $url/otlp | field '(d["enabled"], d.get("status"))' | grep -q "^(False, None)$" || fail "switched off, it still tells of a sending"

echo "ok: the OpenTelemetry export is off until switched on, sends the figures of /metrics with the headers given, tells a refusal, and stops when switched off"
