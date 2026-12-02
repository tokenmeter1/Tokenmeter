#!/bin/sh
# J's one-minute test, end to end: a slow agent task told as where its wait went. Two services in one mesh on
# ports 7795 (ada, where the agent and its MCP Proxy run) and 7796 (bo, where the MCP server runs behind a second
# MCP Proxy). The task: the model for 20 s, a tool call of 30 s that the reporter, ada's proxy (27 s) and bo's proxy
# (24 s) all saw, the model again for 8 s, then 10 s nothing saw. Sessions must say so, part by part, with evidence.
# The lines are posted as the agent's reporter and the proxies would write them; no traffic is made.
#
#   Linux/tests/wait.sh [path to the tokenmeter binary]
set -eu

tokenmeter=$(realpath "${1:-.build/release/tokenmeter}")
work=$(mktemp -d)
pids=
trap 'for pid in $pids; do kill $pid 2>/dev/null || true; done; wait 2>/dev/null; rm -rf "${work:?}" || true' EXIT
fail() {
    echo "FAILED: $1" >&2
    for name in ada bo; do [ -f "$work/$name.log" ] && { echo "--- $name" >&2; tail -5 "$work/$name.log" >&2; }; done
    exit 1
}
field() { python3 -c 'import json, sys; d = json.load(sys.stdin); print(('"$1"'))'; }
serve() { # name port
    mkdir -p "$work/$1"
    env HOME="$work/$1" XDG_DATA_HOME="$work/$1/share" XDG_CONFIG_HOME="$work/$1/config" TOKENMETER_NAME="$1" \
        "$tokenmeter" serve --port "$2" >"$work/$1.log" 2>&1 &
    pids="$pids $!"
}
ada=http://127.0.0.1:7795; bo=http://127.0.0.1:7796
until_is() { # url expression expected what
    for _ in $(seq 1 40); do
        got=$(curl -sf -m 5 "$1" | field "$2" 2>/dev/null || true)
        [ "$got" = "$3" ] && return 0
        sleep 2
    done
    fail "$4 (got: $got)"
}

serve ada 7795
serve bo 7796
for url in $ada $bo; do until_is $url/mesh 'len(d["members"])' 1 "a service didn't start"; done
curl -sf -m 10 -X POST $ada/mesh -H 'Content-Type: application/json' -d '{"add":"127.0.0.1:7796"}' >/dev/null || fail "ada couldn't add bo"
for url in $ada $bo; do until_is $url/mesh 'sorted(m["name"] for m in d["members"])' "['ada', 'bo']" "the two didn't become one mesh"; done

