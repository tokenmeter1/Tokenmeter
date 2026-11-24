# Tokenmeter

**See how fast your local AI models run, and how many tokens you use.**

Tokenmeter watches the LLM servers on your computer (Kapitsa, oMLX, MTPLX, Splash, vLLM, SGLang, TensorRT-LLM, llama.cpp, LM Studio, Ollama, Lemonade, NInfer, Adamant, Basalt, Strata, and the LiteLLM proxy in front of them or of cloud models) and shows their speed, GPU load and memory live, and counts every token they read and write. A Servers page per machine shows what each computer draws and how hard it works, and tells you why a model is slow. A Tuning Lab measures what a setting change really did. It loads no models itself, so it works however you start your servers.

It also hears from your coding agents (oh-my-pi, Claude Code, Codex, GitHub Copilot CLI, Mistral Vibe, Pi, OpenCode, OpenClaw, Hermes Agent, DeepSeek Harness), so each request is counted under the agent that made it.

It runs on **macOS** (menu bar app) and **Linux** (KDE app and Plasma widget).

![Tokenmeter's Monitor on a Mac](docs/images/mac-monitor.png)

## What you get

### Monitor

Every server's speed, requests, memory and cache, with live charts.

![Monitor](docs/images/linux-monitor.png)

### Insights

What Tokenmeter notices on its own: each model against its own normal, what the engines report, forecasts of memory and queues running out (scored afterwards, so you can see how often they hold), a history of every restart, new version and model change, and how much of each engine it can actually see, with the steps that would show more. Every figure carries a dot for how it is known: reported, timed, calculated, inferred or declared.

![Insights forecasts](docs/images/linux-insights-forecasts.png)

![Insights visibility](docs/images/linux-insights-visibility.png)

### Usage

Every token counted by day, model and app, and what it would have cost in the cloud.

![Usage](docs/images/linux-usage.png)

### Servers

Each of your machines' power, CPU and GPU, memory, temperatures, disk, and the engines running on it. Its network card shows each interface against its link speed, the round trip and jitter to your other machines, and prefill offload.

![Servers](docs/images/linux-servers.png)

### Why Is It Slow?

Plain findings on what is slowing your models down and one thing to try, with **Explain** to have a local model put them in plain words.

![Why Is It Slow?](docs/images/linux-doctor.png)

### Dig Deeper

Your slowest requests, where each one's extra seconds went, and what the machine was doing at the time.

![Dig Deeper](docs/images/linux-dig-deeper.png)

### Performance

First token and writing speed per model, speed over time, and before and after a change you marked.

![Performance over time](docs/images/linux-performance-history.png)

### Sessions

A coding agent's session as a story: model time, tool time, waiting for you, and each task's energy.

![Sessions](docs/images/linux-sessions.png)

### Tuning Lab

The same batch test before and after you change a server setting, with suggestions and best profiles.

![Tuning Lab](docs/images/linux-tuning-lab.png)

### Machine Room

Your machines as an isometric campus. A tower for each machine shows its load, and its fan spins faster the harder it works. Along each machine's front edge, a field of solar panels is its processor, one panel per core lit with that core's load (Apple P and E cores tinted apart, AMD X3D chiplets beside a pink 3D V-Cache battery), and a wind farm is each graphics card, every turbine a few GPU cores turning with the card's load. Each loaded model is a building, a lit workstation is a request being answered, parcels queue on the road, pink prompts come in past them and blue tokens stream out. With oMLX's Prefill Accelerator, the helper machine has a lime building and lime tiles run to the model it reads prompts for. A live feed beside it says what just happened, and Gizmo walks the roads and says what it finds at each door. Zoom in with the buttons in the corner (Ctrl and the scroll wheel on Linux, a pinch on a Mac) and drag or use the arrows to look around; labels step aside so they never cover each other.

![The Machine Room campus, live](docs/images/linux-machine-room-campus.gif)

**Prefill offload with oMLX.** oMLX's Prefill Accelerator lets a second machine (another Mac, or an NVIDIA machine running oMLX's CUDA helper) read the first layers of each long prompt. It sends what they made back as it goes, and the Mac reads the rest and writes the answer. Tokenmeter shows this wherever it happens:

- **Machine Room:** the helper gets a lime building on its own machine's plot. While it reads a prompt, lime tiles run from its door along the roads to the model it helps, as many and as fast as the prompt tokens read a second. The model's label says "prefill via forge". Point at the tiles for the helper's graphics card, link, layers and last prompt, or click them for its drawer.
- **Monitor and Servers:** the server card says which helper it is offloaded to and how many layers it reads. Each machine card and the server page's Network card show the helper's traffic: "Prefill helper → studio ↑ 214 MB/s" on Linux, from the byte counts the kernel already keeps for the helper's connections.
- **Why Is It Slow?:** says when a helper ran out of graphics memory, stopped helping, is missing the model's files, or is on Wi-Fi.

Tokenmeter only reads traffic that already flows and never sends anything to measure the network. oMLX doesn't report how long each part of a prompt took on each machine, so that split isn't shown.

![A prefill helper on Forge reading prompts for the Studio, live](docs/images/linux-machine-room-prefill-offload.gif)

Click a building for everything it reports.

