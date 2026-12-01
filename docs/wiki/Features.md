# What each page shows

Each engine fills in what it reports, and a card or table leaves out what its engine doesn't. Linux shows the same pages unless noted.

## Colours

A colour means the same thing on every page, and it is the Machine Room's meaning:

| Colour | Means | Where you see it |
| --- | --- | --- |
| **Violet** | A request being answered | Busy slots, the reply part of a request, tokens a second, the graphics card at work |
| **Blue** | Data moving and a model loading | The prompt part of a request, a server that is loading, the processor, what came from the cache (paler) |
| **Green** | Healthy | Online, not throttling, normal memory pressure, a change that made things better, a cache hit |
| **Amber** | Wants attention | A warning, a slow request, a noisy test run, a retry, a server that is stopping |
| **Red** | Serious | A failure or an error, critical pressure or heat, throttling, a nearly full disk, a change that made things worse |
| **Grey** | Not running, or not known | A server or machine that doesn't answer, time spent waiting in line or waiting for you |
| **Lime** | A prefill helper at work | oMLX's Prefill Accelerator: the helper's building and the tiles it sends, its line on the Network card |
| **Teal** | A coding agent's tools | In the Machine Room: the workshop of MCP servers on a machine and the tool calls on their way to it |

Nothing that is fine is drawn in amber or red, and a chart never gives a line green, amber or red just to tell it apart: lines that stand for no state take blue, violet, pink and paler shades of them. Every page wears the Machine Room's colours on the Mac and on KDE, whatever your system appearance or Plasma colour scheme: the navy ground, its panels, ink-coloured text and the Room's blue for what is chosen. Only the Plasma widget follows the Plasma theme (Plasma draws its pop-up), with a deeper shade of each state colour on a light one. Gizmo's stars and awards keep their own colours.

## Welcome

![Welcome](../images/linux-welcome.png)

A new install opens on **Welcome**. It says what Tokenmeter is for: its service runs on each machine that serves models or runs coding agents, the machines form a [mesh](Mesh.md), and the window on any of them shows them all. So the service goes on every inference server and wherever agents run.

Under that are the five things that make it useful, each ticking itself off once it is true:

- **This computer** (or **This Mac**): the service running and starting at login, and servers found.
- **Your other machines**: the machines in the mesh. While there are none it names the machines running Tokenmeter it heard on your network, or a machine waiting to be let in, and its button opens the Mesh page.
- **Who is calling**: an agent or an Engine Proxy telling it who the requests come from (Connect an Agent opens [its guided setup](Coding-Agents.md)).
- **Alerts**: what to be told about, on this desktop and on your phone (ntfy).

Each open step has a button that goes there, the next one lit, and Gizmo says what to do next. **Close Welcome** takes its row out of the sidebar, and it leaves by itself once all five are done; from then on the window opens on the Monitor. Settings › General › **Show Welcome** brings it back, as does Show Welcome in the command palette. (Before 0.7.12 the checklist was a card at the top of the Monitor.)

### Gizmo's tour

