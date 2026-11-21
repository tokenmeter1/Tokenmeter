#!/bin/sh
# Checks what the service costs a machine where nothing runs and nobody looks: a budget for processor time,
# wake-ups, open files and memory, so a leak or a busy loop fails here before a release. (The open-files leak
# fixed in 0.6.11 added a file every few seconds; this would have caught it within a minute.)
# Starts a service of its own, with its own settings, on a port of its own.
#
#   Linux/tests/idle-budget.sh [path to the tokenmeter binary] [seconds to watch, 60 by default]
set -eu

tokenmeter=$(realpath "${1:-.build/release/tokenmeter}")
seconds=${2:-60}
port=7755
home=$(mktemp -d)
fail() { echo "FAILED: $1" >&2; exit 1; }

# No NVIDIA tools are asked while it idles here, as on a machine without the card.
HOME=$home XDG_DATA_HOME=$home/share XDG_CONFIG_HOME=$home/config "$tokenmeter" serve --port $port >"$home/log" 2>&1 &
service=$!
trap 'kill $service 2>/dev/null; wait $service 2>/dev/null; rm -rf "$home" || true' EXIT
# The first seconds are start-up: engines looked for, history read. Then it settles into the idle pace.
sleep 25
kill -0 $service 2>/dev/null || { cat "$home/log" >&2; fail "the service didn't start"; }

ticks() { awk '{ sub(/.*\) /, ""); print $12 + $13 }' /proc/$service/stat; }
switches() { cat /proc/$service/task/*/status 2>/dev/null | awk '/ctxt_switches/ { n += $2 } END { print n + 0 }'; }
files() { ls /proc/$service/fd | wc -l; }
memory() { awk '/VmRSS/ { print int($2 / 1024) }' /proc/$service/status; }

ticks0=$(ticks); switches0=$(switches); files0=$(files); memory0=$(memory)
sleep "$seconds"
ticks1=$(ticks); switches1=$(switches); files1=$(files); memory1=$(memory)
hz=$(getconf CLK_TCK)

# Hundredths of a percent of one core, to stay in whole numbers.
cpu=$(( (ticks1 - ticks0) * 10000 / hz / seconds ))
wakes=$(( (switches1 - switches0) / seconds ))
echo "Idle for $seconds s: $((cpu / 100)).$(printf %02d $((cpu % 100)))% of a core, $wakes wake-ups a second, $files1 files open (was $files0), $memory1 MB (was $memory0)"

[ "$cpu" -le 100 ] || fail "the idle service uses more than 1% of a core"
[ "$wakes" -le 60 ] || fail "the idle service wakes more than 60 times a second"
[ "$files1" -le $((files0 + 3)) ] || fail "files stayed open: $files0 before, $files1 after $seconds s of doing nothing"
[ "$files1" -le 120 ] || fail "$files1 files are open in a service with nothing to watch"
[ "$memory1" -le $((memory0 + 15)) ] || fail "memory grew by $((memory1 - memory0)) MB in $seconds s of doing nothing"

# What it says about itself agrees: Settings shows the same footprint.
python3 - "$port" "$files1" <<'PY'
import json, sys, urllib.request
port, files = sys.argv[1], int(sys.argv[2])
f = json.load(urllib.request.urlopen(f"http://127.0.0.1:{port}/settings"))["footprint"]
print("Its own account:", f)
assert abs(f["openFiles"] - files) <= 8, f"it counts {f['openFiles']} open files, the system {files}"
assert f["fileLimit"] >= 1024 and f["memoryMB"] > 5 and f["cpuPercent"] < 5 and f["notes"] == [], f
PY
echo "The idle service stays within its budget."
