#!/bin/sh
# Checks viewers with two services in one mesh, on ports 7771 and 7772: a code shown on one, a phone pairing with
# it over the network, what a viewer may read (signed, and with a browser's cookie) and what it may not, the
# viewer known on the other member too, wrong codes, and removing it on one member shutting it out of both.
#
#   Linux/tests/viewer.sh [path to the tokenmeter binary]
set -eu

tokenmeter=$(realpath "${1:-.build/release/tokenmeter}")
here=$(dirname "$(realpath "$0")")
work=$(mktemp -d)
pids=
trap 'for pid in $pids; do kill $pid 2>/dev/null || true; done; wait 2>/dev/null; rm -rf "$work" || true' EXIT
fail() {
    echo "FAILED: $1" >&2
    for name in ada bo; do [ -f "$work/$name.log" ] && { echo "--- $name" >&2; tail -5 "$work/$name.log" >&2; }; done
    exit 1
}
field() { python3 -c 'import json, sys; d = json.load(sys.stdin); print(('"$1"'))'; }
address=$(python3 -c 'import socket; s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.connect(("10.255.255.255", 1)); print(s.getsockname()[0])')
viewer() { python3 "$here/viewer_request.py" "$@"; }
code_of() { viewer "$@" | head -1; }

serve() { # name port
    mkdir -p "$work/$1"
    env HOME="$work/$1" XDG_DATA_HOME="$work/$1/share" XDG_CONFIG_HOME="$work/$1/config" TOKENMETER_NAME="$1" \
        "$tokenmeter" serve --port "$2" >"$work/$1.log" 2>&1 &
    pids="$pids $!"
}
ada=http://127.0.0.1:7771; bo=http://127.0.0.1:7772
net_ada=http://$address:7771; net_bo=http://$address:7772
until_is() { # url expression expected what
    for _ in $(seq 30); do
        got=$(curl -sf -m 5 "$1" | field "$2" 2>/dev/null || true)
        [ "$got" = "$3" ] && return 0
        sleep 2
    done
    fail "$4 (got: $got)"
}

serve ada 7771
serve bo 7772
until_is $ada/mesh 'len(d["members"])' 1 "ada didn't start"
until_is $bo/mesh 'len(d["members"])' 1 "bo didn't start"
HOME="$work/ada" "$tokenmeter" mesh add "$address:7772" --port 7771 >/dev/null || fail "tokenmeter mesh add"
until_is $ada/mesh 'sorted(m["name"] for m in d["members"] if m["online"])' "['ada', 'bo']" "bo didn't join ada's mesh"

# No code shown: pairing is refused. Nothing but the shared pages answers the network.
curl -s -o /dev/null -w '%{http_code}' -X POST $net_ada/viewer/pair -d '{"code":"123456","name":"x"}' | grep -q 403 || fail "pairing worked with no code shown"
curl -sf $ada/mesh | field 'd.get("viewers"), d.get("pairing")' | grep -q "(\[\], None)" || fail "a new mesh has viewers or a code"

# Add a Viewer: a code, its link and QR code, shown on this machine only.
answer=$(curl -sf -X POST $ada/mesh -d '{"viewerCode":true}')
code=$(echo "$answer" | field 'd["pairing"]["code"]')
echo "$answer" | field 'len(d["pairing"]["code"]) == 6 and d["pairing"]["link"].endswith("/view/#pair=" + d["pairing"]["code"]) and len(d["pairing"]["qr"]) >= 21' \
    | grep -q True || fail "the pairing code, link or QR code"
HOME="$work/ada" "$tokenmeter" mesh --port 7771 >/dev/null || fail "tokenmeter mesh with a code shown"
curl -s -o /dev/null -w '%{http_code}' -X POST $net_ada/mesh -d '{"viewerCode":true}' | grep -q 403 || fail "a code was made from the network"

