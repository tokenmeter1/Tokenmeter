#!/bin/sh
# Checks the MCP Proxy with one service on port 7793 and a stand-in MCP server on port 18941: an HTTP server
# that answers a tool call as JSON or as an event stream, and the same as a local command for `mcp-wrap`. An
# agent's handshake and tool calls go through the proxy untouched, each call is timed and reported under the
# client's name, the server gets its place, and nothing of a call's arguments or result is kept.
#
#   Linux/tests/mcp-proxy.sh [path to the tokenmeter binary]
set -eu

tokenmeter=$(realpath "${1:-.build/release/tokenmeter}")
work=$(mktemp -d)
pids=
trap 'for pid in $pids; do kill $pid 2>/dev/null || true; done; wait 2>/dev/null; rm -rf "${work:?}" || true' EXIT
fail() {
    echo "FAILED: $1" >&2
    [ -f "$work/service.log" ] && tail -5 "$work/service.log" >&2
    curl -s -m 3 "$tm/mcp-proxies" >&2 || true; echo >&2
    exit 1
}
field() { python3 -c 'import json, sys; d = json.load(sys.stdin); print(('"$1"'))'; }
tm=http://127.0.0.1:7793
until_is() { # url expression expected what
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
        got=$(curl -sf -m 5 "$1" | field "$2" 2>/dev/null || true)
        [ "$got" = "$3" ] && return 0
        sleep 1
    done
    fail "$4 (got: $got)"
}

# The stand-in server. Over HTTP: POST /mcp answers a JSON-RPC message, tools/call "stream" as an event stream
# after a notification, "fail" with a tool error, anything else as JSON after 0.3 s. As a command: the same on
# standard input and output, a message a line.
cat > "$work/server.py" <<'PY'
import json, sys, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

def answer(message):
    method, params = message.get("method"), message.get("params") or {}
    if "id" not in message: return None
    if method == "initialize":
        return {"jsonrpc": "2.0", "id": message["id"], "result": {"protocolVersion": "2025-06-18", "serverInfo": {"name": "stand-in"}, "capabilities": {"tools": {}}}}
    if method == "tools/call":
        time.sleep(0.3)
        failed = params.get("name") == "fail"
        return {"jsonrpc": "2.0", "id": message["id"], "result": {"isError": failed, "content": [{"type": "text", "text": "RESULT-TEXT " + json.dumps(params.get("arguments"))}]}}
    return {"jsonrpc": "2.0", "id": message["id"], "result": {"tools": []}}

class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *args): pass
    def do_GET(self):
        body = b'{"seen-path": "' + self.path.encode() + b'", "auth": "' + self.headers.get("Authorization", "").encode() + b'"}'
        self.send_response(200); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def do_POST(self):
        message = json.loads(self.rfile.read(int(self.headers.get("Content-Length", "0"))))
        reply = answer(message)
        if reply is None:
            self.send_response(202); self.send_header("Content-Length", "0"); self.end_headers(); return
        if message.get("method") == "tools/call" and message["params"].get("name") == "stream":
            self.send_response(200); self.send_header("Content-Type", "text/event-stream"); self.send_header("Mcp-Session-Id", "sess-1"); self.send_header("Connection", "close"); self.end_headers()
            self.wfile.write(b'event: message\ndata: {"jsonrpc":"2.0","method":"notifications/progress","params":{}}\n\n'); self.wfile.flush()
            time.sleep(0.2)
            self.wfile.write(b"event: message\ndata: " + json.dumps(reply).encode() + b"\n\n"); self.wfile.flush()
            self.close_connection = True
            return
        body = json.dumps(reply).encode()
        self.send_response(200); self.send_header("Content-Type", "application/json"); self.send_header("Mcp-Session-Id", "sess-1"); self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

if len(sys.argv) > 1 and sys.argv[1] == "stdio":
    for line in sys.stdin:
        reply = answer(json.loads(line))
        if reply is not None:
            sys.stdout.write(json.dumps(reply) + "\n"); sys.stdout.flush()
else:
    ThreadingHTTPServer(("127.0.0.1", 18941), Handler).serve_forever()
PY
python3 "$work/server.py" >/dev/null 2>&1 &
pids="$pids $!"

