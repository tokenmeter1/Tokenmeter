#!/bin/sh
# Checks what the service costs a machine where nothing runs and nobody looks: a budget for processor time,
# wake-ups, open files and memory, so a leak or a busy loop fails here before a release. (The open-files leak
# fixed in 0.6.11 added a file every few seconds; this would have caught it within a minute.)
# Starts a service of its own, with its own settings, on a port of its own.
#
#   Linux/tests/idle-budget.sh [path to the tokenmeter binary] [seconds to watch, 60 by default]
#   IDLE_TRACE=1 …   over the budget, also traces a second service (strace) and says which code wakes it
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
# Its own wake-ups (it went to sleep) and the times another program took the processor from it, apart.
woke() { cat /proc/$service/task/*/status 2>/dev/null | awk '/^voluntary_ctxt_switches/ { n += $2 } END { print n + 0 }'; }
# Per thread: id, name, wake-ups, taken from it.
threads() { for task in /proc/$service/task/*; do printf '%s %s ' "${task##*/}" "$(tr ' ' _ < "$task/comm")"; awk '/^voluntary/ { v = $2 } /^nonvoluntary/ { n = $2 } END { print v, n }' "$task/status"; done 2>/dev/null | sort; }
# The machine's processor time in ticks: all of it, and the part spent idle or waiting.
machine() { awk '/^cpu / { print $2 + $3 + $4 + $5 + $6 + $7 + $8 + $9 }' /proc/stat; }
files() { ls /proc/$service/fd | wc -l; }
memory() { awk '/VmRSS/ { print int($2 / 1024) }' /proc/$service/status; }

ticks0=$(ticks); switches0=$(switches); woke0=$(woke); files0=$(files); memory0=$(memory); threads > "$home/threads0"; machine0=$(machine); idle0=$(awk '/^cpu / { print $5 + $6 }' /proc/stat)
sleep "$seconds"
ticks1=$(ticks); switches1=$(switches); woke1=$(woke); files1=$(files); memory1=$(memory); threads > "$home/threads1"; machine1=$(machine); idle1=$(awk '/^cpu / { print $5 + $6 }' /proc/stat)
hz=$(getconf CLK_TCK)

# Hundredths of a percent of one core, to stay in whole numbers.
cpu=$(( (ticks1 - ticks0) * 10000 / hz / seconds ))
wakes=$(( (switches1 - switches0) / seconds ))
echo "Idle for $seconds s: $((cpu / 100)).$(printf %02d $((cpu % 100)))% of a core, $wakes wake-ups a second, $files1 files open (was $files0), $memory1 MB (was $memory0)"
# What a reader needs when the wake-ups are over: its own against the ones another program caused, which threads,
# and how busy the machine was meanwhile.
own=$(( (woke1 - woke0) / seconds ))
busy=$(echo "$machine0 $machine1 $idle0 $idle1" | awk '{ all = $2 - $1; print (all > 0 ? int(100 * (all - ($4 - $3)) / all) : 0) }')
echo "  $own of them its own, $((wakes - own)) the processor taken by another program; the machine was ${busy}% busy on $(nproc) processors"
join "$home/threads0" "$home/threads1" | awk -v s="$seconds" '{ v = ($6 - $3) / s; n = ($7 - $4) / s; if (v + n >= 0.5) printf "  thread %s %s: %.1f own, %.1f taken a second\n", $1, $2, v, n }'
if [ "$wakes" -gt 60 ]; then
    echo "  The programs using the processor:"
    ps -eo pid,etimes,pcpu,args --sort=-pcpu | head -12 | cut -c1-160 | sed 's/^/    /'
    echo "  Its sockets:"
    python3 Linux/tests/sockets-of.py $service 2>&1 | sed 's/^/    /'
    # The busiest thread, looked at 200 times over two seconds: the system call it sits in (number and arguments).
    busiest=$(join "$home/threads0" "$home/threads1" | awk '{ print $6 - $3, $1 }' | sort -nr | head -1 | cut -d' ' -f2)
    echo "  Thread $busiest, where it waits (system call, arguments), 200 looks:"
    for look in $(seq 200); do cat /proc/$service/task/$busiest/syscall 2>/dev/null; sleep 0.01; done \
        | awk '{ $NF = ""; $(NF - 1) = ""; print }' | sort | uniq -c | sort -nr | head -8 | sed 's/^/    /'
    # Where the busy threads spend their wake-ups: a second service, under strace from its start (strace may only
    # watch what it starts), the system calls of its last 15 s by thread, and the code that makes the most.
    if [ -n "${IDLE_TRACE:-}" ] && { command -v strace >/dev/null || apt-get install -y -qq strace >/dev/null 2>&1; }; then
        mkdir -p "$home/traced"
        HOME=$home/traced XDG_DATA_HOME=$home/traced/share XDG_CONFIG_HOME=$home/traced/config \
            strace -f -tt -k -o "$home/trace" "$tokenmeter" serve --port $((port + 1)) >"$home/traced/log" 2>&1 &
        tracer=$!
        sleep 45
        kill $tracer 2>/dev/null; pkill -f "serve --port $((port + 1))" 2>/dev/null; sleep 1
        python3 Linux/tests/trace-summary.py "$home/trace" 15 | sed 's/^/  /'
    fi
fi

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
