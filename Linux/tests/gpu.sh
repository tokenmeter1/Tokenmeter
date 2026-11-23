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
# Runs the service on a made-up computer and prints what each card says beyond its load: why it is held back,
# its power limit against the one it shipped with, its slot against what fits, and how busy its memory is.
# `want` is a word the answer must hold before it counts (figures worked out over two readings come late).
detail() { # root want [env...]
    root=$1; want=$2; shift 2
    home=$work/home.$$.$(date +%s%N)
    mkdir -p "$home"
    env HOME=$home XDG_DATA_HOME=$home/share XDG_CONFIG_HOME=$home/config TOKENMETER_HW_ROOT=$root \
        TOKENMETER_NVIDIA_SMI=none TOKENMETER_NVML=none "$@" "$tokenmeter" serve --port 7755 >"$work/log" 2>&1 &
    service=$!
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
        out=$(curl -sf "http://127.0.0.1:7755/server?id=here" 2>/dev/null | python3 -c '
import json, sys
def n(v): return "-" if v is None else ("%g" % round(v, 1))
rows = []
for c in json.load(sys.stdin)["stats"].get("gpus") or []:
    link = c.get("link")
    parts = ["held=" + ("-" if c.get("held") is None else "+".join(c["held"]) or "none"),
             "limit=%s/%s" % (n(c.get("powerLimitWatts")), n(c.get("powerDefaultWatts"))),
             "slot=" + ("%dx%d/%sx%s" % (link["generation"], link["width"], link.get("maxGeneration", "-"), link.get("maxWidth", "-")) if link else "-"),
             "memory=" + n(c.get("memoryBusyPercent")), "watts=" + n(c.get("watts"))]
    for key, label in (("slowdownTemperature", "slows"), ("busReceivedMBs", "in"), ("busSentMBs", "out"),
                       ("memoryErrorsCorrected", "fixed"), ("memoryErrorsUncorrected", "errors"), ("fanRPM", "rpm")):
        if c.get(key) is not None: parts.append("%s=%s" % (label, n(c[key])))
    rows.append(" ".join(parts))
print(" | ".join(rows))
' 2>/dev/null) && [ -n "$out" ] && case "$out" in *"$want"*) break ;; esac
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

# 9. What a card says beyond its load, through nvidia-smi: a 4090 turned down to 300 W and at that limit, in a slot
#    with 8 of 16 lanes.
r=$work/nv-more; card "$r" card0 0000:01:00.0 0x10de
cat > "$work/more-smi" <<'SMI'
#!/bin/sh
case "$*" in
  *clocks_event_reasons*) echo "63, 9216, 24564, 299.10, 64, 2520, 41, 37, 300.00, 450.00, 4, 4, 8, 16, 0x0000000000000004, NVIDIA GeForce RTX 4090" ;;
  *query-gpu*) echo "63, 9216, 24564, 299.10, 64, 2520, 41, NVIDIA GeForce RTX 4090" ;;
  *query-compute-apps*) echo "1234, 9000" ;;
  *) exit 1 ;;
esac
SMI
chmod +x "$work/more-smi"
expect "nvidia-smi: power limit, slot and reasons" "$(detail "$r" held= TOKENMETER_NVIDIA_SMI="$work/more-smi")" \
    "held=power limit=300/450 slot=4x8/4x16 memory=37 watts=299.1"
expect "nvidia-smi: the load still reads" "$(reading "$r" TOKENMETER_NVIDIA_SMI="$work/more-smi")" "NVIDIA GeForce RTX 4090 63 9 23.98828125"

# 9b. An older driver that calls them throttle reasons and refuses the newer name: asked again by the old name.
cat > "$work/old-smi" <<'SMI'
#!/bin/sh
case "$*" in
  *clocks_event_reasons*) echo 'Field "clocks_event_reasons.active" is not a valid field to query.'; exit 2 ;;
  *clocks_throttle_reasons*) echo "97, 20000, 24576, 340.00, 83, 1900, 100, 80, 350.00, 350.00, 3, 3, 16, 16, 0x0000000000000020, NVIDIA GeForce RTX 3090" ;;
  *query-gpu*) echo "97, 20000, 24576, 340.00, 83, 1900, 100, NVIDIA GeForce RTX 3090" ;;
  *) exit 1 ;;
esac
SMI
chmod +x "$work/old-smi"
expect "nvidia-smi from an older driver: slowed for heat" "$(detail "$r" held= TOKENMETER_NVIDIA_SMI="$work/old-smi")" \
    "held=heat limit=350/350 slot=3x16/3x16 memory=80 watts=340"

# 9c. A driver that knows neither name still gives the load, and says nothing about the rest.
expect "nvidia-smi that knows neither: only the load" "$(detail "$r" held= TOKENMETER_NVIDIA_SMI="$work/nvidia-smi")" \
    "held=- limit=-/- slot=- memory=- watts=251.3"

# 10. The same through NVIDIA's library, with the watts worked out from its energy counter (200 W here, where the
#     moment's power reading says 300), what crosses the slot, and memory errors.
if command -v cc >/dev/null; then
    cat > "$work/nvml-more.c" <<'C'
