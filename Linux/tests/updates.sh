#!/bin/sh
# Checks updates through the mesh with three services side by side on ports 7771 to 7773, each running its own
# copy of an older service, and a service package of a later one in the first machine's updates folder: the
# mesh's update settings reaching every machine, finding the later version in the folder, at a member and
# through another member, fetching it, installing it on every machine, a package that isn't what it says, and
# going back.
#
#   Linux/tests/updates.sh <older tokenmeter binary> <later tokenmeter binary>
#
# The two are builds of different versions (the later one with a later `releaseVersion` in App/StatusJSON.swift).
set -eu

[ $# -eq 2 ] || { echo "usage: Linux/tests/updates.sh <older tokenmeter binary> <later tokenmeter binary>" >&2; exit 2; }
older=$(realpath "$1")
later=$(realpath "$2")
project=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d)
pids=
trap 'for pid in $pids; do kill $pid 2>/dev/null || true; done; wait 2>/dev/null; rm -rf "${work:?}" || true' EXIT
fail() {
    echo "FAILED: $1" >&2
    for name in ada bo cy; do [ -f "$work/$name.log" ] && { echo "--- $name" >&2; tail -5 "$work/$name.log" >&2; }; done
    for port in 7771 7772 7773; do curl -s -m 3 "http://127.0.0.1:$port/updates" >&2 || true; echo >&2; done
    exit 1
}
field() { python3 -c 'import json, sys; d = json.load(sys.stdin); print(('"$1"'))'; }
address=$(python3 -c 'import socket; s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.connect(("10.255.255.255", 1)); print(s.getsockname()[0])')
old=$("$older" version | cut -d' ' -f2)
new=$("$later" version | cut -d' ' -f2)
platform=$("$later" version | sed 's/.*(\(.*\))/\1/')
[ "$old" != "$new" ] || fail "both binaries are version $old"

serve() { # name port [env...]: each machine runs its own copy of the program, which an update replaces
    name=$1; port=$2; shift; shift
    mkdir -p "$work/$name/bin"
    cp "$older" "$work/$name/bin/tokenmeter"
    env HOME="$work/$name" XDG_DATA_HOME="$work/$name/share" XDG_CONFIG_HOME="$work/$name/config" TOKENMETER_NAME="$name" \
        TOKENMETER_RELEASES_URL="http://127.0.0.1:9/none" TOKENMETER_UPDATES_FOLDER="$work/$name/.tokenmeter/updates" "$@" \
        "$work/$name/bin/tokenmeter" serve --port "$port" >"$work/$name.log" 2>&1 &
    pids="$pids $!"
}
ada=http://127.0.0.1:7771; bo=http://127.0.0.1:7772; cy=http://127.0.0.1:7773
until_is() { # url expression expected what
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40 41 42 43 44 45; do
        got=$(curl -sf -m 5 "$1" | field "$2" 2>/dev/null || true)
        [ "$got" = "$3" ] && return 0
        sleep 2
    done
    fail "$4 (got: $got)"
}
post() { curl -sf -m 10 -X POST "$1" -H 'Content-Type: application/json' -d "$2"; }

# ada and cy can't reach each other, as on two parts of a network: bo is between them.
serve ada 7771 TOKENMETER_MESH_BLOCK="$address:7773,127.0.0.1:7773"
serve bo 7772
serve cy 7773 TOKENMETER_MESH_BLOCK="$address:7771,127.0.0.1:7771"
for url in $ada $bo $cy; do until_is $url/updates 'd["version"], d["state"]' "('$old', 'current')" "a service didn't start"; done
post $ada/mesh '{"add":"127.0.0.1:7772"}' >/dev/null || fail "ada couldn't add bo"
post $bo/mesh '{"add":"127.0.0.1:7773"}' >/dev/null || fail "bo couldn't add cy"
names='sorted(m["name"] for m in d["members"])'
for url in $ada $bo $cy; do until_is $url/mesh "$names" "['ada', 'bo', 'cy']" "the three didn't become one mesh"; done

# The settings are the mesh's: changed on ada, they reach bo and, through bo, cy.
curl -sf $cy/updates | field 'd["check"], d["source"], d["action"]' | grep -q "('daily', 'both', 'download')" || fail "the settings a machine starts with"
post $ada/updates '{"updateAction":"tell"}' | field 'd["action"]' | grep -q tell || fail "ada didn't take the setting"
post $ada/updates '{"updateCheck":"twoDays"}' >/dev/null
until_is $bo/updates 'd["action"], d["check"]' "('tell', 'twoDays')" "the settings didn't reach bo"
until_is $cy/updates 'd["action"], d["check"]' "('tell', 'twoDays')" "the settings didn't reach cy"
post $ada/updates '{"updateCheck":"weekly"}' >/dev/null 2>&1 && fail "a setting that doesn't exist was taken"
curl -s -m 5 -X POST "http://$address:7771/updates" -d '{"check":true}' | grep -q "this machine only" || fail "another machine could ask ada to update"
curl -s -m 5 "http://$address:7771/mesh/update?platform=$platform" | grep -q "Members of this mesh only" || fail "a machine outside the mesh could ask for packages"

# The later version, as a service package in ada's updates folder.
mkdir -p "$work/ada/.tokenmeter/updates" "$work/pack"
(cd "$work/pack" && mkdir -p scripts Linux && cp "$project/scripts/package-service.sh" scripts/ && cp "$project/LICENSE" . \
    && cp "$project/Linux/install.sh" "$project/Linux/tokenmeter.service" Linux/ \
    && TOKENMETER_BINARY="$later" APP_VERSION="$new" sh scripts/package-service.sh >/dev/null) || fail "the package couldn't be built"
