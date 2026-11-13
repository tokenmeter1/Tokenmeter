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

```sh
systemctl --user status tokenmeter
journalctl --user -u tokenmeter -n 50
systemctl --user restart tokenmeter
```

## Linux: the widget didn't change after an update

Log out and back in so Plasma loads the new version.

## Linux: no GPU load

Only NVIDIA (through `nvidia-smi`) and AMD (through `/sys/class/drm`) are read. On NVIDIA, check that `nvidia-smi` runs in your terminal.

## Linux: a server has no CPU and RAM line

The service sees only your own processes. A server run by another user, or in a container, shows without it.

## Linux: no Power figure, or GPU only

See [Power readings](Power.md#opening-the-processors-counters).

## Still stuck?

Open an [issue](https://github.com/tokenmeter1/Tokenmeter/issues) with your OS, the engine and what `tokenmeter status` prints.
