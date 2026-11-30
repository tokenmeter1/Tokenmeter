#!/bin/sh
# The local server's answers on the wire. A service on port 7797 with nothing to watch (no traffic is made beyond
# this machine's own questions) must: compress an answer for a reader that takes gzip and send it as it is to one
# that doesn't; answer many questions on one connection, also two sent at once, and close it for a reader that
# says so, speaks HTTP/1.0 or stays quiet too long; tell a browser that has the dashboard's script that it has it;
# and go on answering while more connections stand open than it keeps.
#
#   Linux/tests/wire.sh [path to the tokenmeter binary]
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
url=http://127.0.0.1:7797
env HOME="$work/home" XDG_DATA_HOME="$work/home/share" XDG_CONFIG_HOME="$work/home/config" "$tokenmeter" serve --port 7797 >"$work/log" 2>&1 &
pid=$!
for _ in $(seq 1 60); do curl -sf -m 2 -o /dev/null $url/status && break; sleep 0.5; done
curl -sf -m 5 -o /dev/null $url/status || fail "the service didn't start"

# Compressed for a reader that takes it, and the same answer inside.
plain=$(curl -s -m 10 -o "$work/plain" -w '%{size_download}' $url/engines)
packed=$(curl -s -m 10 -H 'Accept-Encoding: gzip' -o "$work/packed" -D "$work/head" -w '%{size_download}' $url/engines)
grep -qi '^content-encoding: gzip' "$work/head" || fail "an answer of $plain bytes wasn't compressed for a reader that takes gzip"
grep -qi '^vary: accept-encoding' "$work/head" || fail "a compressed answer doesn't say it varies by what the reader takes"
[ "$packed" -lt $((plain / 3)) ] || fail "the engines' answer is $packed bytes compressed, of $plain"
python3 -c 'import gzip, json, sys; a = json.load(open(sys.argv[1])); b = json.loads(gzip.decompress(open(sys.argv[2], "rb").read())); assert a == b and len(a["kinds"]) > 10' "$work/plain" "$work/packed" \
    || fail "the compressed answer doesn't hold what the plain one does"
curl -s -m 10 -D "$work/head" -o /dev/null $url/engines
grep -qi '^content-encoding' "$work/head" && fail "a reader that didn't ask for gzip got it"
curl -s -m 10 -H 'Accept-Encoding: gzip' -D "$work/head" -o /dev/null "$url/setup"
small=$(curl -s -m 10 -o /dev/null -w '%{size_download}' "$url/empty")
[ "$small" -gt 0 ] || fail "GET /empty answered nothing"

# The dashboard's script is kept by the browser until the version changes.
curl -s -m 10 -H 'Accept-Encoding: gzip' -D "$work/head" -o "$work/app" $url/view/app.js
tag=$(grep -i '^etag:' "$work/head" | tr -d '\r' | cut -d' ' -f2-)
[ -n "$tag" ] || fail "the dashboard's script has no tag"
grep -qi '^cache-control: no-cache' "$work/head" || fail "the dashboard's script may not be kept: $(grep -i '^cache-control' "$work/head")"
grep -qi '^content-encoding: gzip' "$work/head" || fail "the dashboard's script wasn't compressed"
code=$(curl -s -m 10 -H "If-None-Match: $tag" -o "$work/again" -w '%{http_code}' $url/view/app.js)
[ "$code" = 304 ] && [ ! -s "$work/again" ] || fail "a browser that has the script was sent it again ($code, $(wc -c <"$work/again") bytes)"
[ "$(curl -s -m 10 -H 'If-None-Match: "0.0.1-0"' -o /dev/null -w '%{http_code}' $url/view/app.js)" = 200 ] || fail "a browser with an earlier version's script wasn't sent this one"
curl -s -m 10 -D "$work/head" -o /dev/null $url/status
grep -qi '^cache-control: no-store' "$work/head" || fail "figures may be kept by a browser"

python3 - 7797 <<'PY' || fail "the connection test failed (above)"
import http.client, socket, sys, time
port = int(sys.argv[1])
def check(ok, what):
    if not ok:
        print("FAILED:", what, file=sys.stderr); sys.exit(1)

# Many questions on one connection.
c = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
c.request("GET", "/status"); first = c.sock; r = c.getresponse(); body = r.read()
check(r.status == 200 and r.getheader("Connection", "").lower() == "keep-alive", "an HTTP/1.1 reader isn't told its connection stays open")
for n in range(200):
    c.request("GET", "/status" if n % 2 else "/empty"); r = c.getresponse(); r.read()
    check(r.status == 200 and c.sock is first, "question %d wasn't answered on the same connection" % n)