now=$(python3 -c 'import time; print(int(time.time() * 1000))')
at() { echo $((now - $1)); }
cat > "$work/agent" <<EOF
{"v":2,"event":"mcp_servers","agent":"test-agent","session":"s1","time":$(at 80000),"servers":[{"name":"search","host":"bo","port":18931}]}
{"v":2,"event":"task_start","agent":"test-agent","session":"s1","time":$(at 70000)}
{"v":2,"event":"reply","agent":"test-agent","session":"s1","time":$(at 50000),"baseUrl":"http://127.0.0.1:8080/v1","model":"m","promptTokens":4000,"outputTokens":300,"durationMs":20000,"stop":"toolUse","toolCalls":["c1"]}
{"v":2,"event":"tool_start","agent":"test-agent","session":"s1","time":$(at 50000),"tool":"mcp__search__find","callId":"c1"}
{"v":2,"event":"tool_call","agent":"test-agent","session":"mcp-1","time":$(at 20500),"durationMs":27000,"tool":"mcp__search__find","rpc":"n:3","via":"mcp-proxy","ok":true,"bytesIn":300,"bytesOut":52000}
{"v":2,"event":"tool_end","agent":"test-agent","session":"s1","time":$(at 20000),"tool":"mcp__search__find","callId":"c1","ok":true}
{"v":2,"event":"reply","agent":"test-agent","session":"s1","time":$(at 12000),"baseUrl":"http://127.0.0.1:8080/v1","model":"m","promptTokens":4400,"outputTokens":200,"durationMs":8000,"stop":"stop"}
{"v":2,"event":"task_end","agent":"test-agent","session":"s1","time":$(at 2000),"ok":true}
EOF
cat > "$work/server" <<EOF
{"v":2,"event":"tool_call","agent":"test-agent","session":"mcp-1","time":$(at 21000),"durationMs":24000,"tool":"mcp__search__find","rpc":"n:3","via":"mcp-proxy","ok":true,"bytesIn":300,"bytesOut":52000}
EOF
curl -sf -m 10 $ada/v1/agent-reports --data-binary @"$work/agent" >/dev/null || fail "ada didn't take the reports"
curl -sf -m 10 $bo/v1/agent-reports --data-binary @"$work/server" >/dev/null || fail "bo didn't take its proxy's call"
! grep -rqs '"mcp-1"' "$work/ada" "$work/bo" || fail "an MCP session was written down as the server gave it"
# bo sees ada's agent too (Agents Live and the Machine Room's agent houses ask the other members), on ada's plot.
until_is $bo/agents/live 'sorted(set(i["agent"] for i in d["recent"] if i.get("member")))' "['test-agent']" "bo doesn't see ada's agent"
until_is $bo/room/campus '[(a["agent"], a["plot"] != "here") for a in d.get("campus", d).get("agents", [])]' "[('test-agent', True)]" "bo's Machine Room has no house for ada's agent"

session() { # url
    id=$(curl -sf "$1/xray?days=1" | field '[s["id"] for s in d["sessions"] if s["name"] == "test-agent"][0]') || return 1
    curl -sf -G "$1/xray/session" --data-urlencode "id=$id"
}
sentence='[t["breakdown"]["sentence"] for t in d["tasks"]][0]'
want="This task took 1 min 8 s: model 28 s, tools 30 s (24 s in the server on bo, 3.0 s on the way, 3.0 s before it reached the server), not seen 10 s."
for _ in $(seq 1 40); do
    got=$(session $ada | field "$sentence" 2>/dev/null || true)
    [ "$got" = "$want" ] && break
    sleep 2
done
[ "$got" = "$want" ] || fail "the task wasn't told part by part (got: $got)"
story=$(session $ada)
echo "$story" | field '[round(p["seconds"]) for p in d["tasks"][0]["breakdown"]["parts"]]' | grep -q "^\[28, 24, 3, 3, 10\]$" || fail "the parts"
echo "$story" | field 'float(sum(p["seconds"] for p in d["tasks"][0]["breakdown"]["parts"])) == float(d["tasks"][0]["breakdown"]["seconds"]) == 68' | grep -q "^True$" || fail "the parts don't add up to the task"
echo "$story" | field '[p["evidence"][0] for p in d["tasks"][0]["breakdown"]["parts"] if p["key"] == "server"][0]' \
    | grep -q "MCP Proxy on bo 24 s (in the server), 300 B sent, 52.0 KB back" || fail "the server's part has no evidence"
