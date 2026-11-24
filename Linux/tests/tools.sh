#!/bin/sh
# Checks MCP servers and tool hosts with two services side by side on ports 7791 and 7792, in one mesh: ada takes
# a coding agent's reports, bo is where the agent's MCP server "search" runs (a stand-in listening on port 18931).
# The agent's server list reaching ada, each server placed on a machine, ada asking bo for the process behind the
# port, bo saying it hosts tools, a session's tool time split by server, and that only members may ask.
#
#   Linux/tests/tools.sh [path to the tokenmeter binary]
set -eu

tokenmeter=$(realpath "${1:-.build/release/tokenmeter}")
work=$(mktemp -d)
pids=
trap 'for pid in $pids; do kill $pid 2>/dev/null || true; done; wait 2>/dev/null; rm -rf "${work:?}" || true' EXIT
fail() {
    echo "FAILED: $1" >&2
    for name in ada bo; do [ -f "$work/$name.log" ] && { echo "--- $name" >&2; tail -5 "$work/$name.log" >&2; }; done
    for port in 7791 7792; do curl -s -m 3 "http://127.0.0.1:$port/tools" >&2 || true; echo >&2; done
    exit 1
}
field() { python3 -c 'import json, sys; d = json.load(sys.stdin); print(('"$1"'))'; }
address=$(python3 -c 'import socket; s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.connect(("10.255.255.255", 1)); print(s.getsockname()[0])')

serve() { # name port
    mkdir -p "$work/$1"
    env HOME="$work/$1" XDG_DATA_HOME="$work/$1/share" XDG_CONFIG_HOME="$work/$1/config" TOKENMETER_NAME="$1" \
        "$tokenmeter" serve --port "$2" >"$work/$1.log" 2>&1 &
    pids="$pids $!"
}
ada=http://127.0.0.1:7791; bo=http://127.0.0.1:7792
until_is() { # url expression expected what
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do
        got=$(curl -sf -m 5 "$1" | field "$2" 2>/dev/null || true)
        [ "$got" = "$3" ] && return 0
        sleep 2
    done
    fail "$4 (got: $got)"
}

# The stand-in MCP server: anything that listens on the port.
mkdir -p "$work/mcp"
(cd "$work/mcp" && exec python3 -m http.server 18931 --bind 127.0.0.1 >/dev/null 2>&1) &
pids="$pids $!"

serve ada 7791
serve bo 7792
for url in $ada $bo; do until_is $url/mesh 'len(d["members"])' 1 "a service didn't start"; done
curl -sf -m 10 -X POST $ada/mesh -H 'Content-Type: application/json' -d '{"add":"127.0.0.1:7792"}' >/dev/null || fail "ada couldn't add bo"
names='sorted(m["name"] for m in d["members"])'
for url in $ada $bo; do until_is $url/mesh "$names" "['ada', 'bo']" "the two didn't become one mesh"; done

# Nothing sent yet: nothing listed.
curl -sf $ada/tools | field 'len(d["servers"]), len(d["hosted"])' | grep -q "(0, 0)" || fail "servers are listed before an agent sent any"
"$tokenmeter" tools --port 7791 | grep -q "No coding agent has sent its MCP servers yet" || fail "the command, with no servers"

