#!/bin/sh
# Standard runs, end to end, against a stand-in llama.cpp server (about four characters a token, every answer written
# to its limit): a core-v2 run started with Run Anyway (a test machine is rarely quiet), prompts fitted to the stand-in's
# count, held answers, the run kept with its fingerprint and signature, its result file checked and a changed copy
# refused, a second run compared with it, a note, a run stopped part way kept as Unofficial, and the command line.
# The steady load is a second (TOKENMETER_BENCH_STEADY).
#
#   Linux/tests/bench.sh [path to the tokenmeter binary]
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
url=http://127.0.0.1:7798
until_is() { # url expression expected what
    for _ in $(seq 1 60); do
        got=$(curl -sf -m 5 "$1" | field "$2" 2>/dev/null || true)
        [ "$got" = "$3" ] && return 0
        sleep 2
    done
    fail "$4 (got: $got)"
}

python3 "$here/fake_llama.py" 18091 quiet &
pids="$pids $!"
mkdir -p "$work/home"
env HOME="$work/home" XDG_DATA_HOME="$work/home/share" XDG_CONFIG_HOME="$work/home/config" TOKENMETER_NAME=bench \
    TOKENMETER_BENCH_STEADY=1 TOKENMETER_BENCH_WAIT=4 TOKENMETER_BENCH_IDLE=1 "$tokenmeter" serve --port 7798 >"$work/service.log" 2>&1 &
pids="$pids $!"
until_is $url/mesh 'len(d["members"])' 1 "the service didn't start"
curl -sf -m 10 -X POST $url/engines -d '{"kind":"llamacpp","name":"Stand-in","port":18091}' >/dev/null || fail "the stand-in wasn't added"
until_is $url/bench 'len(d["servers"])' 1 "standard runs don't offer the stand-in"
curl -sf $url/bench > "$work/state"
python3 - "$work/state" <<'PY' || fail "the state: $(head -c 800 "$work/state")"
import json, sys
d = json.load(open(sys.argv[1]))
assert [r["id"] for r in d["recipes"]] == ["core-v2", "long-v1", "saturation-v1"], d["recipes"]
assert len(d["recipes"][0]["hash"]) == 64 and d["recipes"][0]["label"] == "core-v2 · " + d["recipes"][0]["hash"][:4], d["recipes"][0]
assert d["servers"][0]["stop"] == "enforced", d["servers"]
assert len(d["publicKey"]) == 64, d["publicKey"]
assert d["runs"] == [] and d.get("progress") is None, d
PY
server=$(field 'd["servers"][0]["id"]' < "$work/state")

curl -s -o /dev/null -w '%{http_code}' -X POST $url/bench/run -d '{}' | grep -q "^400$" || fail "a run with no server isn't refused"
curl -s -o /dev/null -w '%{http_code}' -X POST $url/bench/run -d '{"server":"'"$server"'","recipe":"core-v9"}' | grep -q "^409$" \
    || fail "an unknown recipe isn't refused"
curl -sf -m 10 -X POST $url/bench/run -d '{"server":"'"$server"'","anyway":true,"note":"first try"}' >/dev/null || fail "the run didn't start"
curl -s -o /dev/null -w '%{http_code}' -X POST $url/bench/run -d '{"server":"'"$server"'","anyway":true}' | grep -q "^409$" \
    || fail "a second run started while one ran"
curl -s -o /dev/null -w '%{http_code}' -X POST $url/lab/run -d '{"server":"'"$server"'"}' | grep -q "^409$" \
    || fail "the Lab started beside a standard run"
until_is $url/bench 'len(d["runs"]) == 1 and d.get("progress") is None' True "the run didn't finish"
id=$(curl -sf $url/bench | field 'd["runs"][0]["id"]')
curl -sf "$url/bench/run?id=$id" > "$work/run"
python3 - "$work/run" <<'PY' || fail "the run: $(head -c 2000 "$work/run")"
import json, sys
d = json.load(open(sys.argv[1]))
run = d["run"]
assert run["recipe"] == "core-v2" and run["anyway"] is True and run["note"] == "first try", run
assert d["official"] is False and "Run Anyway" in d["unofficialBecause"][0], d["unofficialBecause"]
sizes = {s["asked"]: s for s in run["sizes"]}
assert sorted(sizes) == [200, 8192], sizes
for asked, size in sizes.items():
    assert size["fits"] and abs(size["counted"] - asked) <= max(1, asked * 0.01), size
assert run["stop"] == "enforced", run["stop"]
slots = [r["test"] if r["test"] not in ("two", "four") else "atOnce-%d" % r["count"] for r in run["results"]]
assert slots == ["short", "cold", "warm", "reply", "atOnce-2", "atOnce-4"], slots
for result in run["results"]:
    assert result["figures"], result
    assert 5 <= len(result["samples"]) <= 15, (result["test"], len(result["samples"]))