echo "$story" | field 'd["tasks"][0]["breakdown"]["watching"]' | grep -q "^Seen by test-agent's reporter, the MCP Proxy here and the MCP Proxy on bo.$" || fail "who was watching"
# The receipt under the sentence: turns, tokens the tool's answer added, and the bytes the proxy saw.
receipt='{l["key"]: l["text"] for l in d["tasks"][0]["receipt"]["lines"]}'
echo "$story" | field "$receipt[\"turns\"]" | grep -q "^2 model requests, 1 tool call$" || fail "the receipt's turns: $(echo "$story" | field "$receipt")"
echo "$story" | field "$receipt[\"toolAnswers\"]" | grep -q "^about 100 tokens added to the context (inferred)$" || fail "the receipt's tool answers"
echo "$story" | field "$receipt[\"bytes\"]" | grep -q "^300 B sent, 52.0 KB back in 1 call (proxy-observed)$" || fail "the receipt's tool bytes"
echo "$story" | field '[l["evidence"][0] for l in d["tasks"][0]["receipt"]["lines"] if l["key"] == "bytes"][0]' | grep -q "mcp__search__find" || fail "the bytes line has no evidence"
echo "$story" | field '[len(d["tools"]), d["tools"][0]["seenBy"]]' | grep -q "^\[1, \['reporter-confirmed', 'proxy-observed'\]\]$" || fail "the call wasn't told once"
echo "$story" | field 'len([s for s in d["notes"] if "proxy-observed" in s])' | grep -q "^1$" || fail "how it is known"
# The task as its agent loop: Step 1, the call it asked for (by id), Step 2, then the 10 s nothing saw, each row with its
# evidence. In one minute: the tool took 30 s, 24 s of it in the server on bo; 10 s at the end was never seen.
trace=$(curl -sf -G "$ada/xray/trace" --data-urlencode "id=$(curl -sf "$ada/xray?days=1" | field '[s["id"] for s in d["sessions"] if s["name"] == "test-agent"][0]')" --data-urlencode "task=1") \
    || fail "no trace for the task"
echo "$trace" | field '[(r["label"], r["depth"]) for r in d["rows"]]' | grep -q "^\[('Step 1', 0), ('find', 1), ('Step 2', 0), ('Not seen', 0)\]$" \
    || fail "the trace's rows: $(echo "$trace" | field '[(r["label"], r["depth"]) for r in d["rows"]]')"
echo "$trace" | field '[(r["link"], r["server"], r["machine"], round(r["inServer"]), round(r["seconds"])) for r in d["rows"] if r["kind"] == "tool"][0]' \
    | grep -q "^('exact', 'search', 'bo', 24, 30)$" || fail "the tool's row: $(echo "$trace" | field '[r for r in d["rows"] if r["kind"] == "tool"]')"
echo "$trace" | field '[d["links"], round(d["notSeen"]), [r["evidence"][0] for r in d["rows"] if r["kind"] == "unseen"][0].split(": ", 1)[1]]' \
    | grep -q "^\['exact', 10, 'Nothing reported after Step 2 ended, before the task ended'\]$" || fail "the not seen row: $(echo "$trace" | field '[r for r in d["rows"] if r["kind"] == "unseen"]')"
# The same call in the tool stats: one call of find at search on bo, on the critical path, opening that trace.
curl -sf "$ada/xray/tools?days=1" | field '[(t["name"], t["server"], t["calls"], round(t["success"]), round(t["median"]), round(t["critical"]), t["slowest"]["task"]) for t in d["tools"]]' \
    | grep -q "^\[('find', 'search', 1, 1, 30, 30, 1)\]$" || fail "the tool stats: $(curl -sf "$ada/xray/tools?days=1")"
# The Agents Live card: the call ended, seen by the reporter and both proxies, shown once.
curl -sf "$ada/agents/live" | field '[(i["name"], i["server"]) for i in d["recent"] if i["kind"] == "tool"]' | grep -q "^\[('find', 'search')\]$" \
    || fail "the live feed: $(curl -sf "$ada/agents/live")"
# The proxies' lines make no session of their own. (A server that happens to run on this machine, such as another
# test's stand-in, shows as a "quiet" session of its own, which is none of the proxies' doing. Reports that other
# agents left in ~/.tokenmeter/reports, which every service of this user reads, would show here too.)
sources='sorted((s["source"], s["name"]) for s in d["sessions"] if s["source"] != "quiet")'
curl -sf "$ada/xray?days=1" | field "$sources" | grep -q "^\[('agent', 'test-agent')\]$" \
    || fail "the proxy's call made a session of its own: $(curl -sf "$ada/xray?days=1" | field "$sources")"