# A wrong code is refused; the right one pairs once.
curl -s -o /dev/null -w '%{http_code}' -X POST $net_ada/viewer/pair -d '{"code":"000000","name":"x"}' | grep -q 403 || fail "a wrong code paired"
[ "$code" != "000000" ] || fail "the test's wrong code happened to be right"
paired=$(curl -sf -D "$work/headers" -X POST $net_ada/viewer/pair -d "{\"code\":\"$code\",\"name\":\"Test phone\"}") || fail "pairing with the right code"
id=$(echo "$paired" | field 'd["id"]'); token=$(echo "$paired" | field 'd["token"]')
echo "$paired" | field 'sorted(m["name"] for m in d["members"])' | grep -q "\['ada', 'bo'\]" || fail "the paired viewer wasn't told the mesh's machines"
grep -qi '^set-cookie: tm_viewer=.*HttpOnly; SameSite=Strict' "$work/headers" || fail "no cookie for a browser"
cookie=$(sed -n 's/^[Ss]et-[Cc]ookie: tm_viewer=\([^;]*\);.*/\1/p' "$work/headers" | tr -d '\r')
curl -s -o /dev/null -w '%{http_code}' -X POST $net_ada/viewer/pair -d "{\"code\":\"$code\",\"name\":\"again\"}" | grep -q 403 || fail "a code worked twice"
curl -sf $ada/mesh | field '[v["name"] for v in d["viewers"]], d.get("pairing")' | grep -q "(\['Test phone'\], None)" || fail "ada doesn't list the viewer"

# What a viewer reads, and what it may not.
[ "$(code_of GET $net_ada/monitor "$id" "$token")" = 200 ] || fail "a viewer couldn't read the Monitor"
[ "$(code_of GET "$net_ada/insights" "$id" "$token")" = 200 ] || fail "a viewer couldn't read Insights"
[ "$(code_of GET "$net_ada/room/campus" "$id" "$token")" = 200 ] || fail "a viewer couldn't read the Machine Room"
[ "$(code_of GET "$net_ada/viewer" "$id" "$token")" = 200 ] || fail "a viewer couldn't read who it is"
viewer GET "$net_ada/viewer" "$id" "$token" | tail -n +2 | field 'd["name"]' | grep -q "Test phone" || fail "GET /viewer names the viewer"
viewer GET "$net_ada/mesh" "$id" "$token" | tail -n +2 | field 'd.get("viewers"), d.get("pairing")' | grep -q "(None, None)" || fail "a viewer saw the viewers or a code"
feed=$(code_of GET "$net_ada/feed?p=%2Fmonitor&h=&wait=0" "$id" "$token")
[ "$feed" = 200 ] || [ "$feed" = 204 ] || fail "a viewer's feed of the Monitor ($feed)"
[ "$(code_of GET "$net_ada/lab/workloads" "$id" "$token")" = 200 ] || fail "a viewer couldn't read the workload tests"
now=$(date +%s)
[ "$(code_of GET "$net_ada/room/stretch?from=$((now - 600))&to=$now" "$id" "$token")" = 200 ] || fail "a viewer couldn't read a stretch"
for path in /settings /engines /proxies /agents /mcp-proxies /setup /lab "/feed?p=%2Fsettings&h=&wait=0" "/feed?p=%2Fmonitor&p=%2Fengines&h=&h=&wait=0" /mesh/install; do
    [ "$(code_of GET "$net_ada$path" "$id" "$token")" = 403 ] || fail "a viewer read $path"
done
[ "$(code_of POST $net_ada/settings "$id" "$token" '{"meshDiscovery":false}')" = 403 ] || fail "a viewer changed a setting"
[ "$(code_of POST $net_ada/mesh "$id" "$token" '{"viewerCode":true}')" = 403 ] || fail "a viewer made a pairing code"
[ "$(code_of GET $net_ada/monitor "$id" "wrong-key")" = 403 ] || fail "a wrong key read the Monitor"
curl -s -o /dev/null -w '%{http_code}' $net_ada/monitor | grep -q 403 || fail "the Monitor answered the network without a viewer"