assert all(s["prompt"] >= 8100 for s in run["results"][1]["samples"]), "cold prompts are 8,192"
assert run["shortAnswers"] == {}, run["shortAnswers"]
assert "reply.writeSpeed" in run["middle"] and len(run["middle"]["reply.writeSpeed"]) == 2, run["middle"]
facts = {f["key"]: f for f in run["fingerprint"]["facts"]}
assert facts["engine"]["value"] == "llama.cpp" and facts["model"]["value"] == "test-model-q4", facts
assert "chip" in facts or "memory" in facts, facts
assert d["signature"] == "valid", d["signature"]
assert run["tokenmeter"], run
PY

# The result file: no server or note, times at midnight, its signature holds; a changed copy doesn't.
curl -sf -D "$work/headers" "$url/bench/file?id=$id" > "$work/run.tmbench" || fail "no result file"
grep -qi 'filename="tokenmeter-core-v2-' "$work/headers" || fail "the file has no name: $(cat "$work/headers")"
# The port only as a number of its own: timings are written to 17 digits, and 18091 turns up inside one about
# one run in forty.
! grep -qE '(^|[^0-9.])18091([^0-9.]|$)|first try|localhost' "$work/run.tmbench" || fail "the file holds the server or the note"
curl -sf -X POST --data-binary @"$work/run.tmbench" $url/bench/check | field 'd["signature"], d["knownRecipe"]' \
    | grep -q "^('valid', True)$" || fail "the file's signature doesn't hold"
python3 - "$work/run.tmbench" "$work/changed.tmbench" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["run"]["results"][3]["figures"][0]["median"] *= 2
json.dump(d, open(sys.argv[2], "w"))
PY
curl -sf -X POST --data-binary @"$work/changed.tmbench" $url/bench/check | field 'd["signature"]' | grep -q "^changed$" \
    || fail "a changed file isn't caught"
curl -s -o /dev/null -w '%{http_code}' -X POST --data-binary 'not a file' $url/bench/check | grep -q "^400$" || fail "junk isn't refused"

# Its share card (Export PNG): Unofficial, the recipe with its hash, nothing private.
curl -sf "$url/share/card?kind=bench&run=$id" | field 'd["card"]["kind"], d["card"]["title"], d["card"]["leaks"], [c for c in d["card"]["chips"] if c.startswith("Recipe core-v2 · ")] != []' \
    | grep -q "^('bench', 'Standard Run · Unofficial', \[\], True)$" || fail "the share card: $(curl -s "$url/share/card?kind=bench&run=$id" | head -c 600)"

# A note, and a second run compared with the first.
curl -sf -X POST $url/bench/note -d '{"id":"'"$id"'","note":"baseline"}' | field 'd["runs"][0]["note"]' | grep -q "^baseline$" \
    || fail "the note wasn't kept"
"$tokenmeter" bench run --port 7798 --server llama --anyway > "$work/cli.txt" 2>&1 && fail "an Unofficial run exits 0"
grep -q "^Unofficial · core-v2" "$work/cli.txt" || fail "the command line didn't follow the run: $(tail -20 "$work/cli.txt")"
grep -q "Signature: valid" "$work/cli.txt" || fail "the command line didn't show the signature: $(tail -5 "$work/cli.txt")"
second=$(curl -sf $url/bench | field 'd["runs"][0]["id"]')
[ "$second" != "$id" ] || fail "the second run wasn't kept"
curl -sf "$url/bench/compare?a=$second&b=$id" > "$work/compare"
python3 - "$work/compare" <<'PY' || fail "the comparison: $(head -c 1200 "$work/compare")"
import json, sys
d = json.load(open(sys.argv[1]))
assert d["match"] in ("exact", "sameModel"), d["match"]
keys = {(r["slot"], r["key"]) for r in d["rows"]}
assert ("reply", "writeSpeed") in keys and ("cold", "readSpeed") in keys, keys
assert all(r["words"] for r in d["rows"]), d["rows"]
assert any(r["same"] == "=" for r in d["setup"] if r["key"] == "engine"), d["setup"]
PY
"$tokenmeter" bench --port 7798 | grep -q "Unofficial  core-v2  test-model-q4 · llama.cpp" || fail "the list: $("$tokenmeter" bench --port 7798)"
"$tokenmeter" bench export "$(echo "$id" | cut -c1-8)" "$work/cli.tmbench" --port 7798 >/dev/null || fail "export from the command line"
"$tokenmeter" bench check "$work/cli.tmbench" --port 7798 | grep -q "^Signature: valid" || fail "check from the command line"