# The Agents page and `tokenmeter tools`: the server's calls split call by call, not as averages.
until_is $ada/tools '[(s["name"], s["kind"], s["machine"], (s.get("pairs") or {}).get("calls")) for s in d["servers"]]' "[('search', 'member', 'bo', 1)]" "the paired call isn't on search's row"
curl -sf $ada/tools | field '[s["split"] for s in d["servers"]][0]' \
    | grep -q "^Over the last day, 1 call timed by both MCP Proxies: it took 27 s, 24 s in the server on bo and 3.0 s on the way there and back.$" \
    || fail "the split: $(curl -sf $ada/tools | field '[s["split"] for s in d["servers"]][0]')"

# Slow tool or large answer: one MCP Proxy beside the agent noted when the answer's first byte came (1.5 s) and how
# long the 40 MB answer took to come in (8.5 s), with the round trip to the server's machine (0.5 ms). The tool's
# time splits into the server and the answer coming back, and the call's evidence says which it mostly was.
cat > "$work/wire" <<EOF
{"v":2,"event":"task_start","agent":"wire-agent","session":"s3","time":$(at 100000)}
{"v":2,"event":"reply","agent":"wire-agent","session":"s3","time":$(at 90000),"baseUrl":"http://127.0.0.1:8080/v1","model":"m","promptTokens":3000,"outputTokens":100,"durationMs":10000,"stop":"toolUse"}
{"v":2,"event":"tool_start","agent":"wire-agent","session":"s3","time":$(at 90000),"tool":"mcp__files__read_all","callId":"w1"}
{"v":2,"event":"tool_call","agent":"wire-agent","session":"mcp-2","time":$(at 79500),"durationMs":10000,"tool":"mcp__files__read_all","rpc":"n:9","via":"mcp-proxy","ok":true,"bytesIn":200,"bytesOut":40000000,"firstMs":1500,"backMs":8500,"rttMs":0.5}
{"v":2,"event":"tool_end","agent":"wire-agent","session":"s3","time":$(at 79000),"tool":"mcp__files__read_all","callId":"w1","ok":true}
{"v":2,"event":"reply","agent":"wire-agent","session":"s3","time":$(at 74000),"baseUrl":"http://127.0.0.1:8080/v1","model":"m","promptTokens":3500,"outputTokens":100,"durationMs":5000,"stop":"stop"}
{"v":2,"event":"task_end","agent":"wire-agent","session":"s3","time":$(at 74000),"ok":true}
EOF
curl -sf -m 10 $ada/v1/agent-reports --data-binary @"$work/wire" >/dev/null || fail "ada didn't take the large answer's task"
wire_session() {
    id=$(curl -sf "$ada/xray?days=1" | field '[s["id"] for s in d["sessions"] if s["name"] == "wire-agent"][0]') || return 1
    curl -sf -G "$ada/xray/session" --data-urlencode "id=$id"
}
want="This task took 26 s: model 15 s, tools 11 s (1.5 s in the server, 8.5 s answer coming back, 1.0 s before it reached the server)."
for _ in $(seq 1 30); do
    got=$(wire_session | field "$sentence" 2>/dev/null || true)
    [ "$got" = "$want" ] && break
    sleep 2
done
[ "$got" = "$want" ] || fail "the large answer wasn't told apart from the tool (got: $got)"
wire_session | field '[p["evidence"][0] for p in d["tasks"][0]["breakdown"]["parts"] if p["key"] == "transfer"][0]' \
    | grep -q "first byte after 1.5 s (0.5 ms round trip), answer 40.0 MB in 8.5 s: mostly a large transfer" \
    || fail "the answer's part has no verdict: $(wire_session | field '[p for p in d["tasks"][0]["breakdown"]["parts"] if p["key"] == "transfer"]')"