#include <string.h>
#include <time.h>
typedef struct { unsigned long long total, free, used; } mem;
typedef struct { unsigned int gpu, memory; } util;
int nvmlInit_v2(void) { return 0; }
int nvmlDeviceGetCount_v2(unsigned int *n) { *n = 1; return 0; }
int nvmlDeviceGetHandleByIndex_v2(unsigned int i, void **d) { *d = (void *)1; return 0; }
int nvmlDeviceGetMemoryInfo(void *d, mem *m) { m->total = 48ULL << 30; m->used = 30ULL << 30; m->free = m->total - m->used; return 0; }
int nvmlDeviceGetUtilizationRates(void *d, util *u) { u->gpu = 99; u->memory = 61; return 0; }
int nvmlDeviceGetName(void *d, char *s, unsigned int n) { strncpy(s, "NVIDIA RTX 6000 Ada Generation", n); return 0; }
int nvmlDeviceGetTemperature(void *d, unsigned int k, unsigned int *v) { *v = 88; return 0; }
int nvmlDeviceGetPowerUsage(void *d, unsigned int *v) { *v = 300000; return 0; }
int nvmlDeviceGetCurrentClocksThrottleReasons(void *d, unsigned long long *v) { *v = 0x40 | 0x80 | 0x1; return 0; }
int nvmlDeviceGetEnforcedPowerLimit(void *d, unsigned int *v) { *v = 300000; return 0; }
int nvmlDeviceGetPowerManagementDefaultLimit(void *d, unsigned int *v) { *v = 300000; return 0; }
int nvmlDeviceGetTemperatureThreshold(void *d, unsigned int k, unsigned int *v) { if (k != 1) return 3; *v = 92; return 0; }
int nvmlDeviceGetTotalEnergyConsumption(void *d, unsigned long long *v) {
    struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t);
    *v = (unsigned long long)(t.tv_sec * 1000 + t.tv_nsec / 1000000) * 200; return 0;
}
int nvmlDeviceGetCurrPcieLinkGeneration(void *d, unsigned int *v) { *v = 3; return 0; }
int nvmlDeviceGetCurrPcieLinkWidth(void *d, unsigned int *v) { *v = 4; return 0; }
int nvmlDeviceGetMaxPcieLinkGeneration(void *d, unsigned int *v) { *v = 4; return 0; }
int nvmlDeviceGetMaxPcieLinkWidth(void *d, unsigned int *v) { *v = 16; return 0; }
int nvmlDeviceGetPcieThroughput(void *d, unsigned int k, unsigned int *v) { *v = k == 1 ? 1500000 : 2500; return 0; }
int nvmlDeviceGetTotalEccErrors(void *d, unsigned int kind, unsigned int counter, unsigned long long *v) { *v = kind == 0 ? 7 : 1; return 0; }
C
    cc -shared -fPIC -o "$work/libnvidia-ml-more.so.1" "$work/nvml-more.c"
    expect "NVML: reasons, energy, slot, traffic and memory errors" "$(detail "$r" watts=200 TOKENMETER_NVML="$work/libnvidia-ml-more.so.1")" \
        "held=heat+brake limit=300/300 slot=3x4/4x16 memory=61 watts=200 slows=92 in=1500 out=2.5 fixed=7 errors=1"
fi

# 11. An AMD card behind its own two bridges, as they are built: the slot is read at the top of the card (8 lanes of
#     the 16 the card and the port could use), not at the card's own entry, which always says 16. Its power limit
#     was turned down and it draws all of it; its hottest sensor is one degree under where it slows down.
r=$work/amd-more
top="$r/sys/devices/pci0000:00/0000:00:01.1/0000:01:00.0"; own="$top/0000:02:00.0/0000:03:00.0"
mkdir -p "$own/hwmon/hwmon4" "$r/sys/class/drm/card0"
echo 0x1022 > "$r/sys/devices/pci0000:00/0000:00:01.1/vendor"
echo "16.0 GT/s PCIe" > "$r/sys/devices/pci0000:00/0000:00:01.1/max_link_speed"; echo 16 > "$r/sys/devices/pci0000:00/0000:00:01.1/max_link_width"
for d in "$top" "$top/0000:02:00.0" "$own"; do
    echo 0x1002 > "$d/vendor"; echo "16.0 GT/s PCIe" > "$d/current_link_speed"; echo 16 > "$d/current_link_width"
    echo "16.0 GT/s PCIe" > "$d/max_link_speed"; echo 16 > "$d/max_link_width"
done
echo "8.0 GT/s PCIe" > "$top/current_link_speed"; echo 8 > "$top/current_link_width"
ln -s "../../../devices/pci0000:00/0000:00:01.1/0000:01:00.0/0000:02:00.0/0000:03:00.0" "$r/sys/class/drm/card0/device"
echo 98 > "$own/gpu_busy_percent"; echo 44 > "$own/mem_busy_percent"
echo $((20 * GB)) > "$own/mem_info_vram_used"; echo $((24 * GB)) > "$own/mem_info_vram_total"; echo samsung > "$own/mem_info_vram_vendor"
h="$own/hwmon/hwmon4"
echo 250000000 > "$h/power1_average"; echo 250000000 > "$h/power1_cap"; echo 303000000 > "$h/power1_cap_default"
echo 71000 > "$h/temp1_input"; echo 100000 > "$h/temp1_crit"; echo 109000 > "$h/temp2_input"; echo 110000 > "$h/temp2_crit"
echo 1850 > "$h/fan1_input"
expect "AMD: limits, the slot at the top of the card, fan" "$(detail "$r" held=)" \
    "held=heat+power limit=250/303 slot=3x8/4x16 memory=44 watts=250 slows=110 rpm=1850"
expect "AMD behind its bridges: the load still reads" "$(reading "$r")" "None 98 20 24"