# The agent's list, with more in it than Tokenmeter keeps, and a session with tools of two servers and one of the agent's own.
now=$(python3 -c 'import time; print(int(time.time() * 1000))')
at() { echo $((now - $1)); }
cat > "$work/reports" <<EOF
{"v":2,"event":"mcp_servers","agent":"test-agent","session":"s1","time":$(at 60000),"servers":[{"name":"search","host":"bo","port":18931,"headers":{"Authorization":"Bearer SECRET"}},{"name":"files","command":"/usr/bin/npx -y files --token SECRET"},{"name":"github","url":"https://api.example.com/mcp?key=SECRET"}]}
{"v":2,"event":"task_start","agent":"test-agent","session":"s1","time":$(at 50000)}
{"v":2,"event":"reply","agent":"test-agent","session":"s1","time":$(at 45000),"baseUrl":"http://127.0.0.1:8080/v1","model":"m","promptTokens":100,"outputTokens":10,"durationMs":4000,"stop":"toolUse"}
{"v":2,"event":"tool_start","agent":"test-agent","session":"s1","time":$(at 44000),"tool":"mcp__search__find","callId":"a"}
{"v":2,"event":"tool_end","agent":"test-agent","session":"s1","time":$(at 24000),"tool":"mcp__search__find","callId":"a","ok":true}
{"v":2,"event":"tool_start","agent":"test-agent","session":"s1","time":$(at 23000),"tool":"mcp__files__read","callId":"b"}
{"v":2,"event":"tool_end","agent":"test-agent","session":"s1","time":$(at 21000),"tool":"mcp__files__read","callId":"b","ok":false}
{"v":2,"event":"tool_start","agent":"test-agent","session":"s1","time":$(at 20000),"tool":"bash","callId":"c"}
{"v":2,"event":"tool_end","agent":"test-agent","session":"s1","time":$(at 15000),"tool":"bash","callId":"c","ok":true}
{"v":2,"event":"reply","agent":"test-agent","session":"s1","time":$(at 10000),"baseUrl":"http://127.0.0.1:8080/v1","model":"m","promptTokens":200,"outputTokens":20,"durationMs":4000,"stop":"stop"}
{"v":2,"event":"task_end","agent":"test-agent","session":"s1","time":$(at 9000),"ok":true}
EOF
curl -sf -m 10 $ada/v1/agent-reports --data-binary @"$work/reports" >/dev/null || fail "ada didn't take the reports"

# Each server on its machine: bo by its name, the program on the agent's machine, the rest outside the mesh.
row() { echo '[(s["kind"], s["machine"], s["host"], s["port"], s["command"]) for s in d["servers"] if s["name"] == "'"$1"'"]'; }
until_is $ada/tools "$(row search)" "[('member', 'bo', 'bo', 18931, '')]" "search isn't placed on bo"
curl -sf $ada/tools | field "$(row files)" | grep -q "\[('here', 'ada', '', 0, 'npx')\]" || fail "a program the agent starts isn't on the agent's machine"
curl -sf $ada/tools | field "$(row github)" | grep -q "\[('outside', 'api.example.com', 'api.example.com', 443, '')\]" || fail "a host that is no member isn't outside the mesh"
curl -sf $ada/tools | grep -q SECRET && fail "something besides a name and a place was kept"
curl -sf $ada/tools | field '[s["agents"] for s in d["servers"] if s["name"] == "search"]' | grep -q "\[\['test-agent'\]\]" || fail "the agent using the server"

# ada asks bo for the process behind the port; bo then knows it hosts tools.
until_is $ada/tools '[(s["process"]["listening"], s["process"]["name"][:6]) for s in d["servers"] if s["name"] == "search" and s.get("process")]' "[(True, 'python')]" "ada doesn't show the process on bo"
until_is $bo/tools '[(h["name"], h["port"], h["by"], h["process"]["listening"]) for h in d["hosted"]]' "[('search', 18931, 'ada', True)]" "bo doesn't know it hosts search"
until_is $ada/mesh '[m.get("tools") for m in d["members"] if m["name"] == "bo"]' "[['search']]" "ada's Mesh page doesn't say bo hosts tools"
until_is $bo/mesh '[m.get("tools") for m in d["members"] if m["me"]]' "[['search']]" "bo's Mesh page doesn't say it hosts tools"
curl -sf $ada/mesh | field '[m.get("tools") for m in d["members"] if m["me"]]' | grep -q "\[\['files'\]\]" || fail "ada's own row"
"$tokenmeter" tools --port 7791 | grep -q "search  on bo · python" || fail "the command doesn't show the server on bo"
"$tokenmeter" tools --port 7792 | grep -q "search  port 18931 · python.*(asked by ada)" || fail "the command on bo doesn't show what it hosts"