# The Doctor names the slowest task lately by its biggest part, with the same sentence and a link Sessions finds.
cat > "$work/slow" <<EOF
{"v":2,"event":"task_start","agent":"slow-agent","session":"s2","time":$(at 200000)}
{"v":2,"event":"reply","agent":"slow-agent","session":"s2","time":$(at 40000),"baseUrl":"http://127.0.0.1:8080/v1","model":"m","promptTokens":9000,"outputTokens":900,"durationMs":150000,"stop":"stop"}
{"v":2,"event":"task_end","agent":"slow-agent","session":"s2","time":$(at 30000),"ok":true}
EOF
curl -sf -m 10 $ada/v1/agent-reports --data-binary @"$work/slow" >/dev/null || fail "ada didn't take the slow task"
finding='[f for f in d.get("doctor") or [] if f["kind"] == "slowTask"]'
for _ in $(seq 1 30); do
    got=$(curl -sf -m 5 $ada/status | field "$finding[0][\"title\"]" 2>/dev/null || true)
    [ "$got" = "A slow task waited mostly on the model" ] && break
    sleep 2
done
[ "$got" = "A slow task waited mostly on the model" ] || fail "the Doctor didn't name the slow task (got: $got)"
curl -sf $ada/status | field "$finding[0][\"evidence\"]" | grep -q "^This task took 2 min 50 s: model 2 min 30 s, not seen 20 s\. Task 1 of slow-agent's session" \
    || fail "the finding's sentence isn't the Sessions page's: $(curl -sf $ada/status | field "$finding[0][\"evidence\"]")"
curl -sf $ada/status | field "$finding[0][\"task\"]" > "$work/link"
python3 - "$work/link" "$(curl -sf "$ada/xray?days=1")" <<'PY' || fail "the finding's link finds no session"
import datetime, json, sys
link = eval(open(sys.argv[1]).read())
sessions = json.loads(sys.argv[2])["sessions"]
def at(text): return datetime.datetime.fromisoformat(text.replace("Z", "+00:00")).timestamp()
held = [s for s in sessions if s["id"].startswith(link["session"] + "|") and at(s["start"]) <= at(link["end"]) + 1 and at(s["end"]) >= at(link["start"]) - 1]
assert link["session"] == "agent|slow-agent|s2" and link["number"] == 1 and len(held) == 1, (link, [s["id"] for s in sessions])
PY

# A stretch picked on the Machine Room's replay over the last ten minutes names the same slow task with the same
# sentence, its parts adding up, a link Sessions finds, and the agent's turns as a chat lane.
stretchNow=$(python3 -c 'import time; print(int(time.time()))')
curl -sf "$ada/room/stretch?from=$((stretchNow - 600))&to=$((stretchNow + 5))" > "$work/stretch" || fail "no stretch answer"
python3 - "$work/stretch" "$(curl -sf "$ada/xray?days=1")" <<'PY' || fail "the stretch: $(head -c 600 "$work/stretch")"
import json, sys
d = json.load(open(sys.argv[1]))
sessions = json.loads(sys.argv[2])["sessions"]
slow = [t for t in d["slowest"] if t["lane"] == "slow-agent"]
assert slow, [t["lane"] for t in d["slowest"]]
task = slow[0]
assert task["breakdown"]["sentence"].startswith("This task took 2 min 50 s: model 2 min 30 s, not seen 20 s"), task["breakdown"]["sentence"]
assert abs(sum(p["seconds"] for p in task["breakdown"]["parts"]) - task["breakdown"]["seconds"]) < 0.01
assert task["link"]["session"] == "agent|slow-agent|s2" and task["link"]["number"] == 1, task["link"]
assert any(s["id"].startswith(task["link"]["session"] + "|") for s in sessions)
lane = [l for l in d["lanes"] if l["name"] == "slow-agent"][0]
assert lane["kind"] == "interactive" and lane["grades"]["timed"] == 1 and lane["requests"] == [], lane
assert "Slowest task:" in d["sentence"] and d["notes"], d
PY
curl -s -o /dev/null -w '%{http_code}' "$ada/room/stretch?from=5&to=1" | grep -q "^400$" || fail "a stretch that ends before it starts isn't refused"

# The same task's receipt, as an agent asks Tokenmeter's MCP server for it.
curl -sf -m 10 -X POST $ada/mcp -H 'Content-Type: application/json' \
    -d '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"task_receipt","arguments":{"agent":"slow-agent"}}}' \
    | field 'd["result"]["content"][0]["text"]' > "$work/receipt" || fail "the MCP server gave no receipt"
