# Tokenmeter wiki

Tokenmeter watches the LLM inference servers on your computer, shows how fast they run, and counts the tokens they read and write. This wiki has the details the [README](../../README.md) leaves out.

## Getting it

- [The latest release](https://github.com/tokenmeter1/Tokenmeter/releases/latest): the Mac DMG, the Linux tarballs and Flatpak, and the service alone for every platform
- [Install on macOS](Install-macOS.md): the DMG, or building with the script
- [Install on Linux](Install-Linux.md): the Flatpak, or `install.sh` on Fedora, Arch, Ubuntu and others
- [Intel Arc](Intel-Arc.md): Arc cards and Core Ultra graphics on Linux, what is read and how to send a report
- [NVIDIA DGX Spark](DGX-Spark.md): the service alone on a Spark (or another machine without a desktop), watched from your Mac or PC
- [Windows](Windows.md): the service alone on a Windows PC (since 0.8.11), built with Swift for Windows and watched from your Mac or Linux desktop
- [Uninstall](Uninstall.md)

## Using it

- [What each page shows](Features.md): Monitor, Insights, Servers, Why Is It Slow? and Dig Deeper, Usage, Performance, Sessions, Tuning Lab, Gizmo, Machine Room, menu bar and widget, Settings
- [Engines](Engines.md): the servers Tokenmeter finds, adding one by hand, watching another machine

## How-tos

- [The mesh](Mesh.md): putting your machines together, letting one in, removing one, installing on another machine and updating them all
- [Status endpoint and the `tokenmeter` command](Status-Endpoint.md): JSON, Prometheus, a Grafana board to import, the OpenTelemetry export, status bars, other machines
- [the Engine Proxy](Proxy-Mode.md): name the app behind each request, and count tokens for servers that report none
- [The MCP Proxy](MCP-Proxy.md): time every tool call of a coding agent's MCP server, for any agent
- [Alerts](Alerts.md): a notification when a server stops or memory runs out
- [Targets](Targets.md): say what good is per model (first token under 2 s for 95% of requests) and get told when it burns its budget
- [Spend](Spend.md): what each key and model spent (as LiteLLM reports it) and would cost in the cloud, hour by hour
- [Coding agents](Coding-Agents.md): count an agent's requests under its own name
- [MCP server](MCP-Server.md): let a coding agent ask which server is free, why one is slow, and what its last session cost
- [Sharing a snapshot](Sharing.md): share cards of the Machine Room, a model's speed, a machine or a server, with what never goes on one
- [Gizmo](Gizmo.md): stars, levels, missions, the wardrobe, specialties, the Machine Cup and one Gizmo across your machines
- [Power readings](Power.md): watts and tokens per watt-hour, and opening them up on Linux

## Help and development

- [Contributing and philosophy](Contributing.md): the six principles behind every feature, and how to check a change against them
- [Troubleshooting](Troubleshooting.md)
- [Building from source, releases, and adding an engine](Development.md)