# Only members may ask a machine about its processes, and the list stays on the machine.
curl -s -m 5 "http://$address:7792/mesh/tools/process?port=18931" | grep -q "Members of this mesh only" || fail "a machine outside the mesh could ask about a process"
[ "$(curl -s -m 5 -o /dev/null -w '%{http_code}' "http://$address:7791/tools")" != 200 ] || fail "another machine could read the servers"

# The session's tool time, by server and machine.
id=$(curl -sf "$ada/xray?days=1" | field '[s["id"] for s in d["sessions"] if s["name"] == "test-agent"][0]') || fail "the session isn't found"
story=$(curl -sf -G "$ada/xray/session" --data-urlencode "id=$id") || fail "the session isn't told"
echo "$story" | field '[(t["server"], t["place"]["kind"], t["place"]["machine"], t["runs"], round(t["seconds"]), t["failed"], t["tools"]) for t in d["toolServers"]]' \
    | grep -q "\[('search', 'member', 'bo', 1, 20, 0, \['find'\]), ('', 'here', 'ada', 1, 5, 0, \['bash'\]), ('files', 'here', 'ada', 1, 2, 1, \['read'\])\]" \
    || fail "tool time by server: $(echo "$story" | field 'd["toolServers"]')"
# bo, which reads ada's history as a member, tells the same session with the servers where they are seen from there.
until_is "$bo/xray?days=1" 'len([s for s in d["sessions"] if s["name"] == "test-agent"])' 1 "bo doesn't see ada's session"
their=$(curl -sf "$bo/xray?days=1" | field '[s["id"] for s in d["sessions"] if s["name"] == "test-agent"][0]')
until_is "$bo/xray/session?id=$(python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1]))' "$their")" \
    'sorted((t["server"], t["place"]["kind"], t["place"]["machine"]) for t in d["toolServers"])' \
    "[('', 'member', 'ada'), ('files', 'member', 'ada'), ('search', 'here', 'bo')]" "bo doesn't place ada's servers as seen from bo"

# The Machine Room: a workshop on each machine that runs servers, named after them, with no call running now.
until_is $ada/room/campus 'sorted((b["model"], b["state"]) for b in d["scene"]["buildings"] if b["art"] == "tools")' \
    "[('files', 'idle'), ('search', 'idle')]" "the Machine Room has no workshop for each machine's servers"
curl -sf $ada/room/campus | field 'len([k for k in d["scene"]["couriers"] if k.get("tone") == "teal"])' | grep -q "^0$" || fail "tiles travel with no call running"
curl -sf $ada/room/campus | field '[r["text"] for w in d["drawers"] if w["kind"] == "tools" for s in w["sections"] if s["id"] == "time" for r in s["rows"] if r["name"] == "search"]' \
    | grep -q "1 call · 20 s" || fail "the workshop's drawer doesn't give the hour's tool time"
# A call that started and hasn't ended: the workshop on bo is working and tiles are on their way to it.
echo '{"v":2,"event":"tool_start","agent":"test-agent","session":"s1","time":'"$(python3 -c 'import time; print(int(time.time() * 1000))')"',"tool":"mcp__search__find","callId":"z"}' \
    | curl -sf -m 10 $ada/v1/agent-reports --data-binary @- >/dev/null
until_is $ada/room/campus '[(b["state"], b["line"]) for b in d["scene"]["buildings"] if b["art"] == "tools" and b["model"] == "search"]' \
    "[('working', 'MCP servers · 1 call running')]" "a running call doesn't show on the workshop"
curl -sf $ada/room/campus | field '[(k["tone"], k["opens"][:6]) for k in d["scene"]["couriers"]]' | grep -q "\[('teal', 'tools|')\]" || fail "no tiles on their way to the workshop"
echo '{"v":2,"event":"tool_end","agent":"test-agent","session":"s1","tool":"mcp__search__find","callId":"z","ok":true}' | curl -sf -m 10 $ada/v1/agent-reports --data-binary @- >/dev/null

# The list changed: the server that left is gone.
echo '{"v":2,"event":"mcp_servers","agent":"test-agent","servers":[{"name":"files","command":"npx"}]}' | curl -sf -m 10 $ada/v1/agent-reports --data-binary @- >/dev/null
until_is $ada/tools 'sorted(s["name"] for s in d["servers"])' "['files']" "a server taken out of the agent's settings stays listed"

echo "MCP servers and tool hosts: the agent's list, each server on its machine, the process on the tool host, the Mesh rows, tool time by server here and from another member, the workshops in the Machine Room, and members only: all as expected."