# A change (refused or not) and a question that isn't there, on the same connection.
c.request("POST", "/storage", body=b'{"remove":"everything"}'); r = c.getresponse(); r.read()
check(r.status == 400 and c.sock is first, "a refused change closed the connection")
c.request("GET", "/no-such-page"); r = c.getresponse(); r.read()
check(r.status == 404 and c.sock is first, "a page that isn't there closed the connection")
c.request("HEAD", "/status"); r = c.getresponse(); r.read()
check(r.status == 200 and int(r.getheader("Content-Length")) > 0, "HEAD wasn't answered with the length")
c.request("GET", "/status"); r = c.getresponse()
check(r.status == 200 and r.read()[:1] == b"{", "the question after a HEAD got the HEAD's body")
c.close()

def raw(text, wait=3.0):
    s = socket.create_connection(("127.0.0.1", port), timeout=wait)
    s.sendall(text.encode())
    return s
def drain(s, until_closed=True, wait=3.0):
    s.settimeout(wait); got = b""
    try:
        while True:
            piece = s.recv(65536)
            if not piece: return got, True
            got += piece
    except socket.timeout:
        return got, False

# Two questions sent at once are both answered, in order.
s = raw("GET /empty HTTP/1.1\r\nHost: x\r\n\r\nGET /status HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n")
got, closed = drain(s)
check(got.count(b"HTTP/1.1 200 OK") == 2 and closed, "two questions sent at once weren't both answered and the connection closed (%d answers, closed %s)" % (got.count(b"HTTP/1.1 200"), closed))
check(got.index(b"Connection: keep-alive") < got.index(b"Connection: close"), "the answers came out of order")
# A reader that says close, and one that speaks HTTP/1.0, get a closed connection.
for text, what in (("GET /status HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n", "says close"), ("GET /status HTTP/1.0\r\n\r\n", "speaks HTTP/1.0")):
    got, closed = drain(raw(text))
    check(b"Connection: close" in got and closed, "a reader that %s kept its connection" % what)
# A question in two pieces, the second a moment later.
s = raw("GET /status HTTP/1.1\r\nHo"); time.sleep(0.5); s.sendall(b"st: x\r\n\r\n")
got, closed = drain(s, wait=1.5)
check(b"HTTP/1.1 200 OK" in got and not closed, "a question that came in two pieces wasn't answered, or its connection was closed")
# ...and the same connection answers again after standing a while.
time.sleep(3); s.sendall(b"GET /empty HTTP/1.1\r\nHost: x\r\n\r\n")
got, closed = drain(s, wait=1.5)
check(b"HTTP/1.1 200 OK" in got and not closed, "a connection that stood 3 s didn't answer the next question")
quiet = s; quiet_since = time.time()

# More open connections than the service keeps: every one is answered, and the service goes on answering.
held = []
for n in range(90):
    h = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
    h.request("GET", "/empty"); r = h.getresponse(); r.read()
    check(r.status == 200, "connection %d wasn't answered" % n)
    held.append((h, r.getheader("Connection", "").lower()))
held_at = time.time()
kept = sum(1 for _, said in held if said == "keep-alive")
check(40 <= kept <= 64, "%d of 90 open connections were kept; at most 64 should be" % kept)
t = time.time()
c = http.client.HTTPConnection("127.0.0.1", port, timeout=10); c.request("GET", "/status", headers={"Connection": "close"}); r = c.getresponse(); r.read()
check(r.status == 200 and time.time() - t < 1, "with 90 connections open, /status took %.1f s" % (time.time() - t))
# A reader that went away without a word leaves nothing behind.
for h, _ in held[::2]:
    if h.sock: h.sock.close()
# A connection that stays quiet is closed by the service.
got, closed = drain(quiet, wait=max(1.0, 26 - (time.time() - quiet_since)))
check(closed and got == b"", "a connection that asked nothing for 25 s was still open")
time.sleep(max(0, held_at + 23 - time.time()))
for h, said in held[1::2]:
    if said != "keep-alive": continue
    try:
        h.request("GET", "/empty"); r = h.getresponse(); r.read()
        check(False, "a connection that asked nothing for 20 s was still answered")
    except (http.client.HTTPException, OSError):
        pass
    break
c = http.client.HTTPConnection("127.0.0.1", port, timeout=10); c.request("GET", "/status"); r = c.getresponse(); r.read()
check(r.status == 200, "the service stopped answering after the open connections were closed")
PY
kill -0 $pid 2>/dev/null || fail "the service ended during the test"
files=$(ls /proc/$pid/fd | wc -l)
[ "$files" -lt 60 ] || fail "the service holds $files open files after the connections were closed"
echo "The wire: the engines' answer $plain bytes plain and $packed compressed, 200 questions on one connection, two at once, a quiet connection closed, the dashboard's script kept by its tag, and $files files open at the end."