grep -q "^slow-agent, task 1 of 1, " "$work/receipt" && grep -q "^This task took 2 min 50 s: model 2 min 30 s, not seen 20 s" "$work/receipt" \
    && grep -q "^Turns: 1 model request" "$work/receipt" || fail "the MCP receipt: $(cat "$work/receipt")"

# Compare alike tasks: six tasks of each model that started alike; "fast" answers each turn in 5 s but takes six
# turns, "steady" takes 12 s a turn and two. Sessions and the Doctor must say the faster model made tasks slower.
python3 - "$now" > "$work/compare" <<'PY'
import json, sys
now = int(sys.argv[1])
lines = []
for i in range(12):
    model, turns, each = ("fast", 6, 5000) if i % 2 == 0 else ("steady", 2, 12000)
    start = now - 3_600_000 + i * 120_000
    session = "c%d" % i
    def line(**fields):
        lines.append(json.dumps(dict({"v": 2, "agent": "cmp-agent", "session": session, "project": "/work"}, **fields)))
    line(event="task_start", time=start, askChars=300)
    t = start
    for turn in range(turns):
        t += each
        line(event="reply", time=t, baseUrl="http://127.0.0.1:8080/v1", model=model, promptTokens=9000 + turn * 500,
             outputTokens=200, durationMs=each, stop="stop" if turn == turns - 1 else "toolUse")
    line(event="task_end", time=t + 500, ok=True)
print("\n".join(lines))
PY
curl -sf -m 10 $ada/v1/agent-reports --data-binary @"$work/compare" >/dev/null || fail "ada didn't take the alike tasks"
want="fast answered each turn 58% faster but needed 3.0 times the turns, so you waited 24% longer than with steady (6 vs 6 tasks)."
for _ in $(seq 1 30); do
    got=$(curl -sf -m 10 "$ada/xray/compare?days=1" | field 'd["comparison"]["sentence"] if d.get("comparison") else ""' 2>/dev/null || true)
    case "$got" in *"$want"*) break ;; esac
    sleep 2
done
case "$got" in *"$want"*) ;; *) fail "the alike tasks weren't compared (got: $got)" ;; esac
curl -sf "$ada/xray/compare?days=1" | field '[(f["key"], f["verdict"]) for f in d["comparison"]["figures"] if f["key"] in ("wait", "turns", "perTurn")]' \
    | grep -q "^\[('wait', 'worse'), ('turns', 'worse'), ('perTurn', 'better')\]$" || fail "the comparison's verdicts"
for _ in $(seq 1 40); do
    got=$(curl -sf -m 5 $ada/status | field '[f["title"] for f in d.get("doctor") or [] if f["kind"] == "fasterSlower"]' 2>/dev/null || true)
    [ "$got" = "['A faster model made tasks slower']" ] && break
    sleep 3
done
[ "$got" = "['A faster model made tasks slower']" ] || fail "the Doctor didn't name the faster model that made tasks slower (got: $got)"