mkdir -p "$work/home" "$work/agents/.copilot"
# An agent's settings file, with a comment-free server by URL (with a query and a header) and one by command.
cat > "$work/agents/.copilot/mcp-config.json" <<'JSON'
{
  "mcpServers": {
    "docs":  { "type": "http", "url": "http://127.0.0.1:18941/mcp?key=QUERY-KEY", "headers": { "Authorization": "Bearer TOKEN-2" } },
    "notes": { "command": "python3", "args": ["SERVER", "stdio"] }
  },
  "theme": "dark"
}
JSON
sed -i "s|SERVER|$work/server.py|" "$work/agents/.copilot/mcp-config.json"
cp "$work/agents/.copilot/mcp-config.json" "$work/before.json"
env HOME="$work/home" TOKENMETER_AGENT_HOME="$work/agents" XDG_DATA_HOME="$work/home/share" XDG_CONFIG_HOME="$work/home/config" TOKENMETER_NAME=ada \
    "$tokenmeter" serve --port 7793 >"$work/service.log" 2>&1 &
pids="$pids $!"
until_is $tm/mcp-proxies 'len(d["proxies"])' 0 "the service didn't start"

# Putting a proxy in front of the server: a free port is chosen, and what is wrong is said.
post() { curl -s -m 10 -X POST "$tm$1" -H 'Content-Type: application/json' -d "$2"; }
post /mcp-proxies '{"name":"search","url":"ftp://127.0.0.1:18941/mcp"}' | grep -q "written as its URL" || fail "a URL that is neither http nor https was taken"
post /mcp-proxies '{"name":"search","url":"http://127.0.0.1:18941/mcp"}' | field '[(p["name"], p["target"], p["clientURL"], p["calls"]) for p in d["proxies"]]' \
    | grep -q "\[('search', 'http://127.0.0.1:18941/mcp', 'http://127.0.0.1:9100/mcp', 0)\]" || fail "the proxy wasn't added on the first free port"
post /mcp-proxies '{"name":"search","url":"http://127.0.0.1:18941/other"}' | grep -q "search already has an MCP Proxy" || fail "a second proxy for the same server was taken"
via=http://127.0.0.1:9100
rpc() { curl -sf -m 10 -X POST "$via/mcp" -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' -H 'Mcp-Session-Id: sess-1' -d "$1"; }

# Everything passes through untouched: the path, the headers, the handshake, a notification's empty answer.
curl -sf -m 5 "$via/.well-known/oauth-protected-resource?x=1" -H 'Authorization: Bearer TOKEN-1' | grep -q '"seen-path": "/.well-known/oauth-protected-resource?x=1", "auth": "Bearer TOKEN-1"' || fail "a path or a header was changed on the way"
curl -sf -m 10 -X POST "$via/mcp" -H 'Content-Type: application/json' -d '{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"clientInfo":{"name":"Test Agent","version":"1"}}}' \
    | grep -q '"serverInfo": {"name": "stand-in"}' || fail "the handshake didn't come back"
[ "$(curl -s -m 10 -o /dev/null -w '%{http_code}' -X POST "$via/mcp" -H 'Content-Type: application/json' -d '{"jsonrpc":"2.0","method":"notifications/initialized"}')" = 202 ] || fail "a notification's answer was changed"

# Three calls: one answered as JSON, one as an event stream, one that fails.
rpc '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"find","arguments":{"q":"SECRET-ARG"}}}' | grep -q "RESULT-TEXT" || fail "a call's result didn't come back"
rpc '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"stream","arguments":{}}}' | grep -q '^data: {"jsonrpc": "2.0", "id": 2' || fail "a streamed result didn't come back as a stream"
rpc '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"fail","arguments":{}}}' | grep -q '"isError": true' || fail "a failed call's answer didn't come back"
rpc '{"jsonrpc":"2.0","id":4,"method":"tools/list"}' >/dev/null || fail "listing tools"

until_is $tm/mcp-proxies '[(p["calls"], p["failed"], p["client"], p["seconds"] > 0.8, p["seconds"] < 5) for p in d["proxies"]]' \
    "[(3, 1, 'Test Agent', True, True)]" "the proxy didn't time the three calls under the client's name"
# The server has its place (this machine, by the address the proxy passes on to) and the agent its name.
until_is $tm/tools '[(s["name"], s["kind"], s["port"], s["agents"]) for s in d["servers"]]' "[('search', 'here', 18941, ['test-agent'])]" "the server the proxy stands in front of isn't listed"
# The Machine Room's workshop has the calls.
until_is $tm/room/campus '[r["text"][:7] for w in d["drawers"] if w["kind"] == "tools" for s in w["sections"] if s["id"] == "time" for r in s["rows"]]' "['3 calls']" "the calls aren't in the Machine Room"
# The campus's Wire side has them as teal parcels as big as their answers; the Work side has no parcels.
until_is $tm/room/campus '[sum(len(c["sizes"]) for c in d["wire"]["couriers"] if c.get("sizes")) > 0, any(c.get("sizes") for c in d["scene"]["couriers"])]' "[True, False]" "the calls aren't parcels on the campus's Wire side"
# Nothing of the calls themselves is kept anywhere.
! grep -rqs "SECRET-ARG\|RESULT-TEXT\|TOKEN-1" "$work/home" || fail "an argument, a result or a key was written down"
# Each call is kept as one row with its JSON-RPC id, so a second proxy's row of it is known as the same call; and
# when the answer began and how long it took to come in, and the round trip (0: the server is on this machine).
# (Since 0.9.0 the rows are in the database; before, they were lines of agent-replies.jsonl.)
sleep 1
python3 - "$(find "$work/home" -name tokenmeter.db | head -1)" <<'PY' || fail "the calls aren't kept as the database should hold them"
import sqlite3, sys
db = sqlite3.connect("file:" + sys.argv[1] + "?mode=ro", uri=True)
def rows(rpc): return db.execute("SELECT ev, fm, rt, bk FROM replies WHERE rp = ?", (rpc,)).fetchall()
one, two = rows("n:1"), rows("n:2")
if not any(row[0] == "tool_call" for row in one): sys.exit("a call wasn't kept as one row with its JSON-RPC id")
if not any(row[1] is not None and row[2] == 0 for row in two): sys.exit("the streamed call has no first byte or round trip")
if not any(row[3] is not None for row in one): sys.exit("the call has no time for its answer coming in")
PY

# A local command, wrapped: the conversation is untouched, and the call is reported like an agent's reporter does.
out=$(printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"pipe-agent"}}}' \
    '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"grep","arguments":{"q":"SECRET-ARG"}}}' \
    | env HOME="$work/home" "$tokenmeter" mcp-wrap --name files -- python3 "$work/server.py" stdio) || fail "the wrapped command failed"
