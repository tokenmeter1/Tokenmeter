# Troubleshooting

## A server doesn't show up

- Is it on its usual port? See the table in [Engines](Engines.md#supported-servers). If not, add it by hand.
- On another machine? It must listen on the network (`--host 0.0.0.0` or similar), not only `127.0.0.1`.
- Does it need an API key? Edit the engine and add the key.

## llama.cpp shows no speed or token counts

Start `llama-server` with `--metrics`.

## Ollama or LM Studio show no speed or tokens

They don't report any. Put a [proxy](Proxy-Mode.md) in front of them.

## Kapitsa shows only totals

Live figures need Kapitsa's control socket, which is in Kapitsa builds after 0.2.33. Older versions show totals from the log.

## Mac: "Tokenmeter can't be opened"

The release DMG is not notarized. Right-click the app › **Open**, or run `xattr -dr com.apple.quarantine /Applications/Tokenmeter.app`.

## Mac: my new build looks like the old one

A running copy keeps running. `pkill -x Tokenmeter`, then open the new build.

## Mac: the build fails with a SwiftUI macro error

You need full Xcode 26 or later, not only the Command Line Tools. `build-library-app.sh` finds Xcode by itself once it's installed.

## Linux: `swift build` fails with "unknown command"

That `swift` is the OpenStack client. See [Install on Linux](Install-Linux.md#2b-from-source).

## Linux: the app says it can't reach the service

While the service isn't running, the window shows **The Tokenmeter service isn't running** in place of its pages. **Start the Service** starts it (with systemd when Tokenmeter was installed that way, else in the background with its output in `~/.local/state/tokenmeter/service.log`), and **Start it when I log in** keeps it that way. Below, the last line of its log says why it stopped. When another program holds its port, it names that program and its process number. **Show the Log** shows the last 40 lines.

The button needs the compiled window, which the Flatpak always has and `Linux/install.sh` builds when CMake, a C++ compiler and Qt 6's development files are there. Opened with Qt's `qml` tool, the screen gives the commands to copy instead. From a terminal:

```sh
systemctl --user status tokenmeter
journalctl --user -u tokenmeter -n 50
systemctl --user restart tokenmeter
```

## Linux: the widget didn't change after an update

Log out and back in so Plasma loads the new version.

## Linux: no GPU load

NVIDIA (through its driver's `libnvidia-ml` library or `nvidia-smi`), AMD (through `/sys/class/drm`) and Intel (through its drivers' files, see [Intel Arc](Intel-Arc.md)) are read. On NVIDIA, check that `nvidia-smi` runs in your terminal. If the Servers page names your NVIDIA card but shows no load or memory, NVIDIA's tools are missing: on Fedora with RPM Fusion's driver, `sudo dnf install xorg-x11-drv-nvidia-cuda`; on Ubuntu, the `nvidia-utils` package that matches your driver.

Integrated graphics are never shown next to an NVIDIA card or a discrete AMD or Intel card.

On an Intel card the load is added up from your own programs on the card, so it reads low or 0% when the inference server runs as another user or in a container under one. The card's clock, power and reasons are still right.

If a figure looks wrong on any card, `scripts/gpu-report.sh` writes what Tokenmeter reads into one file to attach to an issue.

## Linux: a server has no CPU and RAM line

The service sees only your own processes. A server run by another user, or in a container, shows without it.

## Linux: no fans, disk temperature or memory errors under More From This Machine

Each group shows only what the kernel has a file for. Fans need the motherboard's sensor module (run `sudo sensors-detect` from lm_sensors once and load what it finds). A SATA disk's temperature needs `sudo modprobe drivetemp`; NVMe disks need nothing. Memory errors show only with ECC memory and an EDAC driver. The processor clock is missing inside most virtual machines. The waits need a kernel with pressure stall information (`ls /proc/pressure`).

## Linux: no Power figure, or GPU only

See [Power readings](Power.md#opening-the-processors-counters).

## Linux: the window opens at the right size but not in the same place

Tokenmeter's window opens at the size and place you left it, on the Mac and on Linux. On a Wayland session (Plasma's
default) a program can't choose where its window goes, so only the size and whether it was maximized come back, and
KWin places the window. To have KWin put it back where it was:

1. Open the window, right-click its title bar and pick **More Actions > Configure Special Window Settings…**
2. Click **Add Property…** and pick **Position**, then set it to **Remember**.
3. Click **OK**.

On an X11 session the place comes back by itself. If a display was unplugged since and the place is no longer on any
screen, the window opens in the middle of the screen instead (on the Mac too).

## Where the history is kept

Since 0.9.0 the service keeps the logged requests and the agents' replies in one SQLite database, `tokenmeter.db`, in `~/Library/Application Support/Tokenmeter` on the Mac and `~/.local/share/Tokenmeter` on Linux (beside it, `tokenmeter.db-wal` and `tokenmeter.db-shm` are the database's own working files). The service holds the last days in memory and reads the rest when a page asks for it, so it starts in a fraction of a second and uses less than half the memory it did. Sessions that have ended are told once and kept there too. The other history files (usage by day, the Machine Room recording, settings) follow in later versions.

The first start of 0.9.0 moves `requests.jsonl` and `agent-replies.jsonl` into the database, a few seconds for a busy month; Performance and Sessions say **Reading History** meanwhile. Each file goes in whole or not at all, and is then moved to the folder `before-sqlite` beside the database. Nothing reads that folder again: it is a safety net, and you can delete it once you are satisfied (since 0.9.1 Settings › General › Storage says how large it is and has **Delete Them**, as does `tokenmeter storage remove-old`). A file that can't be read stays where it is, is named in the service's log, and is tried again at the next start.

You can look at the database with any SQLite tool, read-only while the service runs: `sqlite3 -readonly tokenmeter.db "SELECT m, COUNT(*) FROM requests GROUP BY m"`. The columns have the short names the lines in the old files had.

Since 0.9.1 Settings › General › **Storage** shows how much each kind takes and for how long it is kept, and exports the requests or the agent reports as a file ([more](Features.md#settings)).

## Moving the history to another machine

Since 0.9.1. On the machine that has the history, press **Copy the History to a Folder** in Settings › General › Storage, or run `tokenmeter storage copy`. It writes a folder `Tokenmeter-history-<date>` in Downloads with the database as it is at that moment, the other history files (usage by day, machine history, the Machine Room recording) and a `manifest.json` that says what it is. It holds no settings, keys or mesh membership.

Take the folder to the other machine, stop Tokenmeter's service there (`systemctl --user stop tokenmeter` on Linux; on the Mac quit Tokenmeter and run `launchctl bootout gui/$(id -u)/io.github.tokenmeter1.tokenmeter.service`), and run:

```
tokenmeter storage take ~/Downloads/Tokenmeter-history-2026-11-30
```

Then start the service again (`systemctl --user start tokenmeter`; on the Mac, open Tokenmeter). The copy takes the place of that machine's own history, which moves to the folder `before-take` beside the database in case you want it back; the two are not merged. A copy made by a later version than the one taking it is refused: update that machine first. `take` refuses while the service runs.

## "This history was written by a later version"

There is no way back to a version before 0.9.0 on a machine whose history is in the database: an earlier version doesn't know the database and would start with an empty history (the old files in `before-sqlite` end at the moment of the move). And a version that finds a database laid out by a later one stops with this message instead of writing to it. Install the later version again. Updates through the [mesh](Mesh.md) only ever go forward.

## Still stuck?

Open an [issue](https://github.com/tokenmeter1/Tokenmeter/issues) with your OS, the engine and what `tokenmeter status` prints.