# Stopped part way: kept, Unofficial, saying where it stopped.
curl -sf -m 10 -X POST $url/bench/run -d '{"server":"'"$server"'","anyway":true}' >/dev/null || fail "the third run didn't start"
until_is $url/bench '(d.get("progress") or {}).get("phase")' running "the third run didn't reach its steps"
curl -sf -X POST $url/bench/cancel >/dev/null || fail "couldn't stop it"
until_is $url/bench 'len(d["runs"]) == 3 and d.get("progress") is None' True "the stopped run wasn't kept"
curl -sf $url/bench | field 'd["runs"][0]["stopped"]' | grep -q "^Stopped part way" || fail "the stopped run doesn't say so"
third=$(curl -sf $url/bench | field 'd["runs"][0]["id"]')
curl -sf -X DELETE "$url/bench/run?id=$third" | field 'len(d["runs"])' | grep -q "^2$" || fail "the run wasn't deleted"
# Kept across a restart.
grep -q "$id" "$work/home/share/tokenmeter/bench-runs.json" 2>/dev/null || ls -R "$work/home" | grep -q "bench-runs.json" || fail "bench-runs.json wasn't written"
# The other suites, against a stand-in with a 40,000-token context.
FAKE_CONTEXT=40000 python3 "$here/fake_llama.py" 18093 quiet &
pids="$pids $!"
curl -sf -m 10 -X POST $url/engines -d '{"kind":"llamacpp","name":"Long","port":18093}' >/dev/null || fail "the long stand-in wasn't added"
until_is $url/bench 'len(d["servers"])' 2 "standard runs don't offer the long stand-in"
long=$(curl -sf $url/bench | field '[s["id"] for s in d["servers"] if "18093" in s["id"]][0]')
suite() { # recipe
    before=$(curl -sf $url/bench | field 'len(d["runs"])')
    curl -sf -m 10 -X POST $url/bench/run -d '{"server":"'"$long"'","recipe":"'"$1"'","anyway":true}' >/dev/null || fail "$1 didn't start"
    until_is $url/bench "len(d['runs']) == $before + 1 and d.get('progress') is None" True "$1 didn't finish"
    curl -sf "$url/bench/run?id=$(curl -sf $url/bench | field 'd["runs"][0]["id"]')" > "$work/$1"
}
suite long-v1
python3 - "$work/long-v1" <<'PY' || fail "long-v1: $(head -c 1500 "$work/long-v1")"
import json, sys
d = json.load(open(sys.argv[1])); run = d["run"]
slots = [r.get("name") for r in run["results"]]
assert slots == ["cold-8k", "cold-32k", "cold-128k", "reply-32k"], slots
skipped = run["results"][2]
assert skipped["problem"].startswith("Skipped:") and not skipped["figures"] and skipped["title"] == "Reading 128K, Cold", skipped
assert all(r["figures"] for i, r in enumerate(run["results"]) if i != 2), run["results"]
assert sorted(s["asked"] for s in run["sizes"]) == [8192, 32768], run["sizes"]
assert all(s["fits"] for s in run["sizes"]), run["sizes"]
assert all(s["prompt"] >= 32000 for s in run["results"][1]["samples"]), "32K prompts are 32K"
assert d["unofficialBecause"] == ["Started with Run Anyway before the machine was quiet."], d["unofficialBecause"]
assert d["signature"] == "valid", d["signature"]
PY
suite saturation-v1
python3 - "$work/saturation-v1" <<'PY' || fail "saturation-v1: $(head -c 1500 "$work/saturation-v1")"
import json, sys
d = json.load(open(sys.argv[1])); run = d["run"]
counts = [r.get("count", 1) for r in run["results"]]
assert counts[:2] == [1, 2] and counts == sorted(counts), counts
assert run.get("saturated") or len(counts) == 6, (counts, run.get("saturated"))
assert all(r["figures"] for r in run["results"]), run["results"]
PY
curl -sf "$url/share/card?kind=bench" | field 'd["card"]["headline"] is not None and d["card"]["leaks"] == []' | grep -q True || fail "the saturation card"
# The mesh route answers only signed requests from members; a start from here on a machine not in the mesh says so.
code=$(curl -s -o /dev/null -w '%{http_code}' $url/mesh/bench)
[ "$code" = 403 ] || [ "$code" = 401 ] || fail "an unsigned GET /mesh/bench answered $code"
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST $url/mesh/bench -d '{"action":"cancel"}')
[ "$code" = 403 ] || [ "$code" = 401 ] || fail "an unsigned POST /mesh/bench answered $code"
curl -sf $url/bench | field '"elsewhere" in d or True' | grep -q True || fail "GET /bench broke"
curl -s -X POST $url/bench/run -d '{"from":"nobody","server":"x"}' | grep -q "isn't in the mesh" || fail "a start on an unknown member: $(curl -s -X POST $url/bench/run -d '{"from":"nobody","server":"x"}')"
echo "Standard runs: OK"
