#!/bin/sh
# Checks which graphics card the service reports, against made-up computers: a fake /sys and /proc
# (TOKENMETER_HW_ROOT), a fake nvidia-smi (TOKENMETER_NVIDIA_SMI) and, where a C compiler is at hand, a fake
# NVIDIA management library (TOKENMETER_NVML). Starts its own services on port 7755.
#
#   Linux/tests/gpu.sh [path to the tokenmeter binary]
set -eu

tokenmeter=$(realpath "${1:-.build/release/tokenmeter}")
work=$(mktemp -d)
service=
trap '[ -n "$service" ] && kill $service 2>/dev/null; wait 2>/dev/null; rm -rf "$work"' EXIT
fail() { echo "FAILED: $1" >&2; exit 1; }
GB=1073741824

# A card under <root>/sys/class/drm/<card>, its device a link to a PCI slot as on a real system.
card() { # root card slot vendor
    mkdir -p "$1/sys/devices/pci0000:00/$3" "$1/sys/class/drm/$2"
    echo "$4" > "$1/sys/devices/pci0000:00/$3/vendor"
    ln -s "../../../devices/pci0000:00/$3" "$1/sys/class/drm/$2/device"
}
amd() { # root card slot busy used total [vendor-of-memory]
    card "$1" "$2" "$3" 0x1002
    d="$1/sys/devices/pci0000:00/$3"
    echo "$4" > "$d/gpu_busy_percent"; echo $(($5 * GB)) > "$d/mem_info_vram_used"; echo $(($6 * GB)) > "$d/mem_info_vram_total"
    [ -z "${7:-}" ] || echo "$7" > "$d/mem_info_vram_vendor"
}

# Runs the service on a made-up computer and prints the GPU its Servers page reports (name, load, used, total),
# then checks the status report (Monitor bar, tray, widget) says the same memory.
reading() { # root [env...]
    root=$1; shift
    home=$work/home.$$.$(date +%s%N)
    mkdir -p "$home"
    env HOME=$home XDG_DATA_HOME=$home/share XDG_CONFIG_HOME=$home/config TOKENMETER_HW_ROOT=$root \
        TOKENMETER_NVIDIA_SMI=none TOKENMETER_NVML=none "$@" "$tokenmeter" serve --port 7755 >"$work/log" 2>&1 &
    service=$!
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
        out=$(curl -sf "http://127.0.0.1:7755/server?id=here" 2>/dev/null | python3 -c '
import json, sys
s = json.load(sys.stdin)["stats"]
info, gpu = s.get("info", {}), s.get("gpu") or {}
cores = [str(info["gpuCores"]) + info.get("gpuCoreKind", "")] if info.get("gpuCores") else []
print(info.get("gpuName"), gpu.get("percent"), gpu.get("memoryUsedGB"), gpu.get("memoryTotalGB"), *cores)
' 2>/dev/null) && [ -n "$out" ] && [ "${out#None None}" = "$out" ] && break
        sleep 1
    done
    status=$(curl -sf http://127.0.0.1:7755/status | python3 -c 'import json,sys; print(json.load(sys.stdin)["system"].get("gpuMemoryGB"))')
    kill $service; wait $service 2>/dev/null || true; service=
    used=$(echo "$out" | awk '{print $(NF-1)}')
    case "$out" in *CU|*SM) used=$(echo "$out" | awk '{print $(NF-2)}') ;; esac
    [ "$status" = "$used" ] || fail "the status report's GPU memory ($status) differs from the Servers page's ($used)"
    echo "$out"
}
# Runs the service on a made-up computer and prints each card it reports on its own: vendor and load.
cards() { # root [env...]
    root=$1; shift
    home=$work/home.$$.$(date +%s%N)
    mkdir -p "$home"
    env HOME=$home XDG_DATA_HOME=$home/share XDG_CONFIG_HOME=$home/config TOKENMETER_HW_ROOT=$root \
        TOKENMETER_NVIDIA_SMI=none TOKENMETER_NVML=none "$@" "$tokenmeter" serve --port 7755 >"$work/log" 2>&1 &
    service=$!
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
        out=$(curl -sf "http://127.0.0.1:7755/server?id=here" 2>/dev/null | python3 -c '
import json, sys
s = json.load(sys.stdin)["stats"]
print(" ".join("%s:%s" % (c.get("vendor"), c.get("percent")) for c in s.get("gpus") or []))
' 2>/dev/null) && [ -n "$out" ] && break
        sleep 1
    done
    kill $service; wait $service 2>/dev/null || true; service=
    echo "$out"
}
expect() { # what got expected
    case "$2" in "$3") echo "ok: $1 ($2)" ;; *) fail "$1: got '$2', wanted '$3'" ;; esac
}