# A browser's cookie reads the same pages; a changed one doesn't.
[ "$(code_of --cookie "$cookie" GET $net_ada/monitor)" = 200 ] || fail "the cookie didn't read the Monitor"
[ "$(code_of --cookie "$cookie" GET $net_ada/settings)" = 403 ] || fail "the cookie read the settings"
[ "$(code_of --cookie "${cookie}0" GET $net_ada/monitor)" = 403 ] || fail "a changed cookie read the Monitor"

# The web dashboard: its files answer anyone (the sign-in form), and its pages read with the cookie.
curl -s -o /dev/null -w '%{http_code} %{redirect_url}' $net_ada/view | grep -q "302 .*/view/$" || fail "/view doesn't lead to /view/"
curl -s -D "$work/web" -o "$work/index.html" $net_ada/view/ || fail "GET /view/"
grep -qi '^content-type: text/html' "$work/web" && grep -qi "^content-security-policy: default-src 'self'" "$work/web" || fail "/view/ type or policy"
grep -q 'src="app.js"' "$work/index.html" || fail "/view/ isn't the dashboard"
curl -s -o /dev/null -w '%{http_code} %{content_type}' $net_ada/view/app.js | grep -q "200 text/javascript" || fail "/view/app.js"
curl -s -o /dev/null -w '%{http_code} %{content_type}' $net_ada/view/style.css | grep -q "200 text/css" || fail "/view/style.css"
for painter in campus inside; do
    curl -s $net_ada/view/$painter.js | grep -q "^var [A-Z][a-z]* = (function" || fail "/view/$painter.js isn't the Machine Room's painter"
done
[ "$(code_of --cookie "$cookie" GET $net_ada/view/app.js)" = 200 ] || fail "the cookie was refused the dashboard's files"
# The home-screen app's files, to anyone, as the other files are.
curl -s -o /dev/null -w '%{http_code} %{content_type}' $net_ada/view/manifest.webmanifest | grep -q "200 application/manifest+json" || fail "/view/manifest.webmanifest"
curl -s $net_ada/view/manifest.webmanifest | field 'd["start_url"], d["display"], len(d["icons"])' | grep -q "('/view/', 'standalone', 3)" || fail "the manifest"
curl -s $net_ada/view/sw.js | grep -q 'addEventListener("fetch"' || fail "/view/sw.js isn't the service worker"
for size in 180 192 512; do
    curl -s -o "$work/icon.png" -w '%{http_code} %{content_type}' $net_ada/view/icons/icon-$size.png | grep -q "200 image/png" || fail "/view/icons/icon-$size.png"
    python3 -c 'import struct, sys; d = open(sys.argv[1], "rb").read(); assert d[:8] == b"\x89PNG\r\n\x1a\n" and struct.unpack(">II", d[16:24]) == (int(sys.argv[2]),) * 2' \
        "$work/icon.png" $size || fail "icon-$size.png isn't $size px"
done
# A request a proxy on this machine passed on (tailscale serve, for HTTPS) is answered as the other machine's.
curl -s -o /dev/null -w '%{http_code}' $ada/settings | grep -q 200 || fail "this machine couldn't read its settings"
for header in "X-Forwarded-For: 100.64.0.9" "Tailscale-User-Login: someone@example.com" "Forwarded: for=100.64.0.9"; do
    curl -s -o /dev/null -w '%{http_code}' -H "$header" $ada/settings | grep -q 403 || fail "a request passed on by a proxy ($header) read the settings"
done
curl -s -o /dev/null -w '%{http_code}' -H "X-Forwarded-For: 100.64.0.9" -X POST $ada/mesh -d '{"viewerCode":true}' | grep -q 403 \
    || fail "a request passed on by a proxy made a pairing code"
curl -s -o /dev/null -w '%{http_code}' $net_ada/viewer | grep -q 403 || fail "GET /viewer answered a browser that isn't paired"
code=$(curl -sf -X POST $ada/mesh -d '{"viewerCode":true}' | field 'd["pairing"]["code"]')
# This browser pairs as one on the tailnet would through `tailscale serve`: over HTTPS, passed on from this machine.
curl -sf -D "$work/headers" -H "X-Forwarded-For: 100.64.0.9" -H "X-Forwarded-Proto: https" -X POST $ada/viewer/pair \
    -d "{\"code\":\"$code\",\"name\":\"Test browser\",\"browser\":true}" \
    | field '"token" in d' | grep -q False || fail "a browser was given the viewer's key"
