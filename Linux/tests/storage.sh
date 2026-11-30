#!/bin/sh
# Settings' Storage card and `tokenmeter storage`. A service on port 7796 is started on a small history as versions
# before 0.9.0 kept it (written here; no traffic is made). `GET /storage` must list every kind with its size and
# days; the days kept can be changed within their bounds, and fewer days drop the older rows; requests and agent
# reports are exported as CSV and JSON; the whole history is copied to a folder, and a second, empty home takes it
# with `tokenmeter storage take` and then answers with the same requests.
#
#   Linux/tests/storage.sh [path to the tokenmeter binary]
set -eu

tokenmeter=$(realpath "${1:-.build/release/tokenmeter}")
work=$(mktemp -d)
pid=
trap '[ -n "$pid" ] && kill $pid 2>/dev/null || true; wait 2>/dev/null; rm -rf "${work:?}" || true' EXIT
fail() {
    echo "FAILED: $1" >&2
    [ -f "$work/log" ] && tail -5 "$work/log" >&2
    exit 1
}
url=http://127.0.0.1:7796
home="$work/home"
data="$home/share/Tokenmeter"
mkdir -p "$data" "$home/Downloads"

python3 - "$data" <<'PY'
import json, sys, time
now = int(time.time()); folder = sys.argv[1]
with open(folder + "/requests.jsonl", "w") as f:
    for day in range(60):
        for n in range(10):
            t = now - day * 86400 - 1000 - n * 60
            row = {"t": t, "s": "localhost:8080", "e": "llama.cpp", "m": 'model, "big" %d' % (n % 2), "n": 1, "p": 9000 + n, "k": 5000, "o": 300 + n,
                   "pf": 400.0, "dc": 7000.0, "ft": 420.0, "tps": 40.0, "ss": "conv-%d" % day}
            f.write(json.dumps(row, separators=(",", ":")) + "\n")
with open(folder + "/agent-replies.jsonl", "w") as f:
    for day in range(20):
        t = now - day * 86400 - 2000
        base = {"a": "test-agent", "k": 0, "m": "m", "o": 0, "p": 0, "s": "127.0.0.1:8080", "ss": "s-%d" % day}
        f.write(json.dumps(dict(base, ac=200, ev="task_start", t=t), sort_keys=True) + "\n")
        f.write(json.dumps(dict(base, d=5000.0, ft=500.0, k=700, o=200, p=900, pj="/work", st="stop", t=t + 5), sort_keys=True) + "\n")
        f.write(json.dumps(dict(base, ev="task_end", ok=True, st="stop", t=t + 6), sort_keys=True) + "\n")
PY

