# Tokenmeter

**See how fast your local AI models run, and how many tokens you use.**

Tokenmeter watches the LLM servers on your computer (Kapitsa, oMLX, MTPLX, Splash, vLLM, llama.cpp, LM Studio, Ollama, Lemonade, NInfer, Adamant, Basalt, Strata) and shows their speed, GPU load and memory live, and counts every token they read and write. A Servers page per machine shows what each computer draws and how hard it works. It loads no models itself, so it works however you start your servers.

It runs on **macOS** (menu bar app) and **Linux** (KDE app and Plasma widget).

![Tokenmeter's Monitor on a Mac](docs/images/mac-monitor.png)

## What you get

| | |
|---|---|
| **Monitor:** every server's speed, requests, memory and cache, with live charts. | **Usage:** every token counted by day, model and app, and what it would have cost in the cloud. |
| ![Monitor](docs/images/linux-monitor.png) | ![Usage](docs/images/linux-usage.png) |
| **Performance:** time to first token and writing speed, per model and over time. | **Gizmo:** a mascot that turns your token use into stars, levels and daily missions. |
| ![Performance](docs/images/linux-performance.png) | ![Gizmo](docs/images/linux-gizmo.png) |
| **Servers:** each of your machines' power, CPU and GPU, memory, temperatures, disk and network, and the engines running on it. | **Engines:** add servers on other ports or other machines, and see the engines your other machines run. |
| ![Servers](docs/images/linux-servers.png) | ![Engines](docs/images/linux-engines.png) |

Always one click away, in the Mac menu bar or the Plasma system tray:

| macOS menu bar | KDE Plasma widget |
|---|---|
| ![Menu bar panel](docs/images/mac-menubar.png) | ![Plasma widget](docs/images/linux-widget.png) |

## Install

**macOS** (Apple silicon, macOS 14 or later): download the DMG from [Releases](https://github.com/tokenmeter1/Tokenmeter/releases), or build it with `./build-library-app.sh`. [More →](docs/wiki/Install-macOS.md)

**Linux** (KDE Plasma 6): install the Flatpak from [Releases](https://github.com/tokenmeter1/Tokenmeter/releases), or run the installer from a clone:

```sh
git clone https://github.com/tokenmeter1/Tokenmeter.git
cd Tokenmeter
Linux/install.sh
```

[Step by step for Fedora, Arch, Ubuntu and others →](docs/wiki/Install-Linux.md)

## Get started

1. Start your model server as usual (`llama-server`, `ollama serve`, `kapitsa serve`, LM Studio…).
2. Open Tokenmeter. Servers on their usual ports show up by themselves.
3. Server on another port or another machine? Add it under **Engines**. [How →](docs/wiki/Engines.md)

## Learn more

The [wiki](docs/wiki/Home.md) has everything else:

- [Install on macOS](docs/wiki/Install-macOS.md) and [on Linux](docs/wiki/Install-Linux.md), and [uninstalling](docs/wiki/Uninstall.md)
- [What each page shows](docs/wiki/Features.md)
- [Engines](docs/wiki/Engines.md): supported servers, adding one by hand, servers on other machines
- How-tos: [status endpoint and command line](docs/wiki/Status-Endpoint.md), [proxy mode](docs/wiki/Proxy-Mode.md), [alerts](docs/wiki/Alerts.md), [coding agents](docs/wiki/Coding-Agents.md), [Gizmo](docs/wiki/Gizmo.md), [power readings](docs/wiki/Power.md)
- [Troubleshooting](docs/wiki/Troubleshooting.md) and [building from source](docs/wiki/Development.md)

## Privacy

Everything stays on your computer, unless you switch on sharing with another of your machines. Apart from the servers it watches, Tokenmeter makes one request: once a day it downloads OpenRouter's public price list for the cloud-cost comparison. No accounts, no telemetry, and prompts and replies are never stored.

## License

[Apache License 2.0](LICENSE). Tokenmeter is independent and not affiliated with any of the engines it monitors.
