#!/bin/sh
# The history moves into the database once, whole, and is read from there. A service on port 7795 is started on a
# month of requests and ten days of agent work as versions before 0.9.0 kept them (two files of JSON lines,
# written here; no traffic is made). It must take both files into `tokenmeter.db` and set them aside in
# `before-sqlite`, leave out what is too old or not JSON, answer the Performance and Sessions pages from the
# database, find everything again after a restart with nothing in twice, remove the set-aside files when asked,
# and refuse to touch a database laid out by a later version.
#
#   Linux/tests/history-store.sh [path to the tokenmeter binary]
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
url=http://127.0.0.1:7795
data="$work/home/share/Tokenmeter"
mkdir -p "$data"

python3 - "$data" <<'PY'
import json, random, sys, time
now = int(time.time()); random.seed(11); folder = sys.argv[1]
rows = []
for day in range(30):
    for n in range(200):
        t = now - day * 86400 - random.randint(900, 86399)
        out = random.randint(40, 900); prompt = random.randint(800, 30000)
        rows.append({"t": t, "s": "localhost:8080", "e": "llama.cpp", "m": "model-%d" % (n % 3), "c": "pi" if n % 2 else None, "n": 1,
                     "p": prompt, "k": int(prompt * 0.6), "o": out, "pf": prompt * 0.4, "dc": out * 25.0, "ft": 420.0, "tps": 40.0,
                     "ss": "conv-%d-%d" % (day, n // 20)})
rows.sort(key=lambda row: row["t"])
with open(folder + "/requests.jsonl", "w") as f:
    # One from before the days kept, and one line that isn't JSON: neither goes in.
    f.write(json.dumps(dict(rows[0], t=now - 200 * 86400)) + "\n")
    f.write("this line is not JSON\n")
    for row in rows: f.write(json.dumps({k: v for k, v in row.items() if v is not None}, separators=(",", ":")) + "\n")
lines = []
for day in range(10):
    for task in range(40):
        t = now - day * 86400 - random.randint(900, 86399)
        base = {"a": "test-agent", "k": 0, "m": "m", "o": 0, "p": 0, "s": "127.0.0.1:8080", "ss": "s-%d-%d" % (day, task // 4)}
        lines.append((t, dict(base, ac=200, ev="task_start", t=t)))
        prompt = 9000
        for step in range(random.randint(3, 8)):
            t += random.randint(4, 30); prompt += random.randint(200, 2500); out = random.randint(100, 600)
            lines.append((t, dict(base, d=out * 26.0, ft=500.0, k=int(prompt * 0.8), o=out, p=prompt, pj="/work", st="toolUse", t=t)))
            call = "c-%d-%d-%d" % (day, task, step)
            lines.append((t, dict(base, ci=call, ev="tool_start", t=t, tl="read_file")))
            t += random.randint(1, 8)
            lines.append((t, dict(base, ci=call, ev="tool_end", ok=True, t=t, tl="read_file")))
        lines.append((t + 1, dict(base, ev="task_end", ok=True, st="stop", t=t + 1)))
lines.sort(key=lambda line: line[0])
with open(folder + "/agent-replies.jsonl", "w") as f:
    for _, line in lines: f.write(json.dumps(line, sort_keys=True, separators=(",", ":")) + "\n")
print(len(rows), len(lines))
PY

field() { python3 -c 'import json, sys
value = json.load(open(sys.argv[1]))
for key in sys.argv[2].split("."): value = value[key] if isinstance(value, dict) else value[int(key)]
print(json.dumps(value) if isinstance(value, (dict, list, bool)) or value is None else value)' "$1" "$2"; }
start() {
    env HOME="$work/home" XDG_DATA_HOME="$work/home/share" XDG_CONFIG_HOME="$work/home/config" "$tokenmeter" serve --port 7795 >>"$work/log" 2>&1 &
    pid=$!
    for _ in $(seq 1 60); do curl -sf -m 2 -o /dev/null $url/status && break; sleep 0.5; done
    curl -sf -m 5 -o /dev/null $url/status || fail "the service didn't start"
}
stop() {
    kill $pid 2>/dev/null || true
    wait $pid 2>/dev/null || true
    pid=
}
settled() {
    for _ in $(seq 1 120); do
        curl -sf -m 10 $url/storage >"$work/storage" || fail "GET /storage wasn't answered"
        [ "$(field "$work/storage" reading)" = false ] && return 0
        sleep 0.5
    done
    fail "the history was still being read after a minute"
}

# The first start: both files go in.
start
curl -sf -m 10 "$url/performance?range=all" >"$work/early" || fail "Performance wasn't answered while the history moved in"
grep -q '"reading"' "$work/early" || fail "Performance doesn't say whether the history is still being read"
settled
[ "$(field "$work/storage" database.requests)" = 6000 ] || fail "the database holds $(field "$work/storage" database.requests) requests of the 6000 within the days kept"
replies=$(field "$work/storage" database.replies)
[ "$replies" -gt 3000 ] || fail "the database holds only $replies of the agents' lines"
[ "$(field "$work/storage" aside.files)" = '["agent-replies.jsonl", "requests.jsonl"]' ] || fail "the old files weren't both set aside: $(field "$work/storage" aside.files)"
[ ! -e "$data/requests.jsonl" ] && [ ! -e "$data/agent-replies.jsonl" ] || fail "an old file is still in the data folder"
[ -s "$data/before-sqlite/requests.jsonl" ] || fail "requests.jsonl isn't in before-sqlite"
[ "$(field "$work/storage" unread)" = '{}' ] || fail "a file is reported unread: $(field "$work/storage" unread)"
grep -q "requests.jsonl is in the database now (6000 of its 6002 lines kept" "$work/log" || fail "the log doesn't say what was kept of requests.jsonl"

answers() {
    curl -sf -m 60 "$url/performance?range=all&machine=here" >"$work/performance$1" || fail "Performance wasn't answered ($1)"
    [ "$(field "$work/performance$1" rows)" = 6000 ] || fail "Performance counts $(field "$work/performance$1" rows) requests of all time, not 6000 ($1)"
    [ "$(field "$work/performance$1" logged)" = 6000 ] || fail "Performance says $(field "$work/performance$1" logged) requests were ever logged ($1)"
    [ "$(field "$work/performance$1" reading)" = false ] || fail "Performance still says it is reading ($1)"
    curl -sf -m 60 "$url/xray?machine=here&days=14" >"$work/list$1" || fail "the session list wasn't answered ($1)"
    python3 -c 'import json, sys; print("\n".join(sorted(s["id"] + " %d %d" % (s["calls"], s["tasks"]) for s in json.load(open(sys.argv[1]))["sessions"])))' "$work/list$1" >"$work/sessions$1"
    [ "$(wc -l <"$work/sessions$1")" -gt 90 ] || fail "the list told only $(wc -l <"$work/sessions$1") sessions ($1)"
    curl -sf -m 60 "$url/xray/tools?machine=here&days=14" >"$work/tools$1" || fail "the tool figures weren't answered ($1)"
    grep -q '"read_file"' "$work/tools$1" || fail "the tool figures don't name the tool ($1)"
    field "$work/tools$1" calls >"$work/calls$1"
}
answers 1
# Asked again, the running totals answer the same.
curl -sf -m 60 "$url/performance?range=all&machine=here" >"$work/again" || fail "Performance wasn't answered a second time"
[ "$(field "$work/again" rows)" = 6000 ] && [ "$(field "$work/again" all.output)" = "$(field "$work/performance1" all.output)" ] || fail "Performance asked again counts differently"
# Sessions that ended are told once and kept; give the service a moment to do so, then they must read the same.
sleep 20
answers 2
cmp -s "$work/sessions1" "$work/sessions2" || fail "the sessions read differently once they were kept: $(diff "$work/sessions1" "$work/sessions2" | head -4)"
cmp -s "$work/calls1" "$work/calls2" || fail "the tool calls count differently once the sessions were kept: $(cat "$work/calls1") then $(cat "$work/calls2")"
kept=$(curl -sf -m 10 $url/storage | python3 -c 'import json, sys; print(json.load(sys.stdin)["database"]["sessions"])')
[ "$kept" -gt 100 ] || fail "only $kept sessions were kept in the database"

# A restart: everything is there again, at once, and nothing twice.
stop
start
settled
[ "$(field "$work/storage" database.requests)" = 6000 ] || fail "after a restart the database holds $(field "$work/storage" database.requests) requests"
[ "$(field "$work/storage" database.replies)" = "$replies" ] || fail "after a restart the database holds $(field "$work/storage" database.replies) of the agents' lines, not $replies"
answers 3
cmp -s "$work/sessions1" "$work/sessions3" || fail "the sessions read differently after a restart: $(diff "$work/sessions1" "$work/sessions3" | head -4)"
cmp -s "$work/calls1" "$work/calls3" || fail "the tool calls count differently after a restart"

# The set-aside files go when asked, and only then.
[ "$(curl -s -m 10 -o /dev/null -w '%{http_code}' -X POST $url/storage -d '{"remove":"everything"}')" = 400 ] || fail "POST /storage took something other than before-sqlite"
curl -sf -m 10 -X POST $url/storage -d '{"remove":"before-sqlite"}' >"$work/storage" || fail "the set-aside files couldn't be removed"
[ "$(field "$work/storage" aside.files)" = '[]' ] && [ ! -e "$data/before-sqlite" ] || fail "before-sqlite is still there"
[ "$(field "$work/storage" database.requests)" = 6000 ] || fail "removing the set-aside files touched the database"
stop

# A database from a later version is refused and left as it is.
python3 - "$data/tokenmeter.db" <<'PY'
import sqlite3, sys
db = sqlite3.connect(sys.argv[1]); db.execute("PRAGMA wal_checkpoint(TRUNCATE)"); db.execute("PRAGMA user_version = 9999"); db.commit(); db.close()
PY
before=$(cksum <"$data/tokenmeter.db")
if env HOME="$work/home" XDG_DATA_HOME="$work/home/share" XDG_CONFIG_HOME="$work/home/config" timeout 20 "$tokenmeter" serve --port 7795 >"$work/later" 2>&1; then
    fail "the service started on a database from a later version"
fi
grep -qi "later version" "$work/later" || fail "the refusal doesn't say the history is from a later version: $(head -2 "$work/later")"
[ "$(cksum <"$data/tokenmeter.db")" = "$before" ] || fail "a database from a later version was changed"
echo "The history store: 6000 requests and $replies agent lines moved into the database once, $kept sessions kept, the same answers before and after a restart, and a later version's database left alone."