[ "$(echo "$out" | wc -l)" = 2 ] && echo "$out" | tail -1 | grep -q '"id": 2.*RESULT-TEXT' || fail "the wrapped command's answers didn't come through: $out"
grep -q '"event":"tool_call".*"tool":"mcp__files__grep".*"via":"mcp-wrap"' "$work/home/.tokenmeter/reports/mcp-wrap.jsonl" || fail "the wrapper didn't report the call"
grep -q '"backMs":.*"firstMs":.*"rttMs":0' "$work/home/.tokenmeter/reports/mcp-wrap.jsonl" || fail "the wrapper's call has no first byte, or a round trip on a pipe"
! grep -q "SECRET-ARG\|RESULT-TEXT" "$work/home/.tokenmeter/reports/mcp-wrap.jsonl" || fail "the wrapper wrote down an argument or a result"
env HOME="$work/home" "$tokenmeter" mcp-wrap --name files -- sh -c 'exit 7' </dev/null >/dev/null 2>&1 && fail "a command's failure wasn't passed on" || [ $? = 7 ] || fail "a command's exit code wasn't passed on"
"$tokenmeter" mcp-wrap -- python3 2>&1 | grep -q "usage: tokenmeter mcp-wrap" || fail "no usage without a name"
# The service reads that folder as it reads the reporters' files; here its lines are handed over.
curl -sf -m 10 $tm/v1/agent-reports --data-binary @"$work/home/.tokenmeter/reports/mcp-wrap.jsonl" >/dev/null || fail "the service didn't take the wrapper's report"
until_is $tm/tools 'sorted((s["name"], s["kind"], s["agents"]) for s in d["servers"])' "[('files', 'here', ['pipe-agent']), ('search', 'here', ['test-agent'])]" "the wrapped server isn't listed with its agent"

# Putting a server of an agent's settings behind the MCP Proxy: only that server's address changes, the file as
# it was is kept, and the agent's calls then go through.
settings="$work/agents/.copilot/mcp-config.json"
curl -sf $tm/mcp-proxies/settings | field 'sorted((s["title"], s["name"], s["kind"], s["shown"], s["proxied"]) for s in d["servers"])' \
    | grep -q "\[('Copilot CLI', 'docs', 'url', 'http://127.0.0.1:18941/mcp', False), ('Copilot CLI', 'notes', 'command', 'python3', False)\]" || fail "the agent's settings weren't read"
