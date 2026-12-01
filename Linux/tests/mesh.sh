#!/bin/sh
# Checks the mesh with four services side by side, each with its own settings and name, on ports 7761 to 7764:
# finding each other on the network, asking to join and being allowed, being added, members passing the list
# on, reading a member's history, "Not Now", "Ignore" and allowing after all, reading a member through
# another, and being removed.
#
#   Linux/tests/mesh.sh [path to the tokenmeter binary]
set -eu

tokenmeter=$(realpath "${1:-.build/release/tokenmeter}")
work=$(mktemp -d)
pids=
trap 'for pid in $pids; do kill $pid 2>/dev/null || true; done; wait 2>/dev/null; rm -rf "$work" || true' EXIT
fail() {
    echo "FAILED: $1" >&2
    for name in ada bo cy di; do [ -f "$work/$name.log" ] && { echo "--- $name" >&2; tail -5 "$work/$name.log" >&2; }; done
    exit 1
}
field() { python3 -c 'import json, sys; d = json.load(sys.stdin); print(('"$1"'))'; }
address=$(python3 -c 'import socket; s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.connect(("10.255.255.255", 1)); print(s.getsockname()[0])')

serve() { # name port [env...]
    name=$1; port=$2; shift; shift
    mkdir -p "$work/$name"
    env HOME="$work/$name" XDG_DATA_HOME="$work/$name/share" XDG_CONFIG_HOME="$work/$name/config" TOKENMETER_NAME="$name" "$@" \
        "$tokenmeter" serve --port "$port" >"$work/$name.log" 2>&1 &
    pids="$pids $!"
}
ada=http://127.0.0.1:7761; bo=http://127.0.0.1:7762; cy=http://127.0.0.1:7763; di=http://127.0.0.1:7764
# Waits up to a minute for a figure read from a service to be what is expected.
until_is() { # url expression expected what
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do
        got=$(curl -sf -m 5 "$1" | field "$2" 2>/dev/null || true)
        [ "$got" = "$3" ] && return 0
        sleep 2
    done
    fail "$4 (got: $got)"
}
names='sorted(m["name"] for m in d["members"])'
online='sorted(m["name"] for m in d["members"] if m["online"])'

# cy can't reach ada itself, as on another part of the network: it reads ada through bo, further down.
serve ada 7761
serve bo 7762
serve cy 7763 TOKENMETER_MESH_BLOCK="$address:7761,127.0.0.1:7761" TOKENMETER_UPDATES_FOLDER="$work/cy-updates"
serve di 7764
for url in $ada $bo $cy $di; do until_is $url/mesh 'len(d["members"])' 1 "a service didn't start"; done
# None looks for updates by itself (a minute after starting), so a look below is one it was told to do.
for url in $ada $bo $cy $di; do curl -sf -X POST $url/updates -d '{"updateCheck":"off","updateSource":"folder"}' >/dev/null || fail "update settings"; done
curl -sf $ada/mesh | field 'd["name"], d["open"], len(d["id"])' | grep -q "('ada', True, 64)" || fail "ada's own mesh"

# They hear each other's announcements: each lists the three others as found, alone, to add. One that was
# told not to look (as one that keeps to itself) hears nothing and isn't heard.
# Only the four started here are looked at: another Tokenmeter on the same network (the workflow keeps one running
# for its other steps) is found too, and is none of this test's business.
ours='[f for f in d["found"] if f["name"] in ("ada", "bo", "cy", "di")]'
found="sorted(f[\"name\"] for f in $ours)"
until_is $ada/mesh "$found" "['bo', 'cy', 'di']" "ada didn't find the others on the network"
until_is $di/mesh "$found" "['ada', 'bo', 'cy']" "di didn't find the others on the network"
curl -sf $ada/mesh | field "sorted((f[\"address\"], f[\"members\"], f[\"suggest\"]) for f in $ours)" \
    | grep -q "\[('$address:7762', 1, 'add'), ('$address:7763', 1, 'add'), ('$address:7764', 1, 'add')\]" || fail "what ada knows of the machines it found"
curl -sf -X POST $di/settings -d '{"meshDiscovery":false}' | field 'd["meshDiscovery"]' | grep -q False || fail "discovery wasn't switched off"
until_is $di/mesh "$found, d[\"discovery\"]" "([], False)" "di still lists machines with discovery off"
until_is $ada/mesh "$found" "['bo', 'cy']" "di was still listed after it said goodbye"
curl -sf -X POST $di/settings -d '{"meshDiscovery":true}' >/dev/null
until_is $ada/mesh "$found" "['bo', 'cy', 'di']" "di wasn't found again"