grep -qi '^set-cookie: tm_viewer=.*SameSite=Strict; Secure' "$work/headers" || fail "the cookie over HTTPS isn't Secure"
browser=$(sed -n 's/^[Ss]et-[Cc]ookie: tm_viewer=\([^;]*\);.*/\1/p' "$work/headers" | tr -d '\r')
bo_id=$(curl -sf $ada/servers | field '[r["id"] for r in d["servers"] if not r.get("local")][0]')
for page in /mesh /servers /status /machines "/server?id=$bo_id&span=minutes" /room/campus /insights "/xray?days=7" /usage "/costs?range=last30Days"; do
    p=$(python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$page")
    got=$(code_of --cookie "$browser" GET "$net_ada/feed?p=$p&h=&wait=0")
    [ "$got" = 200 ] || fail "the dashboard's feed of $page ($got)"
done
viewer --cookie "$browser" GET "$net_ada/feed?p=%2Fservers&h=&wait=0" | tail -n +2 | field 'sorted(r["name"] for r in d["answers"][0]["body"]["servers"])' \
    | grep -q "\['ada', 'bo'\]" || fail "the dashboard's Mesh page doesn't list both machines"
viewer --cookie "$browser" GET "$net_ada/feed?p=%2Fserver%3Fid%3D$bo_id%26span%3Dminutes&h=&wait=0" | tail -n +2 | field 'd["answers"][0]["body"]["name"]' \
    | grep -q "^bo$" || fail "the dashboard couldn't read bo's page through ada"

# The viewer is known on bo too, through the mesh's lists.
for _ in $(seq 30); do [ "$(code_of GET $net_bo/monitor "$id" "$token")" = 200 ] && break; sleep 2; done
[ "$(code_of GET $net_bo/monitor "$id" "$token")" = 200 ] || fail "bo didn't let the viewer in"
[ "$(code_of --cookie "$cookie" GET $net_bo/monitor)" = 200 ] || fail "bo didn't take the cookie"

# The pass: asked of ada, traded on bo for bo's own cookie, so a dashboard whose machine stopped answering moves on.
viewer GET "$net_ada/viewer" "$id" "$token" | tail -n +2 | field '[m["name"] for m in d["members"] if any(b.endswith(":7772") for b in m["dashboards"])]' \
    | grep -q "\['bo'\]" || fail "GET /viewer doesn't give bo's dashboard"
pass=$(viewer --cookie "$browser" GET "$net_ada/viewer/pass" | tail -n +2 | field 'd["pass"]') || fail "the dashboard's pass"
[ -n "$pass" ] || fail "no pass"
[ "$(code_of GET "$net_ada/viewer/pass" "$id" "$token")" = 200 ] || fail "a signed viewer couldn't get a pass"
curl -s -o /dev/null -w '%{http_code}' $net_ada/viewer/pass | grep -q 403 || fail "a pass for a browser that isn't paired"
curl -s -o /dev/null -w '%{http_code}' $ada/viewer/pass | grep -q 403 || fail "a pass for this machine's own browser"
[ "$(code_of --cookie "$pass" GET $net_bo/monitor)" = 403 ] || fail "a pass read the Monitor as a cookie"
curl -sf -D "$work/headers" -H "X-Forwarded-For: 100.64.0.9" -H "X-Forwarded-Proto: https" -X POST $bo/viewer/pass -d "{\"pass\":\"$pass\"}" >/dev/null \
    || fail "bo didn't take ada's pass"
grep -qi '^set-cookie: tm_viewer=.*HttpOnly; SameSite=Strict; Secure' "$work/headers" || fail "no cookie for the pass"
moved=$(sed -n 's/^[Ss]et-[Cc]ookie: tm_viewer=\([^;]*\);.*/\1/p' "$work/headers" | tr -d '\r')
[ "$(code_of --cookie "$moved" GET "$net_bo/feed?p=%2Fservers&h=&wait=0")" = 200 ] || fail "bo's cookie from the pass didn't read the feed"
[ "$(code_of --cookie "$moved" GET $net_bo/settings)" = 403 ] || fail "bo's cookie from the pass read the settings"
curl -s -o /dev/null -w '%{http_code}' -X POST $net_bo/viewer/pass -d "{\"pass\":\"${pass}0\"}" | grep -q 403 || fail "a changed pass was taken"
curl -s -o /dev/null -w '%{http_code}' -X POST $net_bo/viewer/pass -d "{\"pass\":\"$browser\"}" | grep -q 403 || fail "a cookie was taken as a pass"
# The page may ask the other members' dashboards whether they answer, and nothing else.
curl -s -D "$work/web" -o /dev/null $net_ada/view/
grep -i '^content-security-policy:' "$work/web" | grep -q "connect-src 'self' http://[^ ]*:7772" || fail "the page's policy doesn't let it ask bo"
curl -s -D "$work/web" -o /dev/null $net_ada/view/app.js
grep -i '^content-security-policy:' "$work/web" | grep -q "connect-src" && fail "app.js has the page's connect-src"

# Too many wrong codes void the one shown.
code=$(curl -sf -X POST $ada/mesh -d '{"viewerCode":true}' | field 'd["pairing"]["code"]')
wrong=$(python3 -c "print('%06d' % ((int('$code') + 1) % 1000000))")
for _ in 1 2 3 4 5; do curl -s -o /dev/null -X POST $net_ada/viewer/pair -d "{\"code\":\"$wrong\",\"name\":\"x\"}"; done
curl -s -o /dev/null -w '%{http_code}' -X POST $net_ada/viewer/pair -d "{\"code\":\"$code\",\"name\":\"late\"}" | grep -q 403 || fail "a code still worked after five wrong ones"
curl -sf $ada/mesh | field 'd.get("pairing")' | grep -q None || fail "a voided code is still shown"
HOME="$work/ada" "$tokenmeter" mesh viewer --port 7771 | grep -q "^Code:" || fail "tokenmeter mesh viewer"
curl -sf -X POST $ada/mesh -d '{"cancelViewerCode":true}' | field 'd.get("pairing")' | grep -q None || fail "Cancel kept the code"

# Removed on bo, the viewer is shut out of both, and its cookie with it.
HOME="$work/bo" "$tokenmeter" mesh remove-viewer "Test phone" --port 7772 >/dev/null || fail "tokenmeter mesh remove-viewer"
[ "$(code_of GET $net_bo/monitor "$id" "$token")" = 403 ] || fail "bo still let the removed viewer in"
for _ in $(seq 30); do [ "$(code_of GET $net_ada/monitor "$id" "$token")" = 403 ] && break; sleep 2; done
[ "$(code_of GET $net_ada/monitor "$id" "$token")" = 403 ] || fail "ada still let the removed viewer in"
[ "$(code_of --cookie "$cookie" GET $net_ada/monitor)" = 403 ] || fail "the removed viewer's cookie still worked"
curl -sf $ada/mesh | field '[v["name"] for v in d["viewers"]]' | grep -q "\['Test browser'\]" || fail "ada still lists the removed viewer"
# Removing the browser's viewer voids its pass on every member.
HOME="$work/ada" "$tokenmeter" mesh remove-viewer "Test browser" --port 7771 >/dev/null || fail "tokenmeter mesh remove-viewer (browser)"
for _ in $(seq 30); do [ "$(curl -s -o /dev/null -w '%{http_code}' -X POST $net_bo/viewer/pass -d "{\"pass\":\"$pass\"}")" = 403 ] && break; sleep 2; done
curl -s -o /dev/null -w '%{http_code}' -X POST $net_bo/viewer/pass -d "{\"pass\":\"$pass\"}" | grep -q 403 || fail "a removed viewer's pass still worked"

echo "viewers: all checks passed"