post /mcp-proxies/rewire '{"file":"~/.copilot/mcp-config.json","server":"docs","on":true}' | field '[(s["name"], s["shown"], s["proxied"], s["action"]) for s in d["servers"] if s["name"] == "docs"]' \
    | grep -q "\[('docs', 'http://127.0.0.1:9101/mcp', True, 'Undo')\]" || fail "the server wasn't put behind the MCP Proxy"
python3 - "$settings" "$work/before.json" <<'PY' || fail "more than the server's address changed in the settings file"
import json, sys
now, before = json.load(open(sys.argv[1])), json.load(open(sys.argv[2]))
assert now["mcpServers"]["docs"]["url"] == "http://127.0.0.1:9101/mcp?key=QUERY-KEY", now
before["mcpServers"]["docs"]["url"] = now["mcpServers"]["docs"]["url"]
assert now == before
PY
cmp -s "$settings.tokenmeter-backup" "$work/before.json" || fail "the settings file as it was wasn't kept"
curl -sf $tm/mcp-proxies | field '[(p["name"], p["target"]) for p in d["proxies"]]' | grep -q "('docs', 'http://127.0.0.1:18941/mcp')" || fail "no MCP Proxy was made for the server, or its query was kept"
# The agent's own address, query and header go on to the server.
curl -sf -m 5 "http://127.0.0.1:9101/mcp?key=QUERY-KEY" -H 'Authorization: Bearer TOKEN-2' | grep -q '"seen-path": "/mcp?key=QUERY-KEY", "auth": "Bearer TOKEN-2"' || fail "the agent's query or header didn't reach the server"
# A command is wrapped, and still answers.
post /mcp-proxies/rewire '{"file":"~/.copilot/mcp-config.json","server":"notes","on":true}' | field '[(s["name"], s["kind"], s["shown"], s["proxied"]) for s in d["servers"] if s["name"] == "notes"]' \
    | grep -q "\[('notes', 'command', 'python3', True)\]" || fail "the command wasn't wrapped"
out=$(python3 - "$settings" <<'PY'
import json, subprocess, sys
spec = json.load(open(sys.argv[1]))["mcpServers"]["notes"]
assert "mcp-wrap" in spec["args"] and "notes" in spec["args"], spec
run = subprocess.run([spec["command"]] + spec["args"], input='{"jsonrpc":"2.0","id":1,"method":"tools/list"}\n', capture_output=True, text=True, timeout=20)
print(run.stdout.strip())
PY
) || fail "the wrapped command of the settings file didn't run"
echo "$out" | grep -q '"id": 1' || fail "the wrapped command of the settings file didn't answer: $out"
# Undo puts both back exactly, and the proxy made for the server goes.
post /mcp-proxies/rewire '{"file":"~/.copilot/mcp-config.json","server":"docs","on":false}' >/dev/null
post /mcp-proxies/rewire '{"file":"~/.copilot/mcp-config.json","server":"notes","on":false}' | field '[s["proxied"] for s in d["servers"]]' | grep -q "\[False, False\]" || fail "Undo didn't take the servers out again"
cmp -s "$settings" "$work/before.json" || fail "Undo didn't leave the settings file as it was"
curl -sf $tm/mcp-proxies | field '[p["name"] for p in d["proxies"]]' | grep -q "\['search'\]" || fail "the server's MCP Proxy stayed after Undo"
post /mcp-proxies/rewire '{"file":"~/.ssh/config","server":"docs","on":true}' | grep -q "doesn't change that file" || fail "a file that isn't an agent's settings was taken"
! grep -rqs "QUERY-KEY\|TOKEN-2" "$work/home" || fail "a key of the settings file was written down"

# Taking the proxy away closes its port.
id=$(curl -sf $tm/mcp-proxies | field 'd["proxies"][0]["id"]')
curl -sf -m 5 -X DELETE "$tm/mcp-proxies?id=$id" | field 'len(d["proxies"])' | grep -q "^0$" || fail "the proxy wasn't removed"
sleep 1
curl -s -m 3 "$via/mcp" >/dev/null 2>&1 && fail "a removed proxy still answers" || true

echo "The MCP Proxy: passing an MCP server's conversation on untouched, timing calls answered as JSON and as a stream, the client's name, the server's place, the Machine Room, a wrapped local command, an agent's settings rewritten and put back, and nothing of a call kept: all as expected."
