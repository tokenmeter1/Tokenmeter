# Power readings

Tokenmeter shows what the computer draws while a model works, and the tokens each watt-hour buys (Monitor's Power figure, and Performance's tokens per watt-hour and server energy).

## Mac

The chip's energy counters (CPU, GPU and neural engine), read through macOS's IOReport library. Apple silicon only, and no administrator rights needed. IOReport has no public interface, so if a macOS update changes it, the power figures disappear and everything else keeps working. The display, memory and drives are not counted.

The Servers page also shows **Whole Machine** under More From This Machine: what the Mac's own power controller (the SMC) says the whole computer draws, with memory, drives, fans and a built-in screen. It is read without administrator rights and nothing is written to the controller. Energy today, cost and tokens per watt-hour still use the chip's figure, so they stay comparable with earlier days. The same controller gives each fan's turns a minute, and IOReport gives the clock each core and the graphics chip ran at. If a Mac has no such sensor, or a newer chip lays its clock steps out differently, those figures are left out.

## Linux

- **Graphics cards:** NVIDIA's library (`libnvidia-ml`) or `nvidia-smi` for NVIDIA; the card's `hwmon` power sensor for AMD; the card's `hwmon` energy counter for Intel's Arc cards. Where NVIDIA's library keeps an energy counter, the watts are worked out from it (energy over the time between two readings), which is exact where a power reading is one moment's.
- **Processor:** the kernel's energy counters in `/sys/class/powercap` (AMD processors use the same `intel-rapl` names).

Power shows when at least one of the two can be read.

### Opening the processor's counters

Most kernels let only root read them, because precise readings can leak what other programs compute. Without them the figure counts the graphics cards only. If that trade is fine on your machine, this opens them until the next restart:

```sh
sudo chmod o+r /sys/class/powercap/intel-rapl:*/energy_uj
```

To keep them open across restarts:

```sh
echo 'z /sys/class/powercap/intel-rapl:*/energy_uj 0444 root root -' | sudo tee /etc/tmpfiles.d/tokenmeter-power.conf
```
