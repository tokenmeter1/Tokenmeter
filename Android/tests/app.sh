#!/bin/sh
# Checks the Android app's pairing, signing and address code (src/…/Mesh.java) against two real services in one
# mesh, on a plain JVM, so it runs without an Android device:
#
#   Android/tests/app.sh [path to the tokenmeter binary]
#   Android/tests/app.sh http://machine:7733 CODE      (a service that is already running, and a code it shows)
#
# Needs ANDROID_HOME (for android.jar), a JDK, python3 and curl. Fetches org.json from Maven Central once.
set -eu
here=$(dirname "$(realpath "$0")")
sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
jar=$(ls -d "$sdk"/platforms/android-*/android.jar | sort -V | tail -1)
work=$(mktemp -d)
pids=
trap 'for pid in $pids; do kill $pid 2>/dev/null || true; done; wait 2>/dev/null; rm -rf "$work"' EXIT
json=${XDG_CACHE_HOME:-$HOME/.cache}/tokenmeter/json-20250517.jar
[ -f "$json" ] || { mkdir -p "$(dirname "$json")"; curl -sfo "$json" https://repo1.maven.org/maven2/org/json/json/20250517/json-20250517.jar; }

# The built-in Tailscale's program, for this machine and with -direct (no tailnet), when Go is here: Check then also
# asks through it, as the app does.
helper() {
    command -v go >/dev/null || { echo "No Go: the built-in Tailscale's program isn't checked."; return; }
    (cd "$here/../tailnet" && go test -tags ts_omit_logtail,ts_omit_netlog -count=1 . >/dev/null && go build -tags ts_omit_logtail,ts_omit_netlog -o "$work/tailnet" .)
    TAILNET_KEY=$(python3 -c 'import secrets; print(secrets.token_hex(24))')
    export TAILNET_KEY
    "$work/tailnet" -dir "$work/tailnet-state" -direct >"$work/tailnet.out" 2>"$work/tailnet.log" </dev/null &
    pids="$pids $!"
    for _ in $(seq 50); do grep -q listening "$work/tailnet.out" 2>/dev/null && break; sleep 0.2; done
    TAILNET_BASE=http://127.0.0.1:$(python3 -c 'import json, sys; print(json.loads(open(sys.argv[1]).readline())["port"])' "$work/tailnet.out")
    export TAILNET_BASE
}

check() { # base code
    helper
    mkdir -p "$work/classes"
    javac -Xlint:-options --release 17 -classpath "$json:$jar" -d "$work/classes" "$here"/../src/io/github/tokenmeter1/viewer/Mesh.java \
        "$here"/../src/io/github/tokenmeter1/viewer/Viewer.java "$here/Check.java"
    java -cp "$work/classes:$json:$jar" io.github.tokenmeter1.viewer.Check "$1" "$2"
}
case "${1:-}" in http*) check "$1" "$2"; exit ;; esac

tokenmeter=$(realpath "${1:-.build/release/tokenmeter}")
address=$(python3 -c 'import socket; s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.connect(("10.255.255.255", 1)); print(s.getsockname()[0])')
serve() { # name port
    mkdir -p "$work/$1"
    env HOME="$work/$1" XDG_DATA_HOME="$work/$1/share" XDG_CONFIG_HOME="$work/$1/config" TOKENMETER_NAME="$1" \
        "$tokenmeter" serve --port "$2" >"$work/$1.log" 2>&1 &
    pids="$pids $!"
}
serve ada 7781
serve bo 7782
for _ in $(seq 30); do curl -sf http://127.0.0.1:7781/mesh >/dev/null && curl -sf http://127.0.0.1:7782/mesh >/dev/null && break; sleep 1; done
HOME="$work/ada" "$tokenmeter" mesh add "$address:7782" --port 7781 >/dev/null
for _ in $(seq 30); do
    curl -sf http://127.0.0.1:7781/mesh | python3 -c 'import json, sys; sys.exit(0 if sum(m["online"] for m in json.load(sys.stdin)["members"]) == 2 else 1)' && break
    sleep 2
done
code=$(curl -sf -X POST http://127.0.0.1:7781/mesh -d '{"viewerCode":true}' | python3 -c 'import json, sys; print(json.load(sys.stdin)["pairing"]["code"])')
check "http://$address:7781" "$code"