package="tokenmeter-service-$new-$platform.tar.gz"
cp "$work/pack/dist/$package" "$work/ada/.tokenmeter/updates/"

# ada finds it in its folder; bo at ada; cy at ada through bo, and fetches it that way.
post $ada/updates '{"check":true}' >/dev/null
until_is $ada/updates 'd["state"], d["available"], d["from"]' "('downloaded', '$new', 'the updates folder')" "ada didn't find the package in its folder"
post $bo/updates '{"check":true}' >/dev/null
until_is $bo/updates 'd["state"], d["available"], d["from"]' "('available', '$new', 'ada')" "bo didn't find the later version at ada"
post $cy/updates '{"check":true}' >/dev/null
until_is $cy/updates 'd["state"], d["available"]' "('available', '$new')" "cy didn't find the later version through bo"
post $cy/updates '{"download":true}' >/dev/null
until_is $cy/updates 'd["state"]' "downloaded" "cy didn't fetch the package through bo"
cmp -s "$work/pack/dist/$package" "$work/cy/share/Tokenmeter/packages/$package" || fail "what cy fetched isn't the package"
curl -sf $ada/updates | field 'sorted((m["name"], m["standing"]) for m in d["members"])' | grep -q "\[('ada', 'older'), ('bo', 'older'), ('cy', 'older')\]" || fail "how the members stand before the update"

# A package that isn't what its name says is refused, and the service keeps running as it was.
mkdir -p "$work/bo/.tokenmeter/updates" "$work/fake/tokenmeter-service-9.9.9-$platform"
cp "$older" "$work/fake/tokenmeter-service-9.9.9-$platform/tokenmeter"
printf '{"name": "tokenmeter-service", "version": "9.9.9", "os": "%s", "arch": "%s", "sha256": "00"}\n' "${platform%%-*}" "${platform#*-}" > "$work/fake/tokenmeter-service-9.9.9-$platform/manifest.json"
tar -C "$work/fake" -czf "$work/bo/.tokenmeter/updates/tokenmeter-service-9.9.9-$platform.tar.gz" "tokenmeter-service-9.9.9-$platform"
post $bo/updates '{"check":true}' >/dev/null
until_is $bo/updates 'd["state"], d["available"]' "('downloaded', '9.9.9')" "bo didn't see the package in its folder"
post $bo/updates '{"install":"here"}' >/dev/null
until_is $bo/updates 'd["version"], d["state"], d["available"], "manifest" in d["problem"]' "('$old', 'available', '$new', True)" "a package whose program isn't its manifest's was installed"
curl -s -m 5 "http://127.0.0.1:7772/mesh/update?platform=$platform" | grep -q "Members of this mesh only" || fail "bo answers anyone about its packages"
# It isn't offered again, nor handed to the others, so it doesn't stand in the way of the real one.
post $bo/updates '{"check":true}' >/dev/null
until_is $bo/updates 'd["state"], d["available"], d["from"]' "('available', '$new', 'ada')" "the refused package was offered again"

# Install on every machine, from ada: ada installs and starts again in place, tells bo, and bo tells cy.
post $ada/updates '{"install":"all"}' >/dev/null || fail "ada refused to install"
until_is $ada/updates 'd["version"], d["state"], d["previous"]' "('$new', 'current', '$old')" "ada didn't come back as the later version"
until_is $bo/updates 'd["version"]' "$new" "bo didn't install the later version when ada told it"
until_is $cy/updates 'd["version"]' "$new" "cy didn't install the later version when bo passed it on"
for pid in $pids; do kill -0 "$pid" 2>/dev/null || fail "a service changed its process while updating"; done
for url in $ada $bo $cy; do until_is $url/mesh "$names" "['ada', 'bo', 'cy']" "the mesh didn't survive the update"; done
until_is $ada/updates 'sorted((m["name"], m["version"], m["standing"]) for m in d["members"])' "[('ada', '$new', 'current'), ('bo', '$new', 'current'), ('cy', '$new', 'current')]" "ada doesn't show every member as updated"
"$work/ada/bin/tokenmeter" update --port 7771 | grep -q "Tokenmeter $new ($platform)" || fail "the command doesn't show the version"

# Going back: bo returns to the earlier program, and looking again doesn't install the later one.
post $bo/updates '{"back":true}' >/dev/null || true
until_is $bo/updates 'd["version"], d["previous"]' "('$old', '')" "bo didn't go back"
post $bo/updates '{"check":true}' >/dev/null
until_is $bo/updates 'd["version"], d["state"], d["available"]' "('$old', 'downloaded', '$new')" "bo doesn't offer the later version after going back"
# Nor when the mesh installs everywhere again; the others say it is behind.
post $ada/updates '{"install":"all"}' >/dev/null || fail "ada refused to tell the others"
until_is $bo/updates '"went back" in d["problem"], d["version"]' "(True, '$old')" "bo installed the version it went back from when the mesh said so"
until_is $ada/updates 'sorted((m["name"], m["standing"]) for m in d["members"])' "[('ada', 'current'), ('bo', 'older'), ('cy', 'current')]" "ada doesn't show bo as behind"
# Asked to, it does.
"$work/bo/bin/tokenmeter" update install --port 7772 | grep -q "Tokenmeter $new is installed" || fail "bo didn't install again when asked"

echo "Updates: the mesh's settings, finding a later version in the folder, at a member and through another, fetching, refusing a wrong package, installing on every machine in place, and going back: all as expected."
