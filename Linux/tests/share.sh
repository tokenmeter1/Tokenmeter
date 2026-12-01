#!/bin/sh
# Share cards, end to end: a service watching a stand-in llama.cpp server answers a card for the machine, the
# server, the Machine Room and the speed, and none of them holds the machine's name, an address, a port or a
# folder. Ticked boxes and unticked ones change the card; a viewer can't tick machine names.
#
#   Linux/tests/share.sh [path to the tokenmeter binary]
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
    for _ in $(seq 1 40); do
        got=$(curl -sf -m 5 "$1" | field "$2" 2>/dev/null || true)
        [ "$got" = "$3" ] && return 0
        sleep 2
    done
    fail "$4 (got: $got)"
}
# Nothing private in a card's whole answer: the machine's name, the folder, an address or a port.
clean() { # url what
    body=$(curl -sf -m 10 "$1") || fail "$2: no answer"
    echo "$body" | field 'd["card"]["leaks"]' | grep -qx '\[\]' || fail "$2: the card found its own leaks: $(echo "$body" | field 'd["card"]["leaks"]')"
    for word in sharebox "$work" 127.0.0.1 localhost 18091; do
        if echo "$body" | grep -qi -- "$word"; then fail "$2 holds $word"; fi
    done
}

python3 "$here/fake_llama.py" 18091 quiet &
pids="$pids $!"
mkdir -p "$work/home"
env HOME="$work/home" XDG_DATA_HOME="$work/home/share" XDG_CONFIG_HOME="$work/home/config" TOKENMETER_NAME=sharebox \
    "$tokenmeter" serve --port 7798 >"$work/service.log" 2>&1 &
pids="$pids $!"
until_is $url/mesh 'len(d["members"])' 1 "the service didn't start"
curl -sf -m 10 -X POST $url/engines -d '{"kind":"llamacpp","name":"Stand-in","port":18091}' >/dev/null || fail "the stand-in wasn't added"
until_is $url/status '[s["status"] for s in d["servers"]]' "['online']" "the stand-in isn't online"
server=$(curl -sf $url/status | field 'd["servers"][0]["id"]')

# Each kind answers, with nothing private in it.
clean "$url/share/card?kind=machine" "machine card"
clean "$url/share/card?kind=server&server=$server" "server card"
clean "$url/share/card?kind=room" "room card"
clean "$url/share/card?kind=speed&range=all" "speed card"
clean "$url/share/card?kind=usage&range=all" "usage card"
clean "$url/share/card?kind=cloud&range=last7Days" "cloud card"
clean "$url/share/card?kind=gizmo" "gizmo card"
clean "$url/share/card?kind=week" "week card"
clean "$url/share/card?kind=topology" "topology card"
clean "$url/share/card?kind=performance" "performance card"
curl -sf "$url/battery" | field 'isinstance(d["sessions"], list) and d["open"] in (True, False)' | grep -qx True || fail "/battery"
curl -sf "$url/lab" | field 'all("recipe" not in r or r["recipe"] in (None, "standard-v1") for r in d["runs"])' | grep -qx True || fail "/lab recipes"
# The Doctor, the Machine Cup, On Battery and Standard Run answer a card when there is something to show, and say so plainly when not.
for kind in doctor cup battery standard; do
    code=$(curl -s -o "$work/$kind.json" -w '%{http_code}' "$url/share/card?kind=$kind")
    case $code in
        200) clean "$url/share/card?kind=$kind" "$kind card" ;;
        404) grep -qi -e "found nothing" -e "no machine cup" -e "no time on battery" -e "no standard run" "$work/$kind.json" \
                 || fail "the $kind card's 404 doesn't say why" ;;
        *) fail "the $kind card answered $code" ;;
    esac
done
curl -sf "$url/share/card?kind=topology" | field '"nodes" in d["card"]["topology"]' | grep -qx True || fail "the topology card's map"
curl -sf "$url/share/card?kind=performance" | field 'all(p["id"].startswith("panel") for p in d["card"]["panels"])' | grep -qx True \
    || fail "the performance card's panels"
curl -sf "$url/share/card?kind=gizmo" | field '"stage" in d["gizmo"] and len(d["gizmo"]) == 3' | grep -qx True || fail "the gizmo card's figure"
curl -sf "$url/share/card?kind=room" | field '"plots" in d["scene"] and "couriers" not in d["scene"]' | grep -qx True \
    || fail "the room card's scene"