# Where the tokens went: the third call found nothing cached though the second had sent 9,000 of its tokens, so the
# model read them again, about 9 s of its 9.6 s wait for the first token. The flow adds up both ways and says so.
# Only the second reply said how much was thinking; the others' output stays unsplit.
cat > "$work/cache" <<EOF
{"v":2,"event":"task_start","agent":"cache-agent","session":"s4","time":$(at 300000),"askChars":800}
{"v":2,"event":"reply","agent":"cache-agent","session":"s4","time":$(at 280000),"baseUrl":"http://127.0.0.1:8080/v1","model":"m","promptTokens":8000,"cachedTokens":0,"outputTokens":200,"durationMs":10000,"ttftMs":8000,"stop":"toolUse"}
{"v":2,"event":"reply","agent":"cache-agent","session":"s4","time":$(at 260000),"baseUrl":"http://127.0.0.1:8080/v1","model":"m","promptTokens":9000,"cachedTokens":8000,"outputTokens":100,"reasoningTokens":40,"durationMs":3000,"ttftMs":1000,"stop":"toolUse"}
{"v":2,"event":"reply","agent":"cache-agent","session":"s4","time":$(at 240000),"baseUrl":"http://127.0.0.1:8080/v1","model":"m","promptTokens":9600,"cachedTokens":0,"outputTokens":100,"durationMs":12000,"ttftMs":9600,"stop":"stop"}
{"v":2,"event":"task_end","agent":"cache-agent","session":"s4","time":$(at 238000),"ok":true}
EOF
curl -sf -m 10 $ada/v1/agent-reports --data-binary @"$work/cache" >/dev/null || fail "ada didn't take the cache task"
cache_id() { curl -sf "$ada/xray?days=1" | field '[s["id"] for s in d["sessions"] if s["name"] == "cache-agent"][0]'; }
want="Read 26.6k tokens, wrote 400; 30% came from the cache. 9.0k were read again because the cache was lost before call 3, about 9.0 s of reading."
for _ in $(seq 1 30); do
    got=$(curl -sf -G "$ada/xray/tokens" --data-urlencode "id=$(cache_id 2>/dev/null)" -d task=1 | field 'd["sentence"]' 2>/dev/null || true)
    [ "$got" = "$want" ] && break
    sleep 2
done
[ "$got" = "$want" ] || fail "where the tokens went (got: $got)"
flow=$(curl -sf -G "$ada/xray/tokens" --data-urlencode "id=$(cache_id)" -d task=1)
echo "$flow" | field '[(b["key"], b["tokens"]) for b in d["inputs"]]' | grep -q "^\[('start', 7800), ('ask', 200), ('turns', 17300), ('tools', 1300)\]$" \
    || fail "what went in: $(echo "$flow" | field 'd["inputs"]')"
echo "$flow" | field 'sum(b["tokens"] for b in d["inputs"]) == sum(b["tokens"] for b in d["reads"]) == d["read"] == 26600' | grep -q "^True$" || fail "the flow doesn't add up"
echo "$flow" | field '[(b["key"], b["witness"], b["estimated"]) for b in d["reads"] if b["key"] == "lost"]' \
    | grep -q "^\[('lost', 'reporter-confirmed', True)\]$" || fail "the loss isn't labelled"
echo "$flow" | field '[(b["key"], b["tokens"]) for b in d["outputs"]]' | grep -q "^\[('thinking', 40), ('tool', 60), ('written', 300)\]$" \
    || fail "what came out: $(echo "$flow" | field 'd["outputs"]')"
curl -sf -G "$ada/xray/session" --data-urlencode "id=$(cache_id)" | field 'd["tasks"][0]["tokens"]["sentence"]' | grep -q "^Read 26.6k tokens" \
    || fail "the task in Sessions carries no token flow"
curl -sf -m 10 -X POST $ada/mcp -H 'Content-Type: application/json' \
    -d '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"task_receipt","arguments":{"agent":"cache-agent"}}}' \
    | field 'd["result"]["content"][0]["text"]' | grep -q "^Where the tokens went: Read 26.6k tokens, wrote 400; 30% came from the cache. 9.0k were read again" \
    || fail "the MCP receipt doesn't say where the tokens went"

echo "Where the wait went: a slow task traced step by step (the tool under the step that asked for it, the time not seen as its own row) and its tool in the tool stats and the live feed, told as the model, the server, the way there and back, before the server and not seen, a large answer told apart from a slow tool, adding up to the task, with the evidence and who was watching, its receipt (turns, tokens from the tool answer, bytes) also through the MCP server, alike tasks compared by model with the Doctor naming the faster model that made tasks slower, where the tokens went with the cache lost between turns, from the reporter and two MCP Proxies on two machines, the server's calls split call by call on the Agents page, the Doctor naming the slowest task with a link Sessions finds, and a stretch picked on the replay naming it the same way: all as expected."
