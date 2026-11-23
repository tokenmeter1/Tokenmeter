# Intel Arc

On Linux, Tokenmeter reads Intel's graphics cards and the Arc graphics inside Core Ultra processors: their clock, power, what holds them back, and what each inference server does on them. Nothing needs root.

> Nobody has tried this on a real Intel card yet. It was built from the Linux kernel's `i915` and `xe` drivers and tested with stand-ins (a made-up Arc A770, Arc B580 and Core Ultra). If you have one, please run `scripts/gpu-report.sh` (below) and [open an issue](https://github.com/tokenmeter1/Tokenmeter/issues) with the file, whether the figures look right or wrong.

## Cards

| Card | Memory | Driver |
|---|---|---|
| Arc A770, A750, A580, A380, A310 and the mobile and Pro A-series | 4 to 16 GB | `i915` (or `xe` if you chose it) |
| Arc B580, B570 | 12 GB, 10 GB | `xe` |
| Arc Pro B50, B60, and the dual B60 boards | 16 GB, 24 GB, 2 × 24 GB | `xe` |
| Arc graphics inside Core Ultra processors (Meteor Lake, Lunar Lake, Arrow Lake, Panther Lake) | shares the computer's | `i915` or `xe` |
| Data Center GPU Flex and Max | 6 to 48 GB | `i915` or `xe` |

Any other card these two drivers run is read the same way. A board with two B60s shows as two cards.

## What shows

- **Name:** from the system's list of PCI names (`pci.ids`, in the `hwdata` package, which most distributions install). Without the list the card is called "Intel Arc Graphics".
- **Clock:** the clock the card runs at now.
- **What holds it back:** the driver's throttle reasons. Heat, the power limits (PL1, PL2, PL4 and the current limits) and the power supply's brake show as on other cards.
- **Power:** watts worked out from the card's energy counter between two readings, with its power limit against the one it shipped with. Graphics inside a processor have no counter of their own.
- **Temperature and fan:** on kernels whose driver has them (they arrived in stages from Linux 6.12 on).
- **Slot:** the PCIe generation and lanes, read at the top of the card. An Arc card's own entry reports a placeholder (2.5 GT/s, one lane), which is not its real link.
- **Memory size:** asked of the driver once, through the card's render node (`/dev/dri/renderD*`).
- **Load and memory in use:** see below.
- **Each server's share:** the processes table on the Servers page shows the share of the card's time and the graphics memory of each inference server, counting the programs it started (Ollama's runner, for one).

## Load and memory in use

Intel's drivers give a card's total load and memory in use only to root. What they give everyone is each program's own share (the `drm-` lines in `/proc/<pid>/fdinfo`). So Tokenmeter adds up the programs it can read, which are those of the user its service runs as:

- An inference server you started yourself is counted, together with your desktop and anything else of yours on the card.
- A server run by another user, by root, or in a container under another user is not counted. The load then reads low, or 0% while the card works.

A card's load is its busiest kind of engine's (compute, render, video), since they run side by side. While the card sleeps and no program is on it, the load reads 0%.

If you run servers as another user, run the service as that user too, or accept that the card's clock, power and reasons are right and its load is not.

## Graphics inside a processor

They share the computer's memory, so they show like a Mac's GPU: **Memory in Use by the GPU (shared)**, measured against the computer's memory, with no size of their own and no slot. Next to an NVIDIA card or a discrete AMD or Intel card they are left out.

## Engines

Intel cards run llama.cpp (SYCL or Vulkan builds), Ollama (Vulkan), OpenVINO Model Server and vLLM. Tokenmeter reads llama.cpp, Ollama and vLLM as on any other card; see [Engines](Engines.md).

## Not read

- **Intel on Windows or macOS:** Tokenmeter has no Windows build, and Macs with Intel graphics show only load and memory.
- **Level Zero:** Intel's own library is not loaded. The kernel gives the same figures directly, and loading the library would add its whole runtime to a service that is meant to stay small.
- **Memory errors:** the drivers publish none without root.

## Send a report

```sh
scripts/gpu-report.sh
```

writes `tokenmeter-gpu-report.txt` in the folder you are in: the files Tokenmeter reads for each card, the per-program accounting of your programs on the cards, `nvidia-smi`'s answers if there is one, and what the running service reports. It only reads and needs no root. Run it while a model is answering, read the file, and attach it to an issue. It works for NVIDIA and AMD cards too.
