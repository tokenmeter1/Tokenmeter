#!/bin/sh
# Collects what Tokenmeter reads about this computer's graphics cards into one text file, to send along when a
# figure looks wrong (or just to say a card works): the files it reads under /sys, the per-program accounting of
# the programs that use the cards, and what a running Tokenmeter service reports. It only reads, needs no root,
# and puts no serial numbers or network addresses in the file. Read the file before you send it.
#
#   scripts/gpu-report.sh [port of the service, 7733]
port=${1:-7733}
out=tokenmeter-gpu-report.txt
show() { for f in "$@"; do [ -r "$f" ] && [ -f "$f" ] && printf '%s: %s\n' "$f" "$(head -c 300 "$f" | tr '\n' ' ')"; done; }
{
    echo "== System"
    uname -srm
    grep -m1 PRETTY_NAME /etc/os-release 2>/dev/null
    for card in /sys/class/drm/card[0-9]*; do
        case "$card" in *-*) continue ;; esac
        [ -e "$card/device/vendor" ] || continue
        device=$(readlink -f "$card/device")
        echo
        echo "== $card -> $device"
        echo "driver: $(basename "$(readlink -f "$device/driver" 2>/dev/null)")"
        show "$device/vendor" "$device/device" "$device/subsystem_vendor" "$device/subsystem_device" "$device/revision"
        show "$device"/gpu_busy_percent "$device"/mem_busy_percent "$device"/mem_info_vram_total "$device"/mem_info_vram_used "$device"/product_name
        echo "-- clock and reasons"
        show "$card"/gt_*_freq_mhz "$card"/gt/gt*/rps_*_freq_mhz "$card"/gt/gt*/throttle_reason_* "$card"/throttle_reason_*
        show "$device"/tile*/gt*/freq0/*_freq "$device"/tile*/gt*/freq0/throttle/*
        echo "-- sensors"
        for h in "$device"/hwmon/hwmon*; do show "$h"/name "$h"/*_label "$h"/*_input "$h"/*_average "$h"/*_max "$h"/*_rated_max "$h"/*_cap "$h"/*_cap_default "$h"/*_crit "$h"/pwm1; done
        echo "-- slot, from the card up to the computer's port"
        d=$device
        while [ -e "$d/vendor" ]; do
            printf '%s vendor=%s now=%s x%s most=%s x%s\n' "$(basename "$d")" "$(cat "$d/vendor")" "$(cat "$d/current_link_speed" 2>/dev/null)" \
                "$(cat "$d/current_link_width" 2>/dev/null)" "$(cat "$d/max_link_speed" 2>/dev/null)" "$(cat "$d/max_link_width" 2>/dev/null)"
            d=$(dirname "$d")
        done
    done
    echo
    echo "== Programs with a file open on a card (yours only)"
    for fd in /proc/[0-9]*/fd/*; do
        case "$(readlink "$fd" 2>/dev/null)" in /dev/dri/*) ;; *) continue ;; esac
        pid=${fd#/proc/}; pid=${pid%%/*}
        echo "-- $(cat "/proc/$pid/comm" 2>/dev/null) ($pid), file ${fd##*/}"
        grep '^drm-' "/proc/$pid/fdinfo/${fd##*/}" 2>/dev/null
    done
    echo
    echo "== NVIDIA"
    if command -v nvidia-smi >/dev/null 2>&1; then
        nvidia-smi --query-gpu=name,driver_version,utilization.gpu,utilization.memory,memory.used,memory.total,power.draw,power.limit,power.default_limit,temperature.gpu,clocks.gr,fan.speed,pcie.link.gen.current,pcie.link.gen.max,pcie.link.width.current,pcie.link.width.max --format=csv 2>&1
        nvidia-smi --query-gpu=clocks_event_reasons.active --format=csv 2>&1 | tail -2
        nvidia-smi --query-gpu=clocks_throttle_reasons.active --format=csv 2>&1 | tail -2
    else
        echo "no nvidia-smi"
    fi
    echo
    echo "== What Tokenmeter reports (port $port)"
    if command -v curl >/dev/null 2>&1; then
        curl -s -m 5 "http://127.0.0.1:$port/status" | grep -o '"version" *: *"[^"]*"' | head -1
        curl -s -m 5 "http://127.0.0.1:$port/server?id=here" | python3 -c '
import json, sys
try:
    answer = json.load(sys.stdin)
except Exception:
    print("no answer: is the service running?"); sys.exit()
stats = answer.get("stats") or {}
info = stats.get("info") or {}
print(json.dumps({"gpuName": info.get("gpuName"), "gpuMemoryTotalGB": info.get("gpuMemoryTotalGB"),
                  "gpu": stats.get("gpu"), "gpus": stats.get("gpus"), "cards": answer.get("cards"),
                  "processes": [{k: p.get(k) for k in ("name", "cpu", "memoryGB", "gpuPercent", "gpuMemoryGB")} for p in stats.get("processes") or []]}, indent=1))
' 2>&1
    else
        echo "no curl"
    fi
} > "$out" 2>&1
echo "Wrote $out ($(wc -l < "$out") lines). Read it, then attach it to an issue at https://github.com/tokenmeter1/Tokenmeter/issues"