![Gizmo's tour, step 3](../images/linux-welcome-tour.png)

Since 0.9.5 Welcome opens with Gizmo's tour: a picture he builds in three steps, each saying **why it is done this way**, the **ports in and out**, and **what Tokenmeter keeps and never keeps**. Tokenmeter takes the numbers and the names, never what is said.

1. **Agent reporter.** A hook inside the coding agent writes events (model, tokens, tools and their times) to `~/.tokenmeter/reports/<agent>.jsonl`: a file, no port. An agent in Docker or a VM sends them to the service's port (7733). Never kept: prompts, replies, tool arguments and output.
2. **Engine Proxy.** The agent calls the proxy, one port up from the server's (127.0.0.1:8081 for a llama.cpp on 8080, 11435 for Ollama), which passes each request and its reply on unchanged and reads only the usage numbers and timings off the reply. Closed to Docker and VMs until you open it.
3. **MCP Proxy.** An MCP server gets its own proxy on a port from 9100 to 9199 (a local command gets `tokenmeter mcp-wrap`, no port). It notes each tool call's name, wait, size and whether it failed, never its arguments or results, so a slow tool isn't taken for a slow model.

The ports shown are this machine's: its server's, the proxy that is there or the one that would be made. Each step's button does it here (Install the Reporter, Make the Engine Proxy, Route *server* Through the MCP Proxy) and a step already done ticks itself off. **Show Me My Setup** at the end opens the [Setup page](#setup). **Skip the Tour** puts it away; Replay the Tour on the Setup page, or Take Gizmo's Tour in the command palette, brings it back.

## Setup

![Setup](../images/linux-setup.png)

**Setup** (in the sidebar's App section) draws how the coding agents of this machine reach their models and their tools, as Tokenmeter sees it now: each agent with its reporter (a dotted line to the service when it reports), each model server it called today with the Engine Proxy in the middle or not, and each MCP server in its settings with the MCP Proxy in the middle or not. Apps that only an Engine Proxy named get a row too. A line Tokenmeter isn't on is drawn in amber round the proxy that would be there, with the port it would take.

The cards under it say what to improve first, each with its button: install a reporter, **Make the Engine Proxy** (on the next free port after the server's; then point the agent at it, and the card offers its address to copy), **Route Through the MCP Proxy** (changes the agent's settings file, with Undo on the Agents page). An amber dot on the Setup row says something could be better. The picture is read again every 5 seconds while the page is open, so a change shows by itself. Nothing is sent to test a line: only what already passes by is read.

With more than one machine in the [mesh](Mesh.md), the picker shows another member's setup, read through the mesh; its buttons are left off, since they would change this machine. `GET /setup/map[?machine=<id>]` answers the same, and `POST /setup/fix` does a button.

## Monitor

![Monitor](../images/mac-monitor.png)

- **Summary bar:** servers online, total throughput, tokens generated, prompt tokens, active and deferred requests, GPU load and memory, and power where it can be read.
- **Charts:** GPU load and throughput per server over the last five minutes (refreshed every two seconds), the last hour or the last 24 hours (one point a minute, kept across launches). Hover to read the values at a moment. While no server runs and nobody looks (the window shut or minimised, the widget folded), Tokenmeter rests: it refreshes every ten seconds and is back at two the moment a window opens or a server starts.
- **Token river:** the throughput chart's **River** switch (Lines stay the default) shows the same span as stacked bands: tokens written a second above the line, tokens read below it, each band's cached reads hatched in a lighter shade, so you see a surge and where it came from. Stack by **Server**, **Machine**, **Model** or **Agent**. Reads come from the prompt and cached counters a server already reports (a server that counts no prompt tokens shows nothing below the line). Agents are named from requests that came through the [Engine Proxy](Proxy-Mode.md) or an agent report; the rest is *Not named*. A **surge** is marked where the flow rose to three times its usual level (the median of the ten minutes before, at least 20 tok/s). Surges close together share one label, such as *3 surges, up to 12.5×*, so the labels never overlap; hover a mark for each one. On KDE the river only repaints when it changed, and at most every ten seconds while nothing flows. The web viewer's Monitor has it too.
- **A card per server:** generation and prompt speed, active and waiting requests, tokens generated and read, uptime, requests served, a throughput sparkline, slots, Metal memory against its budget, KV cache in use and prompt-cache hit rate. Each server keeps its own colour, shared with its line in the throughput chart. Drag cards to reorder them; the order is remembered.
- **More on a card, where the engine measures it:** time to first token (typical and slow), queue wait, average prompt speed, batch size, draft acceptance, preemptions, peak context, how requests ended, and the engine's own memory and heat warnings.
- **Recent requests** (Kapitsa): prompt, cache, time to first token, read and write speed, finish reason and the client that sent it.
- **Named requests:** the requests the [proxy](Proxy-Mode.md) and [coding agents](Coding-Agents.md) put a name to.
- **Agents Live** (since 0.8.53, Mac, KDE and the web dashboard; replaces the Coding Agents card): the tool calls and model requests your [coding agents](Coding-Agents.md) are running now, on top with their time ticking, then the latest that ended. Since 0.9.4 it covers every machine of the mesh, asked for each second while the card is shown, with a **Machine** column: the container, VM or computer the agent runs in, or the member whose Tokenmeter saw it. A tool call shows from the moment the agent's reporter or the [MCP Proxy](MCP-Proxy.md) saw it asked. A call running longer than that tool's p90 this week (with 10 calls or more), else longer than 30 s, turns amber. Each row says where it ran (the MCP server, the agent's own, or the model's server), how it ended (failed, ok, or for a model request how many tools it asked for and its first token), and who saw it; a call both the reporter and the MCP Proxy saw is shown once. Pick one agent, show only failed and late calls, or pause the list to read it. Click a row to open its task's [Trace](#trace) on the Sessions page. `GET /agents/live` answers the same; it is kept in memory only.
- **Other machines:** a card for each machine added in Settings, with its GPU, memory, speed and servers. Its servers get cards in the grid with a badge naming the machine, and its saved engines join the Engines list, marked as remote and read-only. See [Engines](Engines.md#showing-a-whole-other-machine).
- **System:** available memory, memory pressure and swap, and the Network card: what each network card carries now, the round trip and jitter to each machine Tokenmeter called in the last minute, and what a prefill helper on this machine sends. All of it comes from traffic already flowing; Tokenmeter never sends anything only to measure the network. A server's **Reaction** is its typical answer time with the round trip taken off.

## Insights

Insights is what Tokenmeter notices on its own. It learns each model's normal on each server from its own history, and says when one drifts from it, what an engine reports that you should know, what is likely to happen next, and what changed. Insights notice; [Why Is It Slow?](#why-is-it-slow) investigates. The sidebar shows how many findings are open.

**How a figure is known.** Every figure in Insights, the Telemetry tab and the Machine Room's Topology lens carries a dot for how Tokenmeter knows it: solid white for measured or reported by the engine, a white ring for averaged, solid blue for timed by Tokenmeter (its proxy or an agent's report), a blue ring for calculated from other figures, a dotted violet ring for inferred, and a white square ring for declared by you. A figure that isn't known is a dash with the reason ("Didn't answer", "Can be switched on", "Not supported"), never a zero.

- **Overview:** what needs attention, highest priority first, with the evidence behind it (the normal it was compared to, the requests it rests on, and what changed around the same time), and the models still learning their normal. **This is normal** puts a finding away and teaches Insights that this is how that model runs now.
- **Anomalies:** every drift from normal (slower writing, a longer wait for the first token, a lower cache hit rate, more requests cut off, aborted or failed than the model's normal, requests queueing) and every fact the engine reported (a server that restarted, ran out of context or swapped), open and recent.
- **Forecasts:** memory headroom and queues that are heading for trouble, with a range rather than a single time, and slower trends worth watching. Each forecast says what it assumes, and is scored afterwards as held or missed; the track record per kind sits beside them, and the **Capacity outlook** says how much room is left. A forecast is a prediction, not a fact, and says so.
- **History:** every finding's moments and every change seen, day by day: restarts, new engine versions and context sizes, models loaded for the first time, machines that stopped answering. It is kept 90 days by default; Settings changes that to 30, 180 or 365.
- **Visibility:** a row for each engine on each machine with how much of each group of figures Tokenmeter can see (request activity, throughput, latency, queue, memory, cache and the machine's own hardware), then a step for every row that would show more, the biggest first: a server flag to switch on, sending an engine through the [proxy](Proxy-Mode.md) on its machine, or nothing left to switch on; and switching on Share Usage History on a machine that doesn't share. Tokenmeter never takes these steps for you. Last, what each engine and model, on whichever machine, can never show.

**Callers without a name.** When a Docker container, a VM or another computer uses a model through an [Engine Proxy](Proxy-Mode.md) and no agent there reports to Tokenmeter, Insights says so: "A container is using Qwen3-Coder but isn't named", with how many requests came from which address. **Connect the Agent…** opens [Connect an Agent](Coding-Agents.md#connect-an-agent) at the step for a container or another computer. It is read off requests the proxy passed on anyway; nothing is sent to find it out. It takes three requests within the hour, goes away once a reporter there says hello, and leaves this machine and the machines of your mesh alone. That it is a container is a guess from the address (172.16 to 172.31), and the evidence says so.

**Across the fleet.** Every tab covers the connected machines that share their usage history as well as this one: their findings, the models they are still learning, their forecasts, track record and Capacity outlook, and their History, each marked with the machine it comes from. A finding from another machine is marked normal on that machine. Each machine keeps its own sensitivity and its own History length.

**Sensitivity** (Conservative, Normal, Aggressive) sets how big and how lasting a drift must be before it is a finding. Changing it looks over the stored history again. High-priority findings can send a [notification](Alerts.md), and so can a forecast of a kind that has held often enough; the Monitor, the menu bar, the Plasma widget and [Gizmo](Gizmo.md) say the most pressing one, and coding agents can ask through the [MCP server](MCP-Server.md#the-tools).

A saved engine's page has a **Telemetry** tab: every figure Tokenmeter could read from that engine, its dot, where it comes from, and what would switch on the ones that are missing.

## Machines

![Servers](../images/linux-servers.png)

The sidebar has three groups: the pages, **Machines** and **App** (since 0.9.8; before, engines and machines had a group each, called Engines and Servers). Under Machines: this computer first ("This Mac" or "This PC"), then each machine of the mesh (and any other added on the Mesh page), with a green dot while it answers. The arrow beside a machine opens it to show the engines saved on it; this computer starts open and the others shut, with the number of engines beside a shut one. Machines and App fold at their headings, and what you folded is remembered. Click a machine for its page:

- **At a glance:** power, CPU, GPU, memory, temperature and free disk.
- **Power:** watts now, split into CPU, GPU and (on Apple silicon) Neural Engine, a chart, energy today and on each of the last seven days, and its cost once you enter what a kilowatt-hour costs you.
- **CPU:** usage over time, a bar per core (efficiency cores lighter on Apple silicon), load average and clock (Linux).
- **GPU:** usage, memory in use against the card's (or, on Apple silicon, the shared memory), and on Linux its temperature, clock and fan. Under the chart each NVIDIA, AMD or Intel card says what its driver knows beyond that: whether anything holds it back (heat, its power limit, the power supply), what it draws against its power limit and the limit it shipped with, how busy its memory is, the temperature it slows down at, its fan's turns a minute, the PCIe slot it is connected with against what fits, what crosses the slot, and its memory errors (cards with ECC). A figure a card doesn't give is left out.
- **Memory:** in use, split into apps, wired, compressed and cached files, memory pressure, swap and a chart.
- **Thermals:** CPU and GPU temperature and whether the processor is being throttled for heat (macOS's thermal state on the Mac).
- **Disk and network:** free space where your home folder is, disk read and write speed, and network traffic.
- **Tokens per watt:** tokens written per watt-hour right now and over today (idle time included), what a million tokens costs in electricity, and the price of a million output tokens from the cloud model picked on the Usage page.
- **Headroom:** about how much more memory a model could take without swapping, keeping 2 GB for everything else. On a Mac it also stays under the GPU's wired-memory limit; on Linux it shows the graphics card's free memory.
- **Timeline:** throughput and requests over power and GPU use on one time axis, to see what a load costs.
- **More from this machine:** the quieter figures that explain a slow machine, each with a tooltip. Linux gives all of the groups below. A Mac gives the whole machine's draw from its own power sensor (the Power card counts the chip alone), each core's clock and the top clock, swap traffic and pages read back from disk, and its fans; its graphics chip's clock joins the GPU card. *Processor clock:* the fastest and slowest core now, the top clock, and the policy and preference that pick it. *Paging and waiting:* what is being read back from swap and written to it, how often a second programs wait for the disk to get memory back, and the share of the last ten seconds programs stood still for memory, for a free core and for the disk. *Disks:* each disk's temperature, how busy it is and what it reads and writes, with the one that holds your home folder marked. *Fans:* each fan's turns a minute. *Error counts:* memory errors (machines with ECC), errors on the graphics cards' PCIe links, network errors and drops, the share of TCP traffic sent again, and InfiniBand or RoCE link errors. A machine that doesn't report a figure leaves it out. Nothing here needs root, and nothing is sent over the network to measure it.
- **Why Is It Slow?:** the Doctor's findings for this machine. See [Why Is It Slow?](#why-is-it-slow).
- **Engines on this server:** each inference server on the machine, its speed, its share of the memory, and the power put down to it while it works, with a table of their processes: PID, port, CPU, memory, and on Linux the share of the graphics card's time each took and the graphics memory it holds (NVIDIA from its own tools, AMD and Intel from the kernel's per-program accounting), how much of its memory sits in swap (Linux), and what it reads from disk (a model loading; Linux and Mac).
- **Machine:** model, processor and cores, memory, graphics, system, when it started, and battery.

The charts use the Monitor's spans (5 minutes, 1 hour, 24 hours). Another machine's page shows what its own Tokenmeter reports, so that machine needs this version too. [Alerts](Alerts.md) can tell you when a machine runs hot or throttles, its disk is nearly full, or it stops answering.

## Why Is It Slow?

![Why Is It Slow? on Linux](../images/linux-doctor.png)

The Doctor is a card on each machine's Servers page: a set of plain rules over the machine's figures and the request log. It names what is slowing inference down (throttling, memory full and swapping, a full graphics card, another program on the processor, requests waiting in line, a prompt cache that stopped helping, prompts that got longer, a model slower than its own last week, a draft model that keeps missing, a full context, an oMLX prefill helper that ran out of memory, stopped helping or is on Wi-Fi, a coding agent that spends its time waiting on an MCP server (and whether the machine that server runs on was busy during those calls), a slow way to an MCP server between two MCP Proxies, the slowest agent task of the last hour, answers that freeze mid-stream through the Engine Proxy, a graphics card that says it is slowed for heat, held at a power limit someone lowered or by the power supply, on fewer PCIe lanes than fit, or counting memory errors, a server whose memory is coming back from swap, a processor set to save power, a disk past the temperature its maker calls too hot, memory errors in the computer's own memory, or a network that keeps resending), shows the figures it rests on and one thing to try. The findings come from rules, not from a model. Gizmo brings up the most serious finding, from this machine or a connected one.

- **Fold:** − in the card's header folds it to one line with the count of findings, and + opens it again. The fold is remembered per machine.
- **Test in Tuning Lab:** beside a finding that a server setting can fix (memory, a queue, the context, the prompt cache, a draft model, a slowdown). It opens the [Tuning Lab](#tuning-lab) on that server with the setting to change already picked.
- **A batch slowed your chats:** when a chat's first tokens were at least twice as slow (and 2 s or more) while a batch ran on the same server as without it, in the last hour. **Test a Workload Like This** opens the [workload test](#workload-tests) on that stretch, with the slots question ready.
- **Explain:** with a model running, pick a server and press Explain to have that model put the findings into plain words. Only the findings and the machine's chip and memory are sent, to the server you pick, and only when you press the button. The request counts in that server's usage like any other, and the answer says it is the model's reading of the figures and can be wrong.
- **Dig Deeper:** opens [Dig Deeper](#dig-deeper) for this machine (a sheet on the Mac, a page on Linux).

### Agents and their tools

![The Doctor on a slow agent task, on Linux](../images/linux-doctor-slow-task.png)

Since 0.8.19 the Doctor reads the same joined tool calls as [Where the wait went](#where-the-wait-went):

- **The slowest task:** the slowest coding agent task of at least 2 minutes that ended in the last hour, named by its biggest part (*A slow task waited mostly on the way to search*, *…on the model*, *Most of a slow task went unseen*), with the same sentence as the Sessions page and what to look at. **Open the Task** takes you to its session on the Sessions page (on the web dashboard, *Open the task ›*).
- **Waiting on a tool host:** a server is only blamed for its own time. Where an [MCP Proxy](MCP-Proxy.md) timed the calls, the time before they reached the proxy and, with a second MCP Proxy on the server's machine, the time on the way there and back are left out, and the finding says how much.
- **The way to the tool host is slow:** with an MCP Proxy here and another on the server's machine, when 40% or more of the agents' wait on a server, and at least a minute in the last hour, went between the two.
- **Agents with no reporter** count too: their calls through an MCP Proxy here are placed where the proxy's route goes.

Since 0.8.23 the Doctor also reads the [Engine Proxy's stream heartbeat](Proxy-Mode.md#stream-heartbeat):

- **Answers freeze mid-stream:** when at least 2 of a server's last hour's answers through the Engine Proxy, and a fifth or more of them, went quiet mid-answer. It says the longest stall and what lined up with the stalls: another request starting on the same server (reading its prompt holds the model), the machine short of memory, or the machine slowing down to cool off. The advice follows whichever lined up most, and it says plainly when nothing did. It is proxy-observed: the client may have waited longer.

## Dig Deeper

![Dig Deeper on Linux](../images/linux-dig-deeper.png)

The slowest requests lately (last hour, today, 3 or 7 days), each against what the same model usually takes on the same server. Click a column header to sort by it, and again to turn the order round; an arrow marks the sorted column. The search field finds requests by model, server or date: `qwen`, `16 Nov`, `2026-11-16`, `Monday`, `yesterday` or a time such as `21:50`. Every word typed must match, and a number alone matches a whole number, so `16` finds the 16th but not `fp16`. Pick one to see:

- **Its timeline:** waiting in line, loading the model, reading the prompt and writing the reply, above the same request at the model's usual speeds.
- **The machine at the time:** memory pressure, swap, throttling, CPU heat, other programs' CPU and watts, with the request's span shaded, and any other requests that ran alongside it.
- **Where the extra time went:** each cause (the prompt cache missed against the turn before, a bigger request than usual, waiting in line, loading the model, heat, memory, other programs, a shared server) claims the seconds it accounts for, with its figures, ranked by seconds. Seconds no cause accounts for are shown as unexplained rather than spread over the others.
- **Ruled out:** what was checked and isn't to blame, and what nothing reports and how to get it.

Every timing says how it was obtained: **Measured** (the engine reported it for this request), **Timed** (Tokenmeter's [proxy](Proxy-Mode.md) or a [coding agent](Coding-Agents.md) clocked it), **Averaged** (the engine's totals, shared over requests that finished together) or **Inferred** (worked out from other figures). Inferred causes weigh less. It works for this machine and for connected machines that share their usage history.

### Request traces and machine history

Each logged request keeps its queue, load, prompt and reply times and how each was obtained. When the Engine Proxy or a coding agent sees the same request an engine logged, their timings are joined to that row, and on a server no engine logs they become rows of their own. Through the Engine Proxy, llama.cpp's and Ollama's own prompt, reply and load times are read too.

The machine's state is kept a point a minute (memory pressure, swap, heat, throttling, power and other programs' processor use) so a slow request can be set against it. Settings › General › **Storage** sets how long: 14 days unless changed, from 1 to 90 (14 days take a few megabytes). Finished requests are kept for 90 days unless you change that there too.

## Usage

![Usage](../images/linux-usage.png)

Every token read and written, by day, hour, model, client and server.

- **Ranges:** All, This Month, Last 30 Days, Last 7 Days, Last 3 Days and Today. The range you pick is remembered, and it follows you: Usage, Performance, Sessions and Dig Deeper each open on the range picked last on any of them when they offer it, and otherwise on the one last picked there (Sessions has no All, so it keeps its own). The Monitor's chart remembers its own span.
- **Activity grid**, and **tiles** for tokens, requests, prompt-cache hit rate, streak and busiest day.
- **Cloud cost:** what the same tokens would have cost on a cloud model you pick, at live OpenRouter prices, and each local model priced at the cheapest OpenRouter host of the same model.
- **That's like reading:** your tokens measured against a ladder of 21 well-known books, with progress to the next one.
- **Per engine:** click an engine in the sidebar for the same page with only that server.
- **All your machines:** when another machine shares its usage history, pick All Machines, this machine or that one. The same menu is on Performance. See [Engines](Engines.md#one-usage-and-performance-for-all-your-machines).

## Performance

![Performance](../images/linux-performance.png)

How fast your models answer, from every request Tokenmeter has seen finish. Speeds are the typical (middle) request and a slow one (one in twenty), not averages.

- **Tiles:** time to first token, writing and reading speed, average prompt and reply, time the prompt cache saved, tokens per watt-hour.
- **How these timings were measured:** how many requests' timings were measured, timed, averaged or inferred (see [Dig Deeper](#dig-deeper)), with a hint to use the [proxy](Proxy-Mode.md) when most are averaged.
- **Writing speed by day** (spot a slowdown after an update) and **by prompt length**.
- **Models compared** side by side, **by client**, and **server activity** (time online and busy, and energy used).
- **Reliability** (since 0.9.9): how requests ended. One bar for the range (finished on their own, cut off at the length limit, aborted, failed), the share that didn't finish by day, and a table by model and by client. It rests on the finish reason each saved request carries, where its engine, the Engine Proxy or a coding agent gave one; requests without one are left out of the shares, and the card's first line says how many it covers.
![Speed over time and before/after on Linux](../images/linux-performance-history.png)

- **Speed over time:** for 1 to 30 days, each bar is the middle request of an hour, a few hours or a day, split into waiting in line, reading the prompt and writing the reply, with a slow request (one in ten) marked. Beside it, on its own scale, a line for what the machine was doing: memory pressure, time throttled, CPU heat, other programs' CPU or power.
- **Markers:** a dated note of something you changed ("raised context to 32k", "switched to Q4"), for one server or the whole machine. Markers show as dashed lines on the chart, and machines you share history with see them.
- **Compare before and after:** the last 24 hours against the 24 before, the last week against the one before, or since a marker against as long before it. Each figure says Better or Worse only when the gap is bigger than the requests' own spread could give by chance (and at least 3%); otherwise "No real difference". Five requests a side are needed. Only requests with their own timings count.

Kapitsa and MTPLX report each request, so their figures are exact. Other engines report totals, so requests that finish within the same few seconds are timed together.

## Models

![Models](../images/linux-models.png)

Since 0.9.10, a page about the models themselves rather than the servers they run on.

- **Models:** one row for each model that answered a request in the range, over every machine that shares its history: requests, typical writing speed and time to first token, how much of its prompts the cache held, tokens per watt-hour, the share of its requests that didn't finish on their own (amber from one in ten), when it last ran and on which machines.
- **Will it fit?** Pick a model and, if you like, a context size, and each machine of the [mesh](Mesh.md) answers **Fits**, **Tight** (over nine tenths of its memory) or **Won't fit**, with the figure and what it rests on. *Measured here* means the model ran on that machine and this is the most memory its server reported. *Worked out* means it comes from what the model took on another machine, or at another context size (the part above the file's size is scaled to the context asked for). *Rough estimate* means the model never ran anywhere, and the figure is its file's size plus a tenth. On a machine whose graphics card has its own memory the model is held against that; elsewhere against the machine's memory. Nothing is loaded to find out.
- **Model files:** for each machine, what Ollama, LM Studio, the Hugging Face cache and llama.cpp keep on disk: the model, who keeps it, its size, when it was downloaded and when a request last named a model it matches. A file with no request in 30 days is marked amber, and the card's corner adds those up ("59.6 GB not used in 30 days"). Tokenmeter lists the folders and reads sizes (and Ollama's small manifest files); it opens no model file and never deletes one. Folders moved with `OLLAMA_MODELS`, `HF_HOME`, `HF_HUB_CACHE` or `LLAMA_CACHE` are followed when the service runs with those variables set.

The memory a model takes is noted from each server's own report every half minute while the model is loaded (the most seen for each model, engine and context size), and kept in the history database. A server that holds several models at once says nothing about one of them and is left out. Another machine's files and memory are read through the mesh, and it needs Tokenmeter 0.9.10 or later to answer.

## Sessions

![Sessions on Linux](../images/linux-sessions.png)

Each run of requests told as a story, on Mac and Linux. A session is found from the best source there is: a coding agent's own session id (from its [reports](Coding-Agents.md)), else the engine's conversation id, else quiet time (a new session starts after a stretch with no requests several times the usual gap, labelled Guessed).

- **Where the time went:** model time, tool time (the gap after a reply that stopped to call a tool), waiting for you (the gap after a reply that ended the turn) and what can't be told apart.
- **Timeline:** every request coloured by model, the gaps between them, task brackets, and the prompt growing request by request with the cached part lighter. Errors, retries, model switches and compactions (the prompt dropping sharply) are marked.
- **Tasks:** one prompt to the agent's final answer, with its time split into model and tools, its requests and tokens, and its energy: what the machine's power meter covers (a Mac's chip; CPU packages and GPU cards on Linux, or only the cards where the CPU's counters can't be read) above its idle while the model ran, each second once, when that machine's power history is here.

With the oh-my-pi reporter (or any agent sending [format 2 reports](../../agents/README.md#events-around-requests)), tool time is each tool's reported run, tasks start and end where the agent said, and a **Tools Used** table shows which tools took the time and which failed. Without them, tool time and tasks are inferred from why each reply stopped, and the page says so.

When the agent's reporter also sent its [MCP servers](Coding-Agents.md#mcp-servers-and-tool-hosts), **Tool Time by Server** splits the tool time by MCP server and the machine it runs on, with the agent's own tools as one row (since 0.8.3).

### Where the wait went

![Where the Wait Went on Linux](../images/linux-sessions-where-the-wait-went.png)

Since 0.8.18, each task, the slowest first, is told in one sentence, such as *This task took 1 min 8 s: model 28 s, tools 30 s (24 s in the server on studio, 3.0 s on the way, 3.0 s before it reached the server), not seen 10 s.* A strip under it adds up to the task exactly: each second counts once, the model's when a request was running, else a tool's when a call was running, else **not seen**. Click a part (or its name in the legend) for what it was worked out from: each request and call, with its times, bytes and which witness saw it.

Since 0.8.22, when the agent's requests go through an [Engine Proxy](Proxy-Mode.md#stream-heartbeat), the model's part is split too, from each reply's stream heartbeat: *model 28 s (6.0 s waiting to start, 19 s writing, 3.0 s frozen)*. Waiting to start runs until the first content (thinking counts as content), frozen is the stalls, and writing is the rest. A reply the client gave up on, or that failed, is counted (*1 reply cancelled*). The split is proxy-observed and adds up to the model's part exactly; replies no proxy saw are *not split*, and the page says that an Engine Proxy would split them.

Since 0.8.24 the pi and oh-my-pi reporters also send the longest quiet stretch they saw between streamed pieces. A reply's evidence then shows both witnesses, *quiet 3.0 s at 10 s in (proxy-observed); oh-my-pi saw quiet 4.2 s at 10 s in (reporter-confirmed)*, and when the agent waited a second or more longer than the engine was quiet, it says so: that time went on the way from the proxy to the agent, or in the agent itself. Reinstall the reporter (Agents page) to get it.

Since 0.8.30 an [MCP Proxy](MCP-Proxy.md) notes when each answer's first byte came, so a call through it splits into **in the server** (until the first byte, less the network's round trip to the server's machine), **answer coming back** (from the first byte to the last) and **on the way** (the round trip, from calls Tokenmeter makes there anyway). That tells a slow tool from a large answer: *tools 11 s (1.5 s in the server, 8.5 s answer coming back, 1.0 s before it reached the server)*, with the call's evidence saying *answer 40.0 MB in 8.5 s: mostly a large transfer*. When Tokenmeter never called the server's machine, its round trip stays inside the proxy-observed part. Through `tokenmeter mcp-wrap` there is no network: the evidence says *local pipe*.

### Trace

Since 0.8.50 each task's **Trace** (under its sentence and receipt) shows the task as the agent's loop ran it, like a LangSmith or Langfuse trace: each model request is a **step** with its first-token time and tokens, the tools a step asked for sit under it, a subagent's own steps and tools sit under the tool call that started it, and every stretch nothing was seen running is its own **Not seen** row, saying what ended before it and what started after. Each row has a bar on one time axis (darker violet while a step waited for its first token; a tool's time before the server, on the way and in the server when MCP Proxies timed it), and a row that ran wholly inside another, off the critical path, is faded. **Slowest first** sorts each level by its time. Click a row for its evidence: which step asked for the tool (by call id, or *placed by timing*), who saw it, the answer's size, about how many tokens it added to the next prompt and how many later steps sent them again.

A tool goes under the step that asked for it by the call ids the reply named: the pi, oh-my-pi and Claude Code reporters send them since 0.8.39 (reinstall the reporter on the Agents page). For other agents a tool goes under the last step that ended before it started, marked *inferred*. `GET /xray/trace?id=<session>&task=<n>` answers the same.

### Tools across sessions

Since 0.8.53 the Sessions page has a **Tools** view next to the sessions list (Mac, KDE and the web dashboard). It shows every tool your coding agents called over the last day, week or 30 days, for all agents or just one. Tools are grouped by the MCP server they run on, with the agent's own tools last. For each tool it shows:

- how many calls, and how many worked;
- the median and p90 time;
- the time on the **critical path** (the time no longer call of the same step covered) and its share of the tasks' time;
- how many calls were run again right after failing;
- where its time went, when MCP Proxies timed it (before the server, on the way, in the server);
- about how many tokens a call's answer added to the next prompt, and how many prompts carried them on average before a compaction;
- how it compares with the window before: a p90 that moved by a quarter or more, or failures up 10 points or more.

Click a tool to see its slowest and failed calls. Each call opens its task's [Trace](#trace). `GET /xray/tools?days=&agent=` answers the same, and the [MCP server](MCP-Server.md)'s `tool_stats` tool gives agents a short version.

The Doctor uses the same figures for three findings. **A tool got slower** when its p90 doubled against the week before (at least 20 calls in each week). **A tool fails often** when one call in five or more failed (at least 10 calls). **A tool's answers fill the context** when a call's answer adds about 4,000 tokens or more (at least 10 calls). Each finding links to a call's task on the Sessions page.

### Task receipts

Since 0.8.25 each task's sentence has a **receipt** under it, one line each, every line opening the rows it was worked out from:

- **Turns:** model requests and tool calls, and how many calls failed.
- **Retries:** model requests tried again, tools run again after failing, replies cancelled or failed.
- **Time on failed attempts:** how much of the task went to attempts that failed, overlaps counted once.
- **Ran alongside:** work that ran beside other work (helper requests, tools at once). The sentence counts each second once; this line says how much running things at once saved.
- **Tokens:** read (with the cached share) and written, and the context at the start and at the end.
- **Tool answers:** about how many tokens the tools' answers added to the context: each next prompt less the one before and its answer, after a reply that stopped for a tool (inferred).
- **Tool bytes:** what the calls an MCP Proxy saw sent and got back (proxy-observed).
- **Energy:** what the machine's meter drew above its idle while the model ran, named by what the meter covers. Helpers that ran at once share their seconds, so a task's energy is no longer counted twice.

Since 0.8.26 energy is a ledger. This machine keeps its power meter's counts in ten-second buckets (as long as its history, 14 days by default), so a task's energy comes from the seconds it ran rather than minute averages; another machine's still comes from its minute averages, and the line says which. Seconds when another session's requests ran on the same machine are **shared**: the receipt shows them apart and names who they were shared with, and neither task nor session counts them. A machine's energy is never given to two tasks.

Since 0.8.27 the pi, oh-my-pi and Claude Code reporters also send the size of each tool's answer and the length of your prompt, as numbers only (never the text). **Tool bytes** then covers the agent's own tools too (reporter-confirmed), beside what the MCP Proxy measured, and **Tokens** shows how long your prompt was. Reinstall the reporter (Agents page) to get it.

Since 0.8.29 an agent can ask for a receipt itself: the [MCP server](MCP-Server.md)'s `task_receipt` tool answers with the same sentence and lines, in plain text, and how alike tasks went.

### Compare alike tasks

Since 0.8.28 Sessions compares **tasks, not engines**. Tasks count as alike when the same agent worked in the same project on a prompt and a starting context of about the same size (within a doubling), starting with the same tool: only what was known when the task started, never how it went, so a model that needed more turns can't be hidden by the grouping. When two models have each answered five finished tasks of one such group in the last week, **Compare Alike Tasks** shows them side by side (you waited, model and tool time, not seen, turns, seconds a turn, retries, tokens from tool answers, own energy) and says in one sentence what made the difference: *fast answered each turn 50% faster but needed 2.5 times the turns, so you waited 21% longer than with steady (6 vs 6 tasks).* A figure is marked better or worse only when the medians differ by more than their noise and by at least 3%, as on the History card. Unfinished tasks are counted beside, not compared, and the answers' quality isn't judged; tasks weren't run as a test, so a difference suggests a cause rather than proves one. The Doctor says so too: **A faster model made tasks slower**. `GET /xray/compare` (`by=model|engine`, `a`, `b`) and `GET /xray/similar?id=<session>&task=<n>` answer the same, and the web dashboard shows it on its Sessions page.

### Watch live

Since 0.8.47 the Performance page has a **Watch Live** card (on the Mac and in the KDE app; the command palette's **Watch Live** opens it switched on). It shows each answer streaming through an [Engine Proxy](Proxy-Mode.md) as it happens, one lane per request from the last 24 seconds:

- the wait to start, as a bar until the first piece;
- a tick for every streamed piece, coloured thinking, answer or tool call (a piece is not a token: an engine may send several tokens in one);
- freezes in amber: a quiet stretch over 2 s and ten times the stream's usual beat, the same rule as the stream heartbeat;
- where it stands (waiting, thinking, writing, frozen, completed, cancelled, cut off) and, once it ends, the engine's own counts.

**Show text** adds each lane's latest text, on this machine only: the service gives the text to programs on this machine and never to another machine, a viewer or a web page, even one opened on this machine. The web dashboard's **Watch live** (from the Monitor page) shows the ticks.

Since 0.9.4 Watch live shows the streams through every member's Engine Proxy too: while it is on, each member that answers is switched on and asked every second, and its lanes are named with that machine. Their text stays on the member; you see their ticks.

Nothing is saved. The pieces live in the service's memory, the latest 8 requests with at most 64 KB of text each, and a request is forgotten 60 s after it ends. Switching off forgets everything, and Watch live switches itself off after 30 minutes, or 90 s after nothing has asked for it (the window was closed). Only requests through an Engine Proxy show: the service sees no other request's pieces. `GET /live/streams` and `POST /live/watch` are on the [status endpoint](Status-Endpoint.md).
### Where the tokens went

Since 0.8.40 every task also says **where its tokens went**, worked out from the request rows and replies already saved (nothing new is kept):

- **What went in:** the context the task started with (system prompt, tools, conversation before it), your ask (from the prompt's length at about 4 characters a token, when the reporter sent it), earlier turns sent again, and tool answers (each prompt less the one before and its answer, after a reply that stopped for a tool).
- **How it was read:** from the cache, read new, or **read again because the cache was lost**: a prompt that grew from the one before but found less than half of it cached, as Dig Deeper's cache check. Each read band carries the seconds it cost, its share of that call's wait for the first token.
- **What came out:** thinking, answer and tool calls. Thinking is counted where the reply says (`reasoning_tokens` in the usage block, or `reasoningTokens` from the agent's reporter); the rest is split by the Engine Proxy's streamed pieces, and otherwise left as one band.
- **Thrown away:** replies cancelled by the client, failed, or cut off at the length limit.

The bands add up both ways: the inputs and the reads each total every prompt token, the outputs and what was thrown away every token written. Each band says who saw it (proxy-observed, reporter-confirmed, engine-reported) and is marked estimated where it is inferred. Rejected draft tokens aren't shown: engines give an acceptance share, not counts per request. `GET /xray/tokens?id=<session>&task=<n>` answers with the flow and its sentence, such as *Read 26.6k tokens, wrote 400; 30% came from the cache. 9.0k were read again because the cache was lost before call 3, about 9.0 s of reading.*

Since 0.8.43 Sessions shows it under each task's receipt as **Where the Tokens Went**, on the Mac, in the KDE app and on the web dashboard: the sentence, and unfolded, the flow from what went in through how it was read to what came out (drawn larger, as a task writes far less than it reads), estimated bands hatched, then each band with its tokens, seconds and witness, opening the rows it was worked out from. The `task_receipt` tool of the [MCP server](MCP-Server.md) adds the same sentence and bands.

A tool call can be seen by the agent's reporter, by an [MCP Proxy](MCP-Proxy.md) on the agent's machine, and by a second MCP Proxy on the server's machine. They are joined into one call ([how](MCP-Proxy.md#one-call-however-many-saw-it)), and the more of them saw it, the finer its split:

- **Reporter only:** the call's whole time, *reporter-confirmed*. The page says which server's proxy would show more.
- **An MCP Proxy here too:** the time before the call reached the proxy, and the rest *proxy-observed*.
- **And an MCP Proxy on the server's machine:** that rest splits into **in the server** and **on the way** there and back.
- **An agent with no reporter:** its proxy's calls make a session of their own, labelled MCP Proxy, so a tool the agent never reported still shows up.

Below each strip, who was watching (*Seen by claude's reporter, the MCP Proxy here and the MCP Proxy on studio*) and what was missing. The same card is on Mac, Linux and the web dashboard.

Agent replies and events are kept for 30 days, and shared with connected machines along with the usage history.

## Tuning Lab

![Tuning Lab on Linux](../images/linux-tuning-lab.png)

A batch test you run against one of your servers, on Mac and Linux, so you can change one thing (context size, quantization, parallel slots, a cache setting), run it again and see what the change did. Tokenmeter never changes the server itself.

- **The tests:** a short chat (first-token time), a long prompt sent cold and then again warm (reading speed and whether the cache holds it), a long fixed-length reply (writing speed), and several requests at once (throughput and waiting). Temperature 0, one discarded warm-up request, then five repeats of each, reported as the middle value with the spread. **Quick** runs three repeats.
- **At once:** pick the most requests sent together (Off, 2, 4, 8, 16, 32 or 64; 4 by default). A full run doubles from two up to that number (2, 4, 8 for 8), so you can see where adding requests stops paying; a quick run sends that many only.
- **Request sizes:** fixed (200 and 8,000 prompt tokens, 64 and 512 written, with the long prompt cut to fit a small context), or **like your traffic**: sized from the server's last 14 days of logged requests for that model (the middle request for the short tests, the 90th percentile for the long ones). Only the sizes are used; the words are the lab's own.
- **Long prompt:** with fixed sizes, set the long prompt's size in tokens, or pick 4k, 16k, 32k, 64k, 128k, 256k or 512k. A size larger than the server's context is cut to fit it, and the page says so. With sizes like your traffic the control is greyed out, since the size comes from your requests.
- **Energy:** the whole machine's mean watts during each request and its joules above the idle draw (its lowest reading in the minute before the run), for a server on this computer or on a connected machine whose charts this one reads.
- **A quiet machine:** before a run the lab warns about running on battery, heat throttling, memory pressure, other programs using the processor, or the server already answering requests. A run with any of these, or with heat or memory pressure during it, is marked so you know its figures may be off.
- **Compare:** pick two runs. Each figure says Better or Worse only when the gap is wider than the two runs' own spread and at least 3%; otherwise "No real difference". The page warns when the model changed (the lab measures speed and energy, not how good the answers are), when the sizes or servers differ, and when either run was noisy.

- **Settings and one change at a time:** each run records what the server is set to, as far as Tokenmeter can read it (model, context size, parallel slots, draft model, engine version, memory budget, and the quantization and backend some engines name). For a setting it can't read (flash attention, KV cache type, batch size, a prompt cache…) you name the setting and its new value; it is kept with the following runs until you name it again. Before a run the page says what changed since the last run on that server: one thing (good), nothing, or several (the comparison can't tell which did what).
- **Try Next:** from the last run on a server, the lab proposes one change at a time with the figures behind it: turn on prompt caching when the warm prompt wasn't cached, fewer (or more) parallel slots when running together gains nothing (or a lot), a smaller context when your logged requests never come near it, flash attention when long prompts read slowly, a draft model when writing is slow. Where it knows the engine's own name for the setting (llama.cpp, vLLM, Ollama, LM Studio) it gives it.
- **To get back here:** pick one run to see what to set to return to it, against what the server is set to now.
- **Profiles:** once a server has two runs, the lab picks three of them: the **fastest response** (quickest first token on a short chat), the **best throughput** (most tokens a second with two or four requests at once) and the **quietest acceptable** (least power while writing, among the runs that keep at least 80% of the fastest writing speed; the share can be set from 50% to 100%). Clean runs are preferred, and each profile says what to set to return to it.
- **Standard Runs:** the same recipe (`core-v2`) on any machine, at the top of the Lab. Prompts are fitted to the model's own tokenizer, answers are held to their length, and each step repeats (5 to 15 times) until its figures settle. **Start When Quiet** waits for a quiet machine and stamps the result Standard; **Run Anyway** starts now and keeps it as Unofficial. Every run is kept in **Standard Run History**: open one to see each figure's median, middle half and repeats, what was held the same, the checks before it and its setup, then **Export PNG**, **Save Result File** (a signed `.tmbench`), add a note, tick two to compare, or delete it. Three suites: **Core** (`core-v2`, everyday chat feel), **Long Context** (`long-v1`: reading 8K, 32K and 128K tokens cold, and writing after 32K; sizes past the server's context are skipped and say so) and **Saturation** (`saturation-v1`: one, then 2 up to 32 at once, stopping when throughput rises less than 5%). **Run From** picks the Tokenmeter that runs it: this one or any other member of the [mesh](Mesh.md), against that machine's own servers, so its times never include a trip across the network; the machine that has the engine is suggested, and it starts there without a prompt, since being in the mesh is the permission. The run is kept on that machine, saying where it was started from, and every member's runs are listed together ("Kept on Studio"). Reference models for comparing machines: Qwen3 8B, Llama 3.1 8B Instruct and Gemma 3 12B, at Q4_K_M (GGUF) or 4-bit (MLX). Also `tokenmeter bench` (`--recipe long-v1`) on the command line and `#/bench` on the web dashboard. Runs made before 0.8.90 as Standard Run v1 keep their **Share** card. **Compare With a Card** (or a card dropped on the Lab) sets a friend's card beside yours ([Sharing](Sharing.md#comparing-with-a-friends-card)).
- **Markers:** every run drops a marker on the Performance history ("Lab run: Context Size 32768 → 65536"), so your real traffic before and after the change can be compared there too.

Runs are kept in `lab-runs.json` (the latest 200), and the latest 50 are shared with connected machines along with the usage history. The lab's own requests are kept out of Usage, Gizmo and the Performance history.


### Workload tests

A batch test measures a server on the lab's own load. A **workload test** measures it on yours: a stretch picked on the Machine Room replay (see [A stretch](#a-stretch)), or the one the Doctor's **A batch slowed your chats** links to, sent again to a server with synthetic text. It keeps when each request came (the gaps between a conversation's turns, the batch's arrivals), each request's prompt and answer size, how much of each prompt the engine had cached, and how many ran at once. It never sends your text and never runs a tool again: a tool's time is only a pause before the next turn.

- **Before it starts:** the lab shows what it would send, lane by lane (up to 30 minutes and 2,000 requests; longer stretches are cut, and prompts larger than the server's context are cut to fit, both said), pick the server to send to, and **What It Can't Reproduce**, first the things that matter most for this stretch. Cache reuse is always on that list: the engine then held your real prefixes. Each conversation here grows a synthetic prefix of the recorded sizes so the engine can reuse it, and the result says how close the reuse came.
- **At most at once:** for a batch lane, cap how many of its requests the lab sends together, like giving the batch fewer parallel slots without restarting the server.
- **Running:** the lab waits for two quiet minutes on the server first (up to 15), then sends chats turn by turn and batches as they arrived. It stops as soon as two requests of your own reach the server, or when more than a fifth of its requests fail. The lab counts its own tokens apart, so they never show in Usage, Gizmo or Performance.
- **Against the stretch:** each run says, lane by lane, how many were sent, the first-token times and how long the batch took, beside what the stretch had, and a table of how close it came (requests, most at once, cached share per lane, prompt tokens): close or off.
- **Would Fewer Slots Protect the Chats?** runs the stretch twice, as the server is now and then with each batch capped (half its most at once where no cap is set), compares the two and answers Yes, No or Partly: what the chats' slowest first tokens did and what the batch paid. Fewer parallel slots on the server itself would do much the same for every client, not only the lab's.
- **Compare:** pick two runs; each figure says better or worse, with warnings when the model, server or plan differ.

Workload tests are kept in `lab-workloads.json` (the latest 50). The web dashboard shows them read only (see [Viewers](Mesh.md#viewers-phones-tablets-and-browsers)).

## Gizmo

A mascot that turns token use into rewards, with specialties for working well and a weekly Machine Cup between your machines. See [Gizmo](Gizmo.md).

## Machine Room

![Machine Room on Linux](../images/linux-machine-room.png)

An isometric campus of everything you run, drawn to the design rendering stroke for stroke.

- **A plot is a machine**, this one and every connected one. This machine stands in front, the next behind it, the one after beside it, and a dashed link runs between them while both answer. A machine that stopped answering keeps its plot, dimmed, with a cross on its link and when it was last seen.
- **The tower on each plot is the machine itself.** The bars on its wall are how hard its graphics card is working, and the fan on its roof turns faster as it works harder. A machine that is slowing itself down to cool off turns amber, its fan races, heat rises off the roof and a chip above it says so.
- **A building is one model on one engine.** A server that holds several models has a building for each, standing together on a dashed pad, each with its own requests, queue and stream, so two models loaded in one oMLX are two buildings.
- **What a building looks like is what its engine reports.** One that counts its requests is a platform with a workstation for each request it serves at once, lit while a request is on it. One that reports only its speed is a building with a glowing core. One that says a model is loaded and nothing about the work on it has lit windows and a slow beacon. A model being loaded is a building with a gauge filling, with no percentage because engines don't give one, and a server that isn't running is a dashed outline.
- **Parcels on the road are requests waiting**, one each up to six and then a "+3". The dots running along the road from a building's door to the edge of the plot are tokens being written, more of them and faster the higher the speed, and when a request finishes a green parcel rides out with them. Pink dots come the other way, from beyond the far end of the plot along the waiting parcels' side of the road and up to the door: prompts coming in. While the engine is reading a prompt they follow its prompt speed, more of them and faster the higher it is. Most engines read a prompt in a moment and then only write, so the rest of the time a building with requests running or waiting has a steady trickle, a little busier for each request. A building with nothing asked of it has none.

- **MCP servers are a workshop, in teal.** Since 0.8.5, when your coding agents send their [MCP servers](Coding-Agents.md#mcp-servers-and-tool-hosts), each machine that runs some of them gets one small building with a cog on its roof, named after the servers in it. Its label gives the tool time of the last hour, its hover card and drawer list each server with the agents that use it and its calls. While an agent waits on a call, the cog turns and teal tiles run along the roads to the workshop from the building of the model on the agent's machine, across the link when the server is on another member. The tiles say that a call is running, not how much it carries. Calls are counted on the machine the agent reports to; a workshop stands on every member's campus, but only that machine shows its calls. A recorded moment keeps the workshops and the calls running then.

![The MCP servers of two machines as workshops, with a call on its way from Forge to the Studio](../images/linux-machine-room-tools.png)

- **A prefill helper is a building of its own, in lime.** With oMLX's Prefill Accelerator a second machine (another Mac, or an NVIDIA machine running the `omlx-cuda-helper` container) reads the first layers of each long prompt and sends what they made back as it goes; the Mac reads the rest, keeps the whole cache and writes the answer. When Tokenmeter runs on the helper's machine too, the helper stands on that machine's plot (matched by its name). While oMLX names the helper on a prompt being read, lime tiles run from the helper's door along the roads and the link between the machines to the model's door, as many and as fast as the prompt tokens read a second, and the model's label says "prefill via forge". A helper whose machine isn't on the campus sends its tiles in from off the model's machine. Point at the tiles for the helper, its graphics card, the layers it reads and its last prompt; click them for the helper's drawer. On Linux, Tokenmeter on the helper's machine also reads what the helper sends, from the byte counts the kernel keeps for its open connections. oMLX doesn't report how long each part of a prompt took on each machine, so that split isn't shown.

![A prefill helper on Forge reading a prompt for the Studio](../images/linux-machine-room-prefill-helper.png)

Every building has a label: the model, then one line with only what the engine reports ("llama.cpp · 4/4 busy · 6 waiting · 64 tok/s", "Kapitsa · 40 tok/s · requests not reported", "LM Studio · Loaded · activity not visible"). The strip above the campus adds it up: machines online, models, requests being answered, requests waiting and tokens a second, counting only what engines counted.

Labels never cover each other. Each hangs on a line from its own building and takes the nearest free place; where there is none on its side of the building it steps to the other side. Labels stay on the campus and keep off Gizmo's line in the corner, the machines' names, the "slowing down" chips and the buttons.

**Zoom and look around.** The buttons in the bottom right corner of the campus zoom in and out (up to 400%), and Fit shows the whole campus again. You can also use Ctrl and the scroll wheel on Linux, a pinch on a Mac trackpad, or the + and − keys after clicking the campus (0 fits it). While zoomed in, arrow buttons appear: they, the arrow keys and dragging the ground move left, right, up and down. On Linux the scroll wheel or two fingers on the touchpad move about too. Labels keep their size as you zoom in, so a crowded campus gets room, and the power yard's names for its panels and turbines appear once they fit. The **?** button opens the legend: what is exact on the campus, how to move around it and (since 0.9.8) what the drawing stands for, which used to stand under the campus. It stays folded or open as you leave it. Reset layout is beside it once you have moved something.

Colours are states, never engine kinds: violet while a request is being answered, green for healthy and quiet, blue for a model loading and for data moving, amber for something that wants attention, red for something serious and grey for an engine that isn't running or whose activity can't be seen.

Point at a building or a tower for its figures, each with where it came from. A figure the engine doesn't report is a dash with the reason, not a zero. What each engine can report is in [Engines](Engines.md).

**Gizmo walks the campus as its guide**, a small android with a gauge for a face. It follows the roads from this machine's tower to the door of each building that is running, crosses the link to every connected machine that answers and comes back. At each stop it stands for a few seconds and says what it finds there: "Qwen3-Coder-30B has every desk busy and 6 requests in line. More slots would help, if memory allows.", "Gemma-3-12B is cruising. 143 tokens a second and nobody waiting.", "Studio is running hot and slowing itself down." What it says comes from what the engine reports, so at an engine that reports only its speed it says so. Its line is in the corner of the campus while it speaks. Click Gizmo and it stops to give the most serious thing the Doctor found and what to try.

Nothing is drawn or animated while the page isn't showing, and the Motion button stops everything moving (Reduce Motion does too). When no request is being answered, queued or carried and the pointer has been still for a few seconds, the campus rests: the fans, the flags and Gizmo's walk are drawn four times a second, and the full pace is back the moment a request arrives or the pointer moves. On his own page Gizmo moves for a few seconds after it opens, when he says something and while the pointer is on him, then stands still. With motion off Gizmo stands by the tower and the corner shows the Doctor's finding.

### The drawer

![A building's drawer and the activity feed](../images/linux-machine-room-drawer.png)

Click a building and its drawer opens over the right of the campus; click the ground, the building again or the ✕ to shut it. The building is outlined in blue while its drawer is open. What the Doctor found sits at the top with the whole advice, and under it are its sections:

- **Overview:** the engine, its address, the machine, its state, and how much of the building the engine's reports allow the room to draw.
- **Right now:** requests being answered, how many it serves at once, the queue, the writing and prompt speeds, how full the context is and how much came from the cache.
- **Models loaded:** each model with what it is doing, its memory and its context.
- **Also on this server:** when the server holds other models, each of them with what it is doing; click one to open its building's drawer.
- **Performance, the last hour:** the requests Tokenmeter timed, the tokens they wrote, and the middle speed, first-token wait and queue wait.
- **Memory and the machine:** the model's memory beside the machine's memory, graphics card, power and hottest sensor.
- **Recent requests:** the last six, each with its tokens in and out, its speed and its wait for the first token.
- **What this engine reports:** every figure the room could want, marked Reported, Last known, Not switched on, Not supported or Unavailable, with the source or the flag that turns it on. This is the answer to "why is that part of the building missing".
- **The last hour:** the busiest moment, the longest queue, the fastest it wrote and how much of the time it was answering, from the room's own history.

Click a machine's tower or its ground for the machine's drawer instead: the engines on it (click one to open it), what the machine is doing and its last hour.

### Live activity

Above the campus, the lenses and switches have a row of their own and what is running is said in one line under it (since 0.9.8; in a narrow window the end of the line is cut and hovering says all of it).

Beside the campus (under it in a narrow window) is a feed of what changed, newest first: requests starting and finishing, a queue forming or clearing, a model loading or unloading, a server going quiet or coming back, and anything the Doctor finds. The lines use the campus's colours, and clicking one opens the drawer of the building it happened at. Only engines that count their requests raise request lines; for the others the feed says nothing rather than guess. It fills whether the page is open or not.

Since 0.9.8 the feed beside the campus is a narrow rail unless the window is wide enough for both (a page of 1,250 points or more): a dot for each of the latest lines, in its colour, that says what happened and when on hover and opens the building's drawer on a click. The arrow at the top of the rail opens the list, the arrow in the list's heading folds it again, and what you chose is remembered. At the default window size the campus is about three quarters larger than before.

### Inside a building

![Inside a building](../images/linux-machine-room-inside.png)

Double-click a building, or press **Go inside** in its drawer, and the campus gives way to the room behind its door. **Back to campus** returns.

- **Desks are the engine's parallel slots.** There is one for each request the engine serves at once, and a desk stays in place when it is idle. An engine with no limit has a desk for each request it is running. More than eight slots are drawn as eight, and the plaque gives the real number.
- **Three couriers, Bolt, Pip and Dot, run the errands.** For each request the engine says it started, one fetches a parcel from the way in, stops at the prompt cache while prompts are being reused from it, and puts the parcel on a desk. For each request it says finished, one carries the answer from the desk to the way out. No parcel ships straight from the cache. With nothing reported, the couriers stay on their pads.
- **The vault's racks are the model in memory** and the **shelves on the back wall are the prompt cache**, lit by how much of the prompts was reused. The **core and its cooler** are the graphics card: the core works while tokens are written and turns amber, with the fan racing, when the machine is slowing down to cool off.
- **The board on the back wall** has the model, the engine with its speed, the memory and the context. Beside it are the concurrency plaque (the slots and where the number came from) and a line of tokens a second over the last ten minutes.
- **The way in** shows the requests waiting as parcels on a belt, and **the way out** carries a stream of tokens and the count of requests finished since the engine started.

Gizmo walks from one busy desk to the next and says what is happening at each. Click a desk to send Gizmo there. Point at a desk, a courier, a parcel or any of the equipment for its figures.

The room claims no more than the engine reports. Engines say how many requests are running, not how far along each one is, so a desk says "Answering" and never a percentage. An engine that reports only its speed has its desks marked "not visible" and its couriers parked, and Gizmo says which part can't be seen and why. With Motion off the room is a still picture of the same state.

### Work and Wire

Above the campus, **Work | Wire** switches what the same plots, buildings and roads tell. **Work** is the campus as described above: requests, prompt processing, generation and tool waits. **Wire** (since 0.8.31) shows what the network carried, each figure where it was measured:

- **A machine**: its line is its busiest network card, in and out against its link speed, with the share of TCP it had to send again and the round trip from this machine. Its tower fills with the card. These are the system's counts for the whole card, every program's traffic, so they are never split across its models or roads. A machine resending 2% or more gets a *Resending N%* chip, hot from 5%. The resend share comes from `/proc/net/snmp` on Linux and, since 0.8.32, from the kernel's `net.inet.tcp.stats` on a Mac (what `netstat -s` prints), so the Doctor's "a network that keeps resending" works there too.
- **A road between two machines** is green while the round trip of the calls Tokenmeter already makes there is steady, and amber when it jitters (jitter past 2 ms and three times the round trip). Since 0.8.32 a Linux machine also reads its kernel's counts for its open connections to the machines Tokenmeter calls (every program's, from `ss`): its hover card gets a *To studio.local* row with the bytes each way and their resend share, labelled as counted by the kernel, and a road whose connections resend 2% or more turns amber even when its round trip is steady. A Mac keeps no counts per connection, so there only the machine's own share shows.
- **An MCP call** an [MCP Proxy](MCP-Proxy.md) saw end in the last two minutes is a teal parcel on the way from the agent's building to the workshop, as big as its answer. Point at the parcels for each call's size, time and verdict: *mostly a large transfer*, *mostly the tool*, *mostly the way there and back* or *no part stands out*.

The buildings dim on the Wire side, since the work is on the Work side. A replay shows Wire without network figures and says so: the recording keeps none. Nothing is sent to measure any of it.

### The Activity lens

![The Activity lens](../images/linux-machine-room-activity.png)

The **Campus**, **Activity**, **Topology** and **Performance** tabs above the room switch between four views. Activity is a lane for each building: who is waiting (a cell for each request, up to nine), which workstations are busy, and how fast tokens leave, as a bar on a scale all the lanes share. A part the engine doesn't report says "not reported", "not visible" or "unknown" in place of a figure. Click a lane's name to open that building on the campus.

### The Topology lens

![The Topology lens](../images/linux-machine-room-topology.png)

Topology is who talks to what, as observed in the last 24 hours: the clients on the left, Tokenmeter's Engine Proxies, the engines with a frame round each machine's, and the models they hold. A line is drawn only when something was seen, and it says how it is known:

- **Reported** (white): a coding agent reported its requests to that engine, or the engine named the client in its own list of requests. An engine's line to its model is the engine saying what it holds.
- **Timed** (blue): Tokenmeter's [proxy](Proxy-Mode.md) passed the requests on and timed them. The number on the line is how many requests in the last day.
- **Declared** (dashed): an Engine Proxy route you set up that no request has gone through yet.

No line means nothing was observed. Nothing is drawn only because two things share a machine. An engine says its port and how many of its figures are visible; a model says its memory, its open findings, or "limited view" when less than half of its engine's figures can be seen. A stopped engine is dim, and a machine that isn't answering has a dashed frame. Click an engine to open its machine's page. It is always the last day as it is now, also while the room replays an earlier moment.

### The Performance lens

![The Performance lens](../images/linux-machine-room-performance.png)

Performance is one measure per panel, so buildings and machines compare on a shared scale: output in tokens a second, the typical wait for the first token over the last hour, and memory for each building, then power, temperature and tokens per watt-hour for each machine. A figure nobody reports is named where its bar would be ("not reported", "none timed", "loading", "unreachable"), never drawn as zero. Point at a row for the reason. The line under the panels opens the [Performance](#performance) page for the history.

### Replay

![Replaying the Machine Room](../images/linux-machine-room-replay.png)

The bar under the room is the last 24 hours, with now at its right end. Drag the handle back and the whole room goes to that moment: the campus, the drawer, the inside of a building and the lenses all show what was recorded then, the label says "Replaying 10:24", Gizmo stops its rounds, stands by the tower and says which moment you are looking at, and the feed lists the hour before it. Let go at the right end, or press **Back to live**, to return to now.

The marks above the track are moments worth going back to: amber where a queue formed, red where a machine started slowing itself down to cool off or a server failed, grey where a machine or a server went away. Point at a mark for what happened and click it to go there.

The room is recorded while Tokenmeter runs, whether the page is open or not, and kept for 14 days; the bar covers the last day of it. The part of the track before the recording starts is dim, and a moment when Tokenmeter wasn't running says so and draws nothing, never the last thing it knew. A replayed figure is the one the engine reported then, so a figure it didn't report is still a dash with the reason.

If a machine you added shares its usage history, the replay shows it from its own recording of the last day, not just from what this machine saw of it. So the stretch before you added it, or a stretch when Tokenmeter wasn't running here, is there too. Each machine sends what it recorded when it next answers, then only what is new. In a moment this machine didn't record, its own buildings are greyed out, since nothing here was watching them, and the line beside the bar says whose recording it is. A moment no machine recorded still draws nothing.

### A stretch

**Pick a Stretch**, beside the bar, then drag over part of the last day (up to 24 hours) to see where its requests and tasks spent their time. The **Picked Stretch** card under the room splits it into lanes: each coding agent's session, each client of the Engine Proxy, or a server's requests when nothing names who sent them, marked chat or batch from how its requests came (a batch sends many at once or back to back without a person between them). Each lane says how many requests it sent, the most at once, its first-token times (middle and slowest 5%), and how each request was timed: measured by the Engine Proxy or a reporter, timed from the engine's log, or only inferred from the readings. Under the lanes, the stretch's slowest tasks with the [Where the Wait Went](#where-the-wait-went) strip and **Open the Task**, and how busy the engines were, recorded against rebuilt from the requests, with a line when the two don't agree. **Test a Workload Like This** sends the stretch again from the [Tuning Lab](#workload-tests).

### Your own layout

![Dragging a building onto another](../images/linux-machine-room-layout.png)

The campus keeps its plan (this machine in front, a road across each plot, a door on the road for every building), and you decide who stands where on it. Drag a building onto another building of the same machine and the two trade places. Drag a connected machine, by its tower or its ground, onto another connected machine and the two trade plots. While you drag, both are outlined and a line beside the pointer says what letting go will do; let go anywhere else and nothing moves.

A server that holds several models moves whole, so its models stay together on their pad; dropped on one of its own models, a model only trades places with that one. This machine stays in front, and a building stays on its own machine. A building or a machine that turns up later stands after the ones you arranged, and one that goes away has its place back when it returns.

The arrangement is kept on the machine it was made on (the Mac app's preferences, or the Linux service's), and the Activity and Performance lenses and the replay follow the same order. **Reset layout**, among the buttons in the corner of the campus once something was moved, puts everything back as the Monitor lists it.

## Menu bar (Mac) and widget (Linux)

![Menu bar](../images/mac-menubar.png)

A gauge whose needle rises while a model runs, with the total tokens per second beside it if you switch that on in Settings. Click it for each server with its model, engine, port, a speed chart and a button that copies its API URL, then Gizmo's latest line and today's missions.

On Linux, Tokenmeter's icon in the notification area shows the gauge, with each server's speed, Insights' headline and today's tokens in its menu, and opens the window on a click. The Plasma widget shows the full panel in the tray or a panel. With connected machines it adds them all up: the speed, a row per machine (GPU, free memory, speed), every machine's models with the same model on several machines as one row, and today's tokens. On a panel its dial is drawn at the size of the tray icons, not as tall as the panel. See [Install on Linux](Install-Linux.md#after-installing).

## Engines

Servers added by hand, with buttons to see their usage, edit or remove them. See [Engines](Engines.md).

![Engines page on Linux](../images/linux-engines.png)

## Pinned strip

A small strip that stays above your other windows with four figures: the speed, the requests waiting, the GPU and the power. It is for watching a model while you work somewhere else. Open the command palette (**⌘K** or **Ctrl K**) and choose **Pin a Strip Above Other Windows**; the same entry puts it away, and so does its ×. Drag it where you want it. It comes back in the same place the next time Tokenmeter opens, if it was showing. A click on it (a double-click on the Mac) brings the main window forward.

![The pinned strip](../images/pinned-strip.png)

The figures are the ones the menu bar, the notification area icon and the sidebar show: every server that is up, here and on the machines of your mesh, and this machine's GPU and power. A figure nobody reports is a dash, never a zero. It asks the service nothing of its own.

On Linux under Wayland a window cannot put itself above the others; the desktop decides. On Plasma, press **Alt F3** with the strip focused and choose **More Actions › Keep Above Others** (once: Plasma remembers it with a window rule if you add one for "Tokenmeter Strip"). Under X11 it stays on top by itself.

## Keyboard and screen readers

Since 0.9.8 the parts every page is built from say what they are to a screen reader (Orca on Linux, VoiceOver on the Mac): a figure is read with its caption ("Total Throughput: 218.1 tok/s", or that it is not known and why), a table row as its headings and cells, a meter with its value, and a chart as one sentence, such as *GPU load over time. 3 lines. tower: now 62%, between 20 and 90%.* The Machine Room's campus is described in words too: what is running, each machine, then each building with the line its label carries.

**Tab** goes through the sidebar and then the page, and the control it has reached wears a ring in the Room's blue. In the sidebar the arrow keys move between rows and, on a machine, Right opens its engines and Left folds them. The Machine Room's lenses, Work and Wire, Motion, the zoom buttons and the activity rail's arrow are reached with Tab and pressed with Space or Return. Not every control of every page is named yet: the pages' own buttons and switches say their text, and a drawing other than the ones above may still be silent.

## Finding anything

Press **⌘K** on the Mac or **Ctrl K** on Linux, or click the search glass beside the version number at the bottom of the sidebar, and type: a model (with what it runs on and how busy it is), a machine, a page, a saved engine, a setting (Alerts, Other Machines, Proxy…) or something to do (Connect an Agent, Add a Machine, Copy the API address of a model, Why is it slow?, Test it in the Tuning Lab). Arrow keys move, Enter opens, Esc closes. A few letters are enough: `mr` finds the Machine Room, `notif` the alerts.

**⌘1** to **⌘9** (Ctrl 1 to 9 on Linux) open the pages in the sidebar's order: Monitor, Insights, Usage, Performance, Sessions, Tuning Lab, Machine Room, Gizmo and Settings.

## Settings

Settings has six sections, the same on the Mac (buttons across the top) and on Linux (a rail on the left). The search field (top right on the Mac, top of the rail on Linux) finds any setting by a word it is about and opens its section on it: `share` finds Status Endpoint, `humor` Gizmo's humor. The command palette finds the same settings.

| Section | What's there |
|---|---|
| General | Open at login (Mac), Show Welcome, speed in the menu bar (Mac), text size and contrast, **Storage** (what Tokenmeter keeps on disk, see below), and [updates](Mesh.md#updating-the-machines) for the whole mesh |
| Alerts | The [alerts](Alerts.md) Tokenmeter notifies about, and the ntfy topic that takes them to your phone (On Your Phone) |
| Network | The [status endpoint](Status-Endpoint.md) and keeping this machine to itself, and since 0.9.11 the [OpenTelemetry export](Status-Endpoint.md#opentelemetry-export) (off until switched on). Other machines and what they may read are on the [Mesh page](Mesh.md) |
| Proxies | The [Engine Proxy](Proxy-Mode.md) in front of an inference server and, since 0.8.7, the [MCP Proxy](MCP-Proxy.md) in front of a coding agent's MCP server, and opening either to Docker, VMs and other machines |
| Gizmo | Star economy, humor, notifications, reset, and whether Gizmo is in sync with each connected machine |
| About | Version, project link, and Tokenmeter's own footprint: its share of a processor core, memory, open files against the limit, and the slowest engine refresh of the last five minutes. If its open files or memory keep climbing, or it stays busy with nothing to do, Insights says so |

**Text** sets the text size, Small, Default or Large, on every page but the Machine Room's drawings, and **Higher Contrast** draws the quieter second lines brighter. Even without it, second lines are never drawn fainter than 4.5:1 against the navy (WCAG AA). On Linux the window keeps this itself, in `~/.config/tokenmeter-kde.conf`.

**Storage** (since 0.9.1) lists what Tokenmeter keeps on disk, kind by kind, with its size and how long it is kept: requests, agent reports, the sessions already told, machine history, the Machine Room recording, usage by day and everything else. Three of them can be changed: requests are kept 90 days (7 to 365), agent reports 30 (7 to 90) and machine history 14 (1 to 90); with fewer days, what is older is deleted within the hour (at once with `tokenmeter storage keep`) and more days later don't bring it back; at most 150,000 requests are kept whatever the days. **Export** writes the requests (CSV or JSON, a line a request) or the agent reports (CSV) to your Downloads folder: figures only, never the text of a prompt or an answer. **Copy the History to a Folder** makes a folder there to take to another machine; see [Moving the history to another machine](Troubleshooting.md#moving-the-history-to-another-machine). The same from a terminal: `tokenmeter storage`, `tokenmeter storage keep requests 180`, `tokenmeter storage export requests csv`, `tokenmeter storage copy`.

An empty page says what would fill it and has a button that goes there: Performance and Dig Deeper offer **Set Up an Engine Proxy** and **Connect an Agent** (which time requests one by one for engines that report totals only), Sessions **Connect an Agent**, the Monitor **Add an Engine** and **Add Another Machine**. A button goes once what it leads to is done.

When a port can't be opened, the message names the program holding it and offers a free one: "Port 9000 is used by llama-server (process 4121), so the Engine Proxy can't listen there. Port 9001 is free." with **Use 9001 Instead**. The same for the Mac's status endpoint; the Linux service names the program in its log when its own port is taken.

![Settings on Linux](../images/linux-settings.png)

## Mesh

Under App in the sidebar: the machines running Tokenmeter that belong together, and everything about letting one in. A number on the row says how many machines are waiting.

- **Wants to Join:** machines that asked, with Allow, Not Now and Ignore.
- **In the Mesh:** every member with whether it answers, the address it is read at, the member it is read through when it can't be reached directly, and its version. Remove takes one out on every machine.
- **Found on This Network:** Tokenmeter services heard on the local network, with Add, or Join Its Mesh when this machine is alone and the found one isn't.
- **Add by Address:** for machines on another network, with any port, and what this machine asked and still waits for.
- **Not Let In:** machines put away with Not Now or Ignore, each with Allow After All.
- **This Machine:** whether it finds machines on the network, whether it joins when another machine adds it, and whether machines outside the mesh may read its usage history.
- **Viewers:** phones, tablets and browsers that may read the mesh and change nothing, with Add a Viewer (a code and QR code for ten minutes) and Remove. A viewer reads the [web dashboard](Mesh.md#the-web-dashboard) at `/view/` on any member. On an iPhone or iPad it is added to the Home Screen as an app ([HTTPS with `tailscale serve`](Mesh.md#https-with-tailscale-serve)). When the machine it reads through goes down, it moves to the next member that answers ([more](Mesh.md#when-the-viewers-machine-stops-answering)).

See [The mesh](Mesh.md) for how machines join and what they share.

## Agents

The coding agents that report to Tokenmeter have their own page, under App in the sidebar beside Engines and Settings: install or remove [coding-agent reporters](Coding-Agents.md), Connect an Agent, agents set up in Docker, a VM or on another computer, and the reports folder.