field() { python3 -c 'import json, sys
value = json.load(open(sys.argv[1]))
for key in sys.argv[2].split("."): value = value[key] if isinstance(value, dict) else value[int(key)]
print(json.dumps(value) if isinstance(value, (dict, list, bool)) or value is None else value)' "$1" "$2"; }
run() {
    at=$1
    shift
    env HOME="$at" XDG_DATA_HOME="$at/share" XDG_CONFIG_HOME="$at/config" "$tokenmeter" "$@"
}
start() {
    env HOME="$1" XDG_DATA_HOME="$1/share" XDG_CONFIG_HOME="$1/config" "$tokenmeter" serve --port 7796 >>"$work/log" 2>&1 &
    pid=$!
    for _ in $(seq 1 60); do curl -sf -m 2 -o /dev/null $url/status && break; sleep 0.5; done
    curl -sf -m 5 -o /dev/null $url/status || fail "the service didn't start"
    for _ in $(seq 1 120); do
        curl -sf -m 10 $url/storage >"$work/storage" || fail "GET /storage wasn't answered"
        [ "$(field "$work/storage" reading)" = false ] && return 0
        sleep 0.5
    done
    fail "the history was still being read after a minute"
}
stop() {
    kill $pid 2>/dev/null || true
    wait $pid 2>/dev/null || true
    pid=
}
kind() { python3 -c 'import json, sys
for kind in json.load(open(sys.argv[1]))["kinds"]:
    if kind["id"] == sys.argv[2]: print(kind.get(sys.argv[3]))' "$work/storage" "$1" "$2"; }
exported() {
    for _ in $(seq 1 60); do
        curl -sf -m 10 $url/storage >"$work/storage" || fail "GET /storage wasn't answered during an export"
        [ "$(field "$work/storage" export.done)" = true ] && break
        sleep 0.3
    done
    [ "$(field "$work/storage" export.done)" = true ] || fail "the export didn't finish"
    said=$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["export"].get("problem") or "")' "$work/storage")
    [ -z "$said" ] || fail "the export failed: $said"
    field "$work/storage" export.path
}

start "$home"
# Every kind, with what it holds, its size and its days.
[ "$(python3 -c 'import json, sys; print(" ".join(k["id"] for k in json.load(open(sys.argv[1]))["kinds"]))' "$work/storage")" = "requests replies sessions machine room usage other" ] \
    || fail "GET /storage doesn't list the seven kinds"
[ "$(kind requests holds)" = "600 requests" ] || fail "requests hold $(kind requests holds), not 600 requests"
[ "$(kind requests days)" = 90 ] && [ "$(kind replies days)" = 30 ] || fail "the usual days are not 90 and 30: $(kind requests days), $(kind replies days)"
[ "$(kind requests bytes)" -gt 4096 ] || fail "the requests' size isn't told: $(kind requests bytes)"
[ "$(field "$work/storage" bytes)" -gt "$(kind requests bytes)" ] || fail "the folder is said to be smaller than the requests in it"
[ "$(field "$work/storage" exportsTo)" = "$home/Downloads" ] || fail "exports don't go to Downloads: $(field "$work/storage" exportsTo)"

# Exports, before anything is dropped.
curl -sf -m 10 -X POST $url/storage -d '{"export":{"kind":"requests","format":"csv"}}' >/dev/null || fail "the CSV export wasn't started"
csv=$(exported)
[ "$(wc -l <"$csv")" = 601 ] || fail "the CSV has $(wc -l <"$csv") lines, not a heading and 600"
head -1 "$csv" | grep -q '^time,t,' || fail "the CSV's heading doesn't start with the time: $(head -1 "$csv" | cut -c1-40)"
python3 - "$csv" <<'PY' || fail "the CSV doesn't read back as 600 rows with the model's name whole"
import csv, sys
rows = list(csv.DictReader(open(sys.argv[1], newline="")))
assert len(rows) == 600, len(rows)
assert rows[0]["m"] in ('model, "big" 0', 'model, "big" 1'), rows[0]["m"]
assert rows[0]["time"].endswith("Z") and rows[0]["time"] <= rows[-1]["time"]
assert sum(int(row["o"]) for row in rows) == 60 * sum(300 + n for n in range(10))
PY
curl -sf -m 10 -X POST $url/storage -d '{"export":{"kind":"requests","format":"json"}}' >/dev/null || fail "the JSON export wasn't started"
json=$(exported)
[ "$(python3 -c 'import json, sys; print(sum(json.loads(line)["o"] for line in open(sys.argv[1])))' "$json")" = 182700 ] || fail "the JSON export doesn't add up to the output tokens written"
run "$home" storage export replies csv --port 7796 >"$work/said" || fail "tokenmeter storage export failed: $(cat "$work/said")"
reports=$(exported)
[ "$(wc -l <"$reports")" = 61 ] || fail "the agent reports' CSV has $(wc -l <"$reports") lines, not a heading and 60"
[ "$(curl -s -m 10 -o /dev/null -w '%{http_code}' -X POST $url/storage -d '{"export":{"kind":"keys","format":"csv"}}')" = 400 ] || fail "an export of something else wasn't refused"

# The whole history copied to a folder.
run "$home" storage copy --port 7796 >"$work/said" || fail "tokenmeter storage copy failed: $(cat "$work/said")"
copy=$(exported)
[ -s "$copy/tokenmeter.db" ] && [ -s "$copy/manifest.json" ] || fail "the copy in $copy has no database or manifest"
grep -q "storage take" "$work/said" || fail "tokenmeter storage copy doesn't say what to do on the other machine"
ls "$copy" | grep -q "key\|settings\|mesh" && fail "the copy holds more than history: $(ls "$copy")"

# The days kept: within bounds only, and fewer days drop what is older.
[ "$(curl -s -m 10 -o /dev/null -w '%{http_code}' -X POST $url/storage -d '{"keep":{"requests":3}}')" = 400 ] || fail "3 days of requests weren't refused"
run "$home" storage keep requests 30 --port 7796 >"$work/said" || fail "tokenmeter storage keep failed: $(cat "$work/said")"
for _ in $(seq 1 40); do
    curl -sf -m 10 $url/storage >"$work/storage"
    [ "$(field "$work/storage" database.requests)" = 300 ] && break
    sleep 0.5
done
[ "$(field "$work/storage" database.requests)" = 300 ] || fail "with 30 days kept the database holds $(field "$work/storage" database.requests) requests, not 300"
[ "$(kind requests days)" = 30 ] || fail "the days kept read $(kind requests days) after being set to 30"
curl -sf -m 10 -X POST $url/storage -d '{"keep":{"replies":10},"now":true}' >/dev/null || fail "10 days of agent reports weren't taken"
for _ in $(seq 1 40); do
    curl -sf -m 10 $url/storage >"$work/storage"
    [ "$(field "$work/storage" database.replies)" = 30 ] && break
    sleep 0.5
done
[ "$(field "$work/storage" database.replies)" = 30 ] || fail "with 10 days kept the database holds $(field "$work/storage" database.replies) agent lines, not 30"
run "$home" storage --port 7796 >"$work/said" || fail "tokenmeter storage failed"
grep -q "Requests" "$work/said" && grep -q "30 days" "$work/said" && grep -q "Set aside" "$work/said" || fail "tokenmeter storage doesn't say what is kept: $(cat "$work/said")"
run "$home" storage remove-old --port 7796 >/dev/null || fail "tokenmeter storage remove-old failed"
[ ! -e "$data/before-sqlite" ] || fail "before-sqlite is still there after remove-old"
# The days are remembered over a restart.
stop
start "$home"
[ "$(kind requests days)" = 30 ] && [ "$(kind replies days)" = 10 ] || fail "the days kept were forgotten over a restart"
[ "$(field "$work/storage" database.requests)" = 300 ] || fail "after a restart the database holds $(field "$work/storage" database.requests) requests"

# Another machine takes the copy: not while its service runs, and then it answers with what was copied.
if run "$home" storage take "$copy" >"$work/said" 2>&1; then fail "the history was taken while the service was running"; fi
stop
other="$work/other"
mkdir -p "$other/share/Tokenmeter"
if run "$other" storage take "$work" >"$work/said" 2>&1; then fail "a folder that isn't a copy was taken"; fi
run "$other" storage take "$copy" >"$work/said" 2>&1 || fail "tokenmeter storage take failed: $(cat "$work/said")"
grep -q "is in place" "$work/said" || fail "taking the copy doesn't say it is in place: $(cat "$work/said")"
start "$other"
[ "$(field "$work/storage" database.requests)" = 600 ] || fail "the other machine holds $(field "$work/storage" database.requests) requests of the 600 copied"
curl -sf -m 60 "$url/performance?range=all&machine=here" >"$work/performance" || fail "Performance wasn't answered on the other machine"
[ "$(field "$work/performance" rows)" = 600 ] || fail "Performance on the other machine counts $(field "$work/performance" rows) requests"
stop
echo "Storage: seven kinds listed, 600 requests exported as CSV and JSON, days kept changed and remembered, and the copied history taken by another machine."