# 1. Ryzen with a 2 GB APU and an NVIDIA card, nvidia-smi answering: only the NVIDIA card.
r=$work/nv-smi; amd "$r" card0 0000:0c:00.0 7 1 2; card "$r" card1 0000:01:00.0 0x10de
cat > "$work/nvidia-smi" <<'SMI'
#!/bin/sh
case "$*" in
  *query-gpu*) echo "63, 9216, 24564, 251.30, 64, 2520, 41, NVIDIA GeForce RTX 4090" ;;
  *query-compute-apps*) echo "1234, 9000" ;;
  *) exit 1 ;;
esac
SMI
chmod +x "$work/nvidia-smi"
expect "APU + NVIDIA through nvidia-smi" "$(reading "$r" TOKENMETER_NVIDIA_SMI="$work/nvidia-smi")" "NVIDIA GeForce RTX 4090 63 9 23.98828125"

# 1b. Mixed: the same APU, the NVIDIA card and an AMD card with its own memory, each inferring on its own: both
#     cards, side by side, the APU still left out.
m=$work/mixed; amd "$m" card0 0000:0c:00.0 7 1 2; card "$m" card1 0000:01:00.0 0x10de; amd "$m" card2 0000:03:00.0 55 10 16 samsung
expect "NVIDIA + AMD, together" "$(reading "$m" TOKENMETER_NVIDIA_SMI="$work/nvidia-smi")" "NVIDIA GeForce RTX 4090 63 19 39.98828125"
expect "NVIDIA + AMD, each card" "$(cards "$m" TOKENMETER_NVIDIA_SMI="$work/nvidia-smi")" "NVIDIA:63 AMD:55"
expect "NVIDIA + AMD, NVIDIA's tools gone" "$(cards "$m")" "NVIDIA:None AMD:55"

# 2. The same computer without nvidia-smi: the NVIDIA card's name from the driver, never the APU's 2 GB.
mkdir -p "$r/proc/driver/nvidia/gpus/0000:01:00.0"
printf 'Model: \t\t NVIDIA GeForce RTX 4070\nIRQ: 150\n' > "$r/proc/driver/nvidia/gpus/0000:01:00.0/information"
expect "APU + NVIDIA, no nvidia-smi" "$(reading "$r")" "NVIDIA GeForce RTX 4070 None None None"

# 3. nvidia-smi failing (as when the driver and its tools disagree after an update): still not the APU.
printf '#!/bin/sh\necho "Failed to initialize NVML: Driver/library version mismatch"; exit 18\n' > "$work/broken-smi"
chmod +x "$work/broken-smi"
expect "APU + NVIDIA, nvidia-smi failing" "$(reading "$r" TOKENMETER_NVIDIA_SMI="$work/broken-smi")" "NVIDIA GeForce RTX 4070 None None None"

# 4. NVIDIA's library, where a C compiler can build a stand-in: read without starting nvidia-smi.
if command -v cc >/dev/null; then
    cat > "$work/nvml.c" <<'C'
#include <string.h>
typedef struct { unsigned long long total, free, used; } mem;
typedef struct { unsigned int gpu, memory; } util;
int nvmlInit_v2(void) { return 0; }
int nvmlDeviceGetCount_v2(unsigned int *n) { *n = 2; return 0; }
int nvmlDeviceGetHandleByIndex_v2(unsigned int i, void **d) { *d = (void *)(long)(i + 1); return 0; }
int nvmlDeviceGetMemoryInfo(void *d, mem *m) { m->total = 24ULL << 30; m->used = (long)d == 1 ? 6ULL << 30 : 2ULL << 30; m->free = m->total - m->used; return 0; }
int nvmlDeviceGetUtilizationRates(void *d, util *u) { u->gpu = (long)d == 1 ? 80 : 20; u->memory = 5; return 0; }
int nvmlDeviceGetName(void *d, char *s, unsigned int n) { strncpy(s, "NVIDIA GeForce RTX 3090", n); return 0; }
int nvmlDeviceGetTemperature(void *d, unsigned int k, unsigned int *v) { *v = 70; return 0; }
int nvmlDeviceGetPowerUsage(void *d, unsigned int *v) { *v = 300000; return 0; }
C
    cc -shared -fPIC -o "$work/libnvidia-ml.so.1" "$work/nvml.c"
    expect "APU + two NVIDIA cards through NVML" "$(reading "$r" TOKENMETER_NVML="$work/libnvidia-ml.so.1")" "2 × NVIDIA GeForce RTX 3090 80 8 48"
