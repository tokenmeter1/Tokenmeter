# Targets

Since 0.8.84 you can say what good is for a model, and Tokenmeter tells you when it stops being good. [Insights](Features.md) learns what is *usual*; a target says what is *acceptable*:

> First token under 2 s for 95% of requests, over 7 days.

A target is judged only on requests that already happened (the request log) and on Tokenmeter's own polling of the server. Nothing is sent to an engine to test it.

## What a target can be

| Figure | Direction | Example | Measured from |
| --- | --- | --- | --- |
| Time to first token | under | 2 s for 95% | The client's wait when the [Engine Proxy](Proxy-Mode.md) or an agent reporter timed it, else the engine's own |
| Writing speed | over | 25 tok/s for 90% | The engine's tokens a second for the request |
| Whole request | under | 60 s for 95% | The client's whole wait where known, else the engine's |
| Successful requests | over | 99% | How the request ended: an error or a timeout misses; a client going away isn't counted |
| Server answering | over | 99.5% of the time | Tokenmeter's own polling, noted every 15 s |

A target is about one model on one server, every model on a server, or (since 0.8.93) every server of a machine, over 1, 7 or 30 days (7 by default). It lives on the machine that serves the model: that machine's service judges it once a minute and alerts with no window open, so a [DGX Spark](DGX-Spark.md) watches its own.

Only requests with their own figures count. Engines that report totals between two readings (some vLLM and llama.cpp setups) give rows that can't be judged one by one; they are left out and the target says so: "judged on 412 of 520 requests". With no requests yet it says "Nothing to judge yet", never a green tick.

## Error budget and burn rate

A 95% target lets 5% of the window's requests miss: that is its **budget**. The **burn rate** is the share missing now divided by the share allowed, so a burn of 1 spends the budget exactly by the end of the window.

| State | When | Alert |
| --- | --- | --- |
| Burning fast | Burn at least 14 over the last hour, and still over the last 5 minutes | Critical: at this pace a week's budget is gone in about 12 hours |
| Burning steadily | Burn at least 3 over the last 6 hours, and still over the last 30 minutes | Warning: gone in about 2 days |
| Budget used up | Over the whole window | Warning, once: every miss from now breaks the target |

The short window means the alert clears soon after things recover, and the all clear goes out. Local machines are quiet, so each rule waits for at least 20 requests (or 20 minutes watched) in its long window; below that the target says "too few to judge". Each target can be told not to alert (`tokenmeter targets alert <id> off`).

The alerts go wherever [your alerts go](Alerts.md): the desktop, ntfy, email, webhooks, Pushover, Gotify, within the rate limit and through the mesh's sender.

## In the apps

**Insights › Targets** (Mac and KDE, since 0.8.85) lists each target with its sentence, the budget left as a bar, the burn over the last hour and 6 hours, what it says ("93.2% under 2 s, judged on 412 of 430 requests"), the latest misses with their model and client, and switches to alert or remove it. The tab's count is the targets burning now.

![Insights › Targets on KDE](../images/linux-targets.png)

**Add Target** picks the server and model from what the request log has seen, the figure, its value and share, and the window. Since 0.8.93 the Server menu lists every machine of the [mesh](Mesh.md) with its servers ("localhost:8080 on studio"), an **All Servers** choice per machine, and **All Servers on Every Machine**. A target picked on another machine is sent to it and kept there, so that machine still judges it and alerts with no window open; its row says "on studio" and its switches change it there. All Servers on Every Machine adds one target on each machine that answers, about every server it has, and says on how many it was added. Machines added under Other Machines but not in the mesh are listed with a note: their targets are set on them. Two buttons help before adding, and neither changes anything:

- **Start From Normal** fills in the value the last week's requests suggest: their slowest 5% plus 25% for a time, less 25% for a speed. With fewer than 20 requests that have their own figure it says there is no normal yet.
- **Check Against Last Week** replays the target day by day over the last 7 days: "Would have met it on 5 of 6 days with requests; missed most on Tuesday 14:00 (10 of 30 missed)." A target that would have failed every day is too tight; one that never comes close may be too loose.

For every machine, Start From Normal takes the loosest of the machines' normals (so none starts out missing) and Check Against Last Week says a line per machine.

The [web dashboard](Mesh.md#the-web-dashboard) shows the targets on its Insights page, read only. Ask an agent through [MCP](MCP-Server.md) and the `insights` tool's answer ends with the targets too.

## From the command line

```
tokenmeter targets                                          the targets and how each stands, and the servers seen
tokenmeter targets add first-token 2 --server localhost:8080 --model qwen3.6-27b
tokenmeter targets add speed 25 --server localhost:8080 --percent 90 --days 30
tokenmeter targets add up --server localhost:8080           server answering 99.5% of the time
tokenmeter targets normal first-token --server localhost:8080 --model qwen3.6-27b
                                                            Start From Normal: the slowest 5% of the last week, plus 25%
tokenmeter targets alert <id> off                           tokenmeter targets remove <id>
tokenmeter targets add up --server localhost:8000 --machine spark      on another machine of the mesh
tokenmeter targets add success --machine all                every server on every machine of the mesh
```

## For Grafana

`/metrics` has two lines per target:

```
tokenmeter_target_budget_remaining{target="…",server="localhost:8080",model="qwen3.6-27b",figure="firstToken"} 0.6
tokenmeter_target_burn_rate{target="…",server="localhost:8080",model="qwen3.6-27b",figure="firstToken",window="1h"} 2.4
```

with `window` 5m, 30m, 1h and 6h. `GET /targets` has the targets with their status, and viewers of the web dashboard may read it.