# bo asks to join ada's mesh: it waits there until someone allows it. Nothing of ada's is bo's to read yet.
HOME="$work/bo" "$tokenmeter" join "$address:7761" --port 7762 >/dev/null || fail "tokenmeter join"
until_is $ada/mesh '[r["name"] for r in d["requests"]]' "['bo']" "bo's request didn't reach ada"
until_is $bo/mesh '[(a["state"], a["invite"]) for a in d["asking"]]' "[('waiting', False)]" "bo doesn't show it is waiting"
curl -sf $bo/mesh | field "$names" | grep -q "\['bo'\]" || fail "bo counted itself in before it was allowed"
if curl -sf -m 3 "http://$address:7761/shared/history" >/dev/null; then fail "the usage history was readable from outside the mesh"; fi
if curl -sf -m 3 -X POST "http://$address:7761/mesh" -d '{"allow":"bo"}' >/dev/null; then fail "a request was allowed from the network"; fi
if curl -sf -m 3 "http://$address:7761/mesh" >/dev/null; then fail "the mesh was readable from the network"; fi
if curl -sf -m 3 -X POST "http://$address:7761/mesh/sync" -d '{"members":[],"requests":[],"reach":[]}' >/dev/null; then fail "a stranger exchanged lists"; fi

# "Not Now" puts it away and it can be taken back; allowed, both count each other in and read each other.
curl -sf -X POST $ada/mesh -d '{"notNow":"bo"}' | field '[r["name"] for r in d["requests"]], [r["name"] for r in d["later"]]' | grep -q "(\[\], \['bo'\])" || fail "Not Now"
curl -sf -X POST $ada/mesh -d '{"reconsider":"bo"}' | field '[r["name"] for r in d["requests"]]' | grep -q "\['bo'\]" || fail "taking Not Now back"
if curl -sf -X POST $ada/mesh -d '{"allow":"nobody"}' >/dev/null; then fail "a machine that never asked was allowed"; fi
HOME="$work/ada" "$tokenmeter" mesh allow bo --port 7761 >/dev/null || fail "tokenmeter mesh allow"
until_is $bo/mesh "$online" "['ada', 'bo']" "bo didn't join after it was allowed"
until_is $ada/mesh "$online" "['ada', 'bo']" "ada doesn't see bo online"
until_is $ada/mesh "$found" "['cy', 'di']" "a member was still listed as found"
# Alone, di is offered to join a mesh it found; ada, in one, is offered to add.
until_is $di/mesh "sorted((f[\"name\"], f[\"members\"], f[\"suggest\"]) for f in $ours)" "[('ada', 2, 'join'), ('bo', 2, 'join'), ('cy', 1, 'add')]" "di doesn't see the mesh it could join"
curl -sf $bo/mesh | field 'd["asking"]' | grep -q "\[\]" || fail "bo still shows it is asking"
HOME="$work/ada" "$tokenmeter" mesh --port 7761 | grep -q "bo" || fail "tokenmeter mesh doesn't list bo"
# Members read each other's history whatever the sharing switch says; everyone else still can't.
until_is $ada/machines '[(m["mesh"], m["sharesHistory"]) for m in d["machines"]]' "[('member', True)]" "ada doesn't read bo's history as a member"
until_is $bo/machines '[(m["mesh"], m["sharesHistory"]) for m in d["machines"]]' "[('member', True)]" "bo doesn't read ada's history as a member"
if curl -sf -m 3 "http://$address:7762/shared/history" >/dev/null; then fail "a member's history was readable from outside the mesh"; fi