fi

# 5. No NVIDIA: an AMD APU next to an AMD card with its own memory: only the card.
r=$work/amd; amd "$r" card0 0000:0c:00.0 7 1 2; amd "$r" card1 0000:03:00.0 55 10 16 samsung
expect "APU + AMD card" "$(reading "$r")" "None 55 10 16"

# 5b. The same card with ROCm's topology: its compute units (SIMDs over SIMDs per unit), matched by render node.
mkdir -p "$r/sys/devices/pci0000:00/0000:03:00.0/drm/renderD129" "$r/sys/devices/pci0000:00/0000:03:00.0/drm/card1"
for node in 0 1 2; do mkdir -p "$r/sys/class/kfd/kfd/topology/nodes/$node"; done
printf 'cpu_cores_count 16\nsimd_count 0\ndrm_render_minor 0\n' > "$r/sys/class/kfd/kfd/topology/nodes/0/properties"
printf 'simd_count 24\nsimd_per_cu 2\ndrm_render_minor 128\n' > "$r/sys/class/kfd/kfd/topology/nodes/1/properties"
printf 'simd_count 192\nsimd_per_cu 2\ndrm_render_minor 129\n' > "$r/sys/class/kfd/kfd/topology/nodes/2/properties"
expect "AMD card's compute units" "$(reading "$r")" "None 55 10 16 96CU"

# 6. The APU alone still shows.
r=$work/apu; amd "$r" card0 0000:0c:00.0 7 1 2
expect "APU alone" "$(reading "$r")" "None 7 1 2"

# 7. A DGX Spark: the GB10 shares the computer's 128 GB, so nvidia-smi says "[N/A]" for its memory. Memory in use is
#    what the GPU's processes hold where nvidia-smi says, else all the memory in use; the size is left out (shared).
r=$work/spark; card "$r" card0 000f:01:00.0 0x10de
mkdir -p "$r/proc"
printf 'MemTotal:       134217728 kB\nMemFree:         8388608 kB\nMemAvailable:   100663296 kB\n' > "$r/proc/meminfo"
cat > "$work/spark-smi" <<'SMI'
#!/bin/sh
case "$*" in
  *query-gpu*) echo "45, [N/A], [N/A], 38.50, 52, 2405, [N/A], NVIDIA GB10" ;;
  *query-compute-apps*) echo "4321, [N/A]" ;;
  *) exit 1 ;;
esac
SMI
chmod +x "$work/spark-smi"
expect "DGX Spark, memory from the computer" "$(reading "$r" TOKENMETER_NVIDIA_SMI="$work/spark-smi")" "NVIDIA GB10 45 32 None"
sed -i 's/4321, \[N\/A\]/4321, 20480/' "$work/spark-smi"
expect "DGX Spark, memory from its processes" "$(reading "$r" TOKENMETER_NVIDIA_SMI="$work/spark-smi")" "NVIDIA GB10 45 20 None"

# 8. The same through NVML, whose memory call answers NVML_ERROR_NOT_SUPPORTED (3).
if command -v cc >/dev/null; then
    cat > "$work/nvml-gb10.c" <<'C'
#include <string.h>
typedef struct { unsigned int gpu, memory; } util;
int nvmlInit_v2(void) { return 0; }
int nvmlDeviceGetCount_v2(unsigned int *n) { *n = 1; return 0; }
int nvmlDeviceGetHandleByIndex_v2(unsigned int i, void **d) { *d = (void *)1; return 0; }
int nvmlDeviceGetMemoryInfo(void *d, void *m) { return 3; }
int nvmlDeviceGetUtilizationRates(void *d, util *u) { u->gpu = 96; u->memory = 0; return 0; }
int nvmlDeviceGetName(void *d, char *s, unsigned int n) { strncpy(s, "NVIDIA GB10", n); return 0; }
C
    cc -shared -fPIC -o "$work/libnvidia-ml-gb10.so.1" "$work/nvml-gb10.c"
    expect "DGX Spark through NVML" "$(reading "$r" TOKENMETER_NVML="$work/libnvidia-ml-gb10.so.1")" "NVIDIA GB10 96 32 None"
fi