curl -sf "$url/share/card?kind=server&server=$server" | field 'd["card"]["chips"][0].startswith("llama.cpp")' | grep -qx True \
    || fail "the server card's engine"
# Another machine's server is asked for by that machine's address; one not connected says so.
code=$(curl -s -o "$work/remote.txt" -w '%{http_code}' "$url/share/card?kind=server&server=$server&machine=192.168.77.7:7733")
[ "$code" = 404 ] && grep -q "No report from that machine" "$work/remote.txt" || fail "a server card from a machine not connected"
curl -sf "$url/share/card?kind=server&server=$server&machine=here" | field 'd["card"]["chips"][0].startswith("llama.cpp")' | grep -qx True \
    || fail "the server card asked as here"

# Boxes: the date and the model name left out, a size picked.
curl -sf "$url/share/card?kind=server&server=$server&off=date,modelNames&size=square" \
    | field '(d["card"].get("date"), d["card"]["width"], d["card"]["subject"].startswith("a "))' | grep -qx "(None, 1080, True)" \
    || fail "unticked date and model name, square size"
# The machine's own name only when ticked, and then it isn't a leak.
curl -sf "$url/share/card?kind=machine" | field 'd["card"]["subject"]' | grep -qv sharebox || fail "machine name shown unticked"
curl -sf "$url/share/card?kind=machine&on=machineNames" | field '(d["card"]["subject"], d["card"]["leaks"])' \
    | grep -q "sharebox', \[\]" || fail "machine name when ticked"
# The web viewer's sheet draws with the same painter as the Linux app.
curl -sf "$url/view/share.js" | grep -q "function paint" || fail "the web viewer's card painter"
curl -sf "$url/view/share.js" | grep -q "function page" || fail "the web viewer's card page"
curl -sf "$url/view/share.js" | grep -q "function shrink" || fail "the web viewer's card fitting"
curl -sf "$url/view/" | grep -q 'src="share.js"' || fail "the web viewer loads the card painter"
curl -sf "$url/view/loop.js" | grep -q "function gif" || fail "the web viewer's loop maker"
curl -sf "$url/view/" | grep -q 'src="loop.js"' || fail "the web viewer loads the loop maker"
# A friend's card: its PNG's start sent back, set beside this machine's own, kept, listed and removed.
curl -sf "$url/share/card?kind=machine" | python3 -c '
import base64, json, struct, sys, zlib
card = json.dumps(json.load(sys.stdin)["card"]).encode()
png = bytes.fromhex("89504e470d0a1a0a")
def chunk(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
png += chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 6, 0, 0, 0)) + chunk(b"tEXt", b"tokenmeter-share\0" + card)
png += chunk(b"IDAT", zlib.compress(b"\0\0\0\0\0")) + chunk(b"IEND", b"")
print(json.dumps({"data": base64.b64encode(png).decode()}))' >"$work/friend.json"
curl -sf -X POST "$url/share/compare" -d @"$work/friend.json" | field '(d["comparison"]["kind"], len(d["comparison"]["rows"]) > 0, "Not verified" in d["comparison"]["notVerified"])' \
    | grep -qx "('machine', True, True)" || fail "a friend's card beside this machine's"
python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); d["keep"] = True; print(json.dumps(d))' "$work/friend.json" >"$work/keep.json"
kept=$(curl -sf -X POST "$url/share/compare" -d @"$work/keep.json" | field 'd["kept"]') || fail "keeping a card"
curl -sf "$url/share/friends" | field '[c["id"] for c in d["cards"]]' | grep -q "$kept" || fail "the kept card listed"
curl -sf "$url/share/friends?id=$kept" | field 'd["comparison"]["kind"]' | grep -qx machine || fail "a kept card compared again"
curl -sf -X DELETE "$url/share/friends?id=$kept" >/dev/null || fail "removing a kept card"
curl -sf "$url/share/friends" | field 'len(d["cards"])' | grep -qx 0 || fail "the kept card removed"
curl -s -o "$work/nocard.txt" -w '%{http_code}' -X POST "$url/share/compare" -d '{"data":"aGVsbG8="}' | grep -q 422 || fail "a file with no card"
grep -q "no Tokenmeter card" "$work/nocard.txt" || fail "why a file has no card"
# An unknown kind is refused.
curl -s -o /dev/null -w '%{http_code}' "$url/share/card?kind=selfie" | grep -q 400 || fail "an unknown kind"
echo "share cards: ok"