# ada adds cy, which is in no mesh: it joins without anyone there allowing it, and bo hears of it from ada.
# It is added by the name it was found under.
curl -sf -X POST $ada/mesh -d '{"add":"cy"}' >/dev/null || fail "adding cy"
until_is $cy/mesh "$names" "['ada', 'bo', 'cy']" "cy didn't join when it was added"
until_is $bo/mesh "$online" "['ada', 'bo', 'cy']" "bo didn't hear of cy"
until_is $ada/mesh "$online" "['ada', 'bo', 'cy']" "ada doesn't see cy online"
# cy can't reach ada, so it reads it through bo and says so.
until_is $cy/mesh '[(m["online"], m["via"]) for m in d["members"] if m["name"] == "ada"]' "[(True, 'bo')]" "cy doesn't read ada through bo"
until_is $cy/machines 'sorted((m["report"]["host"], m.get("via")) for m in d["machines"] if m["online"])' "[('ada', 'bo'), ('bo', None)]" "cy's list of machines"
# Check Now on cy, whose updates folder holds a later package for another system: the members behind are told to
# look, ada too, which cy reaches only through bo (a relay passes reads on, not a POST; ada used to be left out).
mkdir -p "$work/cy-updates"
: >"$work/cy-updates/tokenmeter-service-99.0.0-macos-arm64.tar.gz"
curl -sf $ada/updates | field 'd["lastCheck"]' | grep -qx '0\(\.0\)\?' || fail "ada had looked for updates before it was told to"
curl -sf -X POST $cy/updates -d '{"check":true}' >/dev/null || fail "Check Now on cy"
until_is $cy/updates 'd["problem"].endswith("Update the Others installs it on them now.")' True "cy's Check Now didn't tell the members behind"
until_is $ada/updates 'd["lastCheck"] > 0' True "ada, reached only through bo, wasn't told to look"
curl -sf $cy/updates | field '[m["problem"] for m in d["members"] if m["name"] == "ada"]' | grep -qx "\['']" || fail "cy says it didn't reach ada"
rm "$work/cy-updates/tokenmeter-service-99.0.0-macos-arm64.tar.gz"
# The Setup page and the Models page read another member: bo straight from ada, cy through bo.
member_id() { curl -sf "$1/mesh" | field "[m[\"id\"] for m in d[\"members\"] if m[\"name\"] == \"$2\"][0]"; }
ada_id=$(member_id $bo ada)
until_is "$bo/setup/map?machine=$ada_id" 'd["machine"], d["remote"], not d["gizmo"].startswith("Asking") and "answering" not in d["gizmo"]' "('ada', True, True)" "bo's Setup page never heard from ada"
until_is "$cy/setup/map?machine=$(member_id $cy ada)" 'd["machine"], d["remote"], not d["gizmo"].startswith("Asking") and "answering" not in d["gizmo"]' "('ada', True, True)" "cy's Setup page never heard from ada through bo"
if curl -sf -m 3 "http://$address:7761/mesh/setup/map" >/dev/null; then fail "a stranger read the Setup page"; fi
if curl -sf -m 3 "http://$address:7761/mesh/models" >/dev/null; then fail "a stranger read the Models page"; fi

# di asks cy. Ignored there, it is in everyone's Ignored list, and bo can allow it after all.
HOME="$work/di" "$tokenmeter" mesh --port 7764 | grep -q "Found on this network" || fail "tokenmeter mesh doesn't list what it found"
HOME="$work/di" "$tokenmeter" join cy --port 7764 >/dev/null || fail "di asking cy by its name"
until_is $cy/mesh '[r["name"] for r in d["requests"]]' "['di']" "di's request didn't reach cy"
until_is $bo/mesh '[r["name"] for r in d["requests"]]' "['di']" "di's request wasn't passed on to bo"
curl -sf -X POST $cy/mesh -d '{"ignore":"di"}' | field '[r["name"] for r in d["ignored"]]' | grep -q "\['di'\]" || fail "Ignore"
until_is $bo/mesh '[r["name"] for r in d["requests"]], [r["name"] for r in d["ignored"]]' "([], ['di'])" "Ignore wasn't passed on to bo"
curl -sf $di/mesh | field "$names" | grep -q "\['di'\]" || fail "an ignored machine counted itself in"
curl -sf -X POST $bo/mesh -d '{"allow":"di"}' >/dev/null || fail "allowing an ignored machine after all"
until_is $di/mesh "$names" "['ada', 'bo', 'cy', 'di']" "di didn't join after it was allowed after all"
until_is $ada/mesh "$online" "['ada', 'bo', 'cy', 'di']" "ada doesn't see all four"

# Removed on ada, di is out everywhere, learns it and counts itself out; the others stay.
curl -sf -X POST $ada/mesh -d '{"remove":"di"}' | field "$names" | grep -q "\['ada', 'bo', 'cy'\]" || fail "removing di"
until_is $cy/mesh "$names" "['ada', 'bo', 'cy']" "cy didn't hear di was removed"
until_is $di/mesh "$names" "['di']" "di didn't learn it was removed"
until_is $ada/machines 'sorted(m["report"]["host"] for m in d["machines"] if m["online"])' "['bo', 'cy']" "ada's list of machines after removing di"
if curl -sf -X POST $ada/mesh -d '{}' >/dev/null; then fail "an empty decision was taken"; fi
echo "The mesh: finding each other, asking, Not Now, allowing, being added, passing the list on, members' history, Ignore and allowing after all, reading through another member, the Setup page of another member, removing: all as expected."