![A building's drawer](docs/images/linux-machine-room-drawer.png)

Double-click it to go inside and watch couriers carry each request to a desk, stop at the prompt cache, and carry each answer out.

![Inside a building, live](docs/images/linux-machine-room-inside.gif)

The **Activity** tab shows the same state as one lane per model.

![The Activity lens](docs/images/linux-machine-room-activity.png)

The **Topology** tab is who talks to what, as observed in the last day: clients, proxies, engines and models, each line saying how it is known. Nothing is drawn only because two things share a machine.

![The Topology lens](docs/images/linux-machine-room-topology.png)

The **Performance** tab puts every building and machine on shared scales.

![The Performance lens](docs/images/linux-machine-room-performance.png)

The bar under the room replays the last 24 hours.

![Replaying the Machine Room](docs/images/linux-machine-room-replay.png)

Drag a building or a connected machine onto another and the two trade places.

![Dragging a building onto another](docs/images/linux-machine-room-layout.png)

### Gizmo

An android mascot, the same one that walks the Machine Room, that turns your token use into stars, levels, missions, streaks and a wardrobe. It is the same Gizmo on all your connected machines.

![Gizmo](docs/images/linux-gizmo.png)

It also earns titles for working well, and your machines play each other for a weekly Machine Cup.

![Gizmo specialties and Machine Cup](docs/images/linux-gizmo-specialties-cup.png)

### Engines

Add servers on other ports or other machines, and see the engines your other machines run.

![Engines](docs/images/linux-engines.png)

### Menu bar and widget

Always one click away, in the Mac menu bar or the Linux notification area (an icon that starts at login, plus an optional Plasma widget).

![Menu bar panel on macOS](docs/images/mac-menubar.png)

![Plasma widget on Linux](docs/images/linux-widget.png)

### Coding agents

A coding agent can report every request it makes, so Tokenmeter knows which agent asked, how long the first token took, and the agent's tasks, tools, retries and compaction for the Sessions page. Reporters are included for **oh-my-pi, Claude Code, Codex, GitHub Copilot CLI, Mistral Vibe, Pi, OpenCode, OpenClaw, Hermes Agent and DeepSeek Harness**, and any other agent or script can report in the same format. [What each one sends →](docs/wiki/Coding-Agents.md)

Your agents can ask it too: Tokenmeter is an [MCP server](docs/wiki/MCP-Server.md) that tells an agent which server is free, why one is slow, what Insights noticed, and what its last session cost in time and energy.

## Install

**macOS** (Apple silicon, macOS 14 or later): download the DMG from [Releases](https://github.com/tokenmeter1/Tokenmeter/releases), or build it with `./build-library-app.sh`. The app installs Tokenmeter's service, which does the watching (counting, proxies, agent reports, MCP, alerts) whether the window is open or not, as on Linux. A Mac without a screen takes the service package alone. [More →](docs/wiki/Install-macOS.md)

**Linux** (KDE Plasma 6): install the Flatpak from [Releases](https://github.com/tokenmeter1/Tokenmeter/releases), or run the installer from a clone:

```sh
git clone https://github.com/tokenmeter1/Tokenmeter.git
cd Tokenmeter
Linux/install.sh
```

[Step by step for Fedora, Arch, Ubuntu and others →](docs/wiki/Install-Linux.md)

**NVIDIA DGX Spark** and other machines without a desktop: `install.sh --service-only` runs the service alone, and your Mac or PC shows it as another machine. [More →](docs/wiki/DGX-Spark.md)

**Intel Arc** cards and the Arc graphics in Core Ultra processors are read on Linux, next to NVIDIA and AMD: clock, power, what holds the card back, and each server's share of it. It is untested on real cards, so reports are welcome. [More →](docs/wiki/Intel-Arc.md)

## Get started

1. Start your model server as usual (`llama-server`, `ollama serve`, `kapitsa serve`, LM Studio…).
2. Open Tokenmeter. Servers on their usual ports show up by themselves.
3. Server on another port or another machine? Add it under **Engines**. [How →](docs/wiki/Engines.md)
4. The window opens on **Welcome**, which says what goes where and walks you through the rest: this machine, your other machines, who is calling, and alerts. Press **⌘K** (Ctrl K on Linux) to jump to any model, machine, page or setting.

## Learn more

The [wiki](docs/wiki/Home.md) has everything else:

- [Install on macOS](docs/wiki/Install-macOS.md) and [on Linux](docs/wiki/Install-Linux.md), and [uninstalling](docs/wiki/Uninstall.md)
- [What each page shows](docs/wiki/Features.md): Monitor, [Insights](docs/wiki/Features.md#insights), Servers, [Why Is It Slow?](docs/wiki/Features.md#why-is-it-slow) and [Dig Deeper](docs/wiki/Features.md#dig-deeper), Usage, Performance, [Sessions](docs/wiki/Features.md#sessions), [Tuning Lab](docs/wiki/Features.md#tuning-lab), [Machine Room](docs/wiki/Features.md#machine-room)
- [Engines](docs/wiki/Engines.md): supported servers, adding one by hand, servers on other machines
- How-tos: [the mesh](docs/wiki/Mesh.md), [status endpoint and command line](docs/wiki/Status-Endpoint.md), [proxy mode](docs/wiki/Proxy-Mode.md), [alerts](docs/wiki/Alerts.md), [coding agents](docs/wiki/Coding-Agents.md), [MCP server for agents](docs/wiki/MCP-Server.md), [Gizmo](docs/wiki/Gizmo.md), [power readings](docs/wiki/Power.md)
- [Troubleshooting](docs/wiki/Troubleshooting.md) and [building from source](docs/wiki/Development.md)

## Privacy

Everything stays on your computer, unless you switch on sharing with another of your machines. Apart from the servers it watches, Tokenmeter makes one request: once a day it downloads OpenRouter's public price list for the cloud-cost comparison. No accounts, no telemetry, and prompts and replies are never stored.

## License

[Apache License 2.0](LICENSE). Tokenmeter is independent and not affiliated with any of the engines it monitors.
