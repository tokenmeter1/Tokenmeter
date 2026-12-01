# Status endpoint and the `tokenmeter` command

Tokenmeter can answer over HTTP with everything on its Monitor, for scripts, status bars, Grafana or another Tokenmeter.

## Switching it on

- **Mac:** Settings › Network › **Status Endpoint**.
- **Linux:** always on; the service answers it.

Since 0.9.4 the service compresses an answer of a kilobyte or more for a reader that sends `Accept-Encoding: gzip` (`curl --compressed`, every browser, the apps), and keeps the connection open for the next question, as HTTP/1.1 readers expect: for 20 seconds without one, and for up to 64 waiting connections at a time. A reader that sends `Connection: close` or speaks HTTP/1.0 gets one answer and a closed connection, as before. `HEAD` answers as the `GET` without its body. Figures are still sent with `Cache-Control: no-store`; the dashboard's own files under `/view/` carry an `ETag` and are sent again only when the version changed.

It listens on `http://127.0.0.1:7733`:

| Route | Returns |
|---|---|
| `GET /status` | Everything on the Monitor as JSON: servers, totals, GPU, memory, power, today's tokens, the saved engines (no API keys) and the machine itself (`machine`: processor and each core, graphics, memory, thermals, power by part and energy by day, disk and network, headroom for another model, the inference servers' processes, and what the machine is). Add `?history=1` for the last five minutes of samples. With `since=` (seconds since 1970) only the samples after that moment are sent (Linux). A read counts as someone watching, so the service refreshes every two seconds for the next twelve; add `watch=0` when nobody looks at the result (a panel icon, a logger), and with no server running the service then rests at one refresh every ten seconds. |
| `GET /metrics` | The same figures in Prometheus text format |
| `GET /feed` | On Linux, for programs on this machine: several of the service's answers in one request, and only the ones that changed. Name each as `p=` (a GET path with its query, percent-encoded) followed by `h=` (the hash you got for it last time, empty at first), with `r=` (the last `revision` you saw) and `wait=` (seconds to hold the request for news, 10 at most). It answers `{"revision", "answers": [{"index", "hash", "body"}]}` or 204 when nothing changed. The KDE app reads everything through it instead of a timer per answer |
| `GET /live/streams` | Since 0.8.45, while Watch live is on (the Performance page's Watch Live card since 0.8.47): the requests streaming through an Engine Proxy now (the latest 8, each kept 60 s after it ends), each piece as `[ms, kind, chars]` with kind `t` thinking, `a` answer or `x` tool call, and `[ms, kind, chars, text]` for programs on this machine while Show text is on (64 KB a request at most). Pass the `seq` you got as `since=` to get only the new pieces (each request says `from`, the index they start at) and `wait=` (seconds, 25 at most) to hold the answer for news. Paired viewers get the ticks without text. Held in memory only and never saved |
| `GET /xray/tools?days=&agent=` | Since 0.8.53: each tool's calls across sessions over `days` (1, 7 or 30): calls, success, median and p90, the time on the critical path, retries, where its time went, tokens back, and the window before; with its slowest and failed calls |
| | Since 0.8.102 the `/xray` answers are worked out beside the service's main work, so a long one (a month of sessions) no longer holds up `/status`, the proxies or the other pages; two asks for the same answer share one telling |
| | Since 0.9.0 `GET /xray` and `GET /performance` carry `"reading": true` while the service is still reading its saved history (just after it starts, or while it moves an earlier version's files into its database) |
| `GET /models?range=` | Since 0.9.10: the [Models page](Features.md#models). `rows`, one for each model that answered a request in the range (`requests`, `typicalWrite`, `typicalFirstToken`, `cacheRate`, `tokensPerWattHour`, `known` endings and the share `notFinished`, `lastRan`, `machines`); `machines`, this one (`"id": "here"`) and each other member of the mesh, with its memory, its model `files` (`name`, `source`, `path`, `bytes`, `modified`, `lastRan`) and `footprints` (the most memory a server reported with a model loaded, by `model`, `engine` and `context`); `choices`, `idleDays` and `idleBytes`. Not among the pages a read-only viewer may ask for |
| `GET /models/fit?model=&context=` | Since 0.9.10: for each machine a `verdict` (`fits`, `tight`, `no` or `unknown`), `needGB` against `roomGB` of `roomName`, a `grade` (`measured`, `calculated` or `estimate`) and `basis`, one sentence on what the figure rests on. `context` is optional. Nothing is loaded or sent to a model |
| `GET /storage` | Since 0.9.0: the history database (`tokenmeter.db`): its size in bytes, its layout number, how many requests, replies and kept sessions it holds, the files set aside in `before-sqlite` with their size, and any file that couldn't be moved in and why. `POST /storage` with `{"remove": "before-sqlite"}` deletes the set-aside files. Since 0.9.1 also `kinds` (each kind kept on disk with `id`, `title`, what it `holds`, its `bytes`, the `days` it is kept and, where they can be set, `least`, `most` and the `setting` to send), `folder` and all of it in `bytes`, `exportsTo`, and the last `export` asked for (`kind`, `format`, `path`, `rows`, `bytes`, `done`, `problem`). `POST /storage` takes `{"keep": {"requests": 7 to 365, "replies": 7 to 90}}` (what is now too old goes within the hour, or at once with `"now": true`) and `{"export": {"kind": "requests" \| "replies" \| "everything", "format": "csv" \| "json"}}` (`everything` copies the whole history to a folder, for [another machine](Troubleshooting.md#moving-the-history-to-another-machine)); the file is written beside the service's other work, and `GET /storage` says when it is done. This machine only |
| `GET /agents/live` | Since 0.8.53: what coding agents are running now, from their reporters and the MCP Proxy: `running` (tool calls, model requests and tasks, the longest first, a tool call `late` past its p90 this week or 30 s) and `recent` (the latest 200 that ended, the newest first), each with its task's `link` on the Sessions page. Held in memory only |
| `POST /live/watch` | From this machine only: `{"on": true, "text": false}` switches Watch live on (ticks only) or `"text": true` with the text; `{"on": false}` switches it off and forgets everything. It turns itself off after 30 minutes, or once nothing has asked for the streams for 90 s |
| `GET /river?span=&by=&only=` | Since 0.8.75: the Monitor's [Token river](Features.md#monitor) for `span` (`minutes`, `hour` or `day`), stacked `by` `server`, `machine`, `model` or `agent`, `only` a comma list of chart keys (one picked server). `times` (seconds since 1970) and `bands`, each with `output`, `input` (new prompt tokens) and `cached` tokens a second per time; `surges` (`time`, `ratio` over the usual flow, `total`), `peakOutput`, `peakInput`, `inputKnown` (some server counts prompt tokens) and `quiet` (nothing flowed in the last two samples) |
| `GET /machine/history` | The Servers page's charts: five minutes of every refresh (`recent`) and a day of one point a minute (`minutes`). `?since=` and `?minutesSince=` (seconds since 1970) send only newer points |
| `POST /v1/agent-reports` | Takes [coding-agent reports](Coding-Agents.md); from another machine only with the agents' key, while Accept Agent Reports From Other Machines is on |
| `GET /agents/setup.py`, `GET /agents/kit` | The agent setup script and reporters, with the agents' key, for [an agent on a VM or another computer](Coding-Agents.md#agents-somewhere-else) |
| `GET /mesh`, `POST /mesh` | On Linux, for programs on this machine: the [mesh](Mesh.md) (members, machines asking to join, the ones put away, whom this machine asks, and the services `found` on the local network) and one decision, such as `{"allow": "spark-2"}`, `{"notNow": …}`, `{"ignore": …}`, `{"reconsider": …}`, `{"remove": …}`, `{"add": "host:port"}` or `{"join": "host:port"}`. `POST /mesh/hello`, `POST /mesh/sync` and `GET /mesh/relay` are what the services say to each other |
| `GET /view/` | The [web dashboard](Mesh.md#the-web-dashboard) (`/view/app.js`, `/view/style.css`, the Machine Room's painters `/view/campus.js` and `/view/inside.js`, and since 0.8.16 the home-screen app's `/view/manifest.webmanifest`, `/view/sw.js` and `/view/icons/icon-180.png`, `-192.png`, `-512.png`), to anyone who reaches the port: its files hold no figures, and its pages read as a paired viewer. Since 0.8.12. |
| `POST /alerts/test`, `GET /alerts/new-topic` | [Alerts on your phone](Alerts.md#on-your-phone): send a test alert to the ntfy topic set in Settings (what ntfy said shows a moment later in `GET /settings` as `alertNtfyStatus`), and a new private topic's address to fill in. This machine only. Since 0.8.17. |
| `GET /alerts/log?limit=` | Since 0.8.81: the last 30 days of [alerts](Alerts.md), newest first: `entries` (`time`, `title`, `body`, `severity` `critical`, `warning` or `info`, `resolved` for an all clear, `machine` it is about, `outcome` and `outcomeText`, `channels` each with `channel` and `problem`), plus `sender` (the machine of the mesh that sends alerts now), `limit` (the rate limit in words) and `channels` set here. `POST /settings` takes `alertRateCount` (1 to 60) and `alertRateMinutes` (0 to 60, 0 is no limit). |
| `POST /alerts/channels` | Since 0.8.82: [alert channels](Alerts.md#email-webhooks-pushover-and-gotify). `{"action": "add", "kind": "email" \| "webhook" \| "pushover" \| "gotify", "name", "minSeverity", "quietFrom", "quietTo", "url", "format" (generic, slack, discord), "user", "server", "port", "security" (starttls, tls, none), "from", "to": [...], "secret"}`, `{"action": "update", "id", "name"?, "minSeverity"?, "quietFrom"?, "quietTo"?, "secret"?}` (`id` `ntfy` for the phone's topic) or `{"action": "remove", "id"}`. Answers with the settings; a refusal says why (400). `GET /settings` lists `alertChannels` (each with `secretSet`, never the secret, its `summary` and last `status`), `alertNtfyMinSeverity`, `alertNtfyQuietFrom`, `alertNtfyQuietTo`, `alertHeartbeatURL` and `alertHeartbeatStatus`; `POST /settings` takes `alertHeartbeatURL`. `POST /alerts/test` takes `{"channel": "<id or name>"}` to test one channel. This machine only. |
| `GET /alerts/machines`, `POST /alerts/remote`, `POST /alerts/copy` | Since 0.8.83: [another machine's alerts](Alerts.md#setting-another-machines-alerts). `GET /alerts/machines` lists this machine and the members; `POST /alerts/remote` `{"machine": <id or name>, "action": "get" \| "settings" \| "channels" \| "test", "fields": {…}}` reads or changes a member's alerts as `POST /settings`, `POST /alerts/channels` and `POST /alerts/test` would there, answering with its settings (with `machine`, never secrets); `POST /alerts/copy` copies this machine's channels, ntfy topic and rate limit, secrets included, to every member, answering `{"machines": [{"name", "done", "problem"}]}`. This machine only. |
| `POST /mesh/alerts` | Members only, signed, with the body and answer sealed with the asking member's key: what `POST /alerts/remote` and `POST /alerts/copy` ask of another member. Since 0.8.83. |
| `GET /targets`, `POST /targets`, `GET /targets/normal` | Since 0.8.84: [targets](Targets.md). `GET /targets` answers `machine`, `targets` (each with `id`, `server`, `model`, `figure` `firstToken` \| `writeSpeed` \| `wholeRequest` \| `success` \| `up`, `threshold`, `percent`, `days`, `alert`, `sentence`, `scope`, `text`, and `status`: `state` `nothing` \| `tooFew` \| `ok` \| `burningFast` \| `burningSteadily` \| `usedUp`, `judged`, `inScope`, `met`, `share`, `budgetLeft`, `burn5m`, `burn30m`, `burn1h`, `burn6h`, `misses`) and `servers` seen here with their models; viewers may read it. `POST /targets` takes `{"action": "add", "server", "model"?, "figure", "threshold"?, "percent", "days"?, "alert"?}`, `{"action": "update", "id", …}` or `{"action": "remove", "id"}` (this machine only). `GET /targets/normal?server=&model=&figure=` suggests a value from the last 7 days. Since 0.8.85, `POST /targets/check` takes a target as it would be added and answers how it would have done on each of the last 7 days (`days`, `worstHour`, `worstMissed`, `worstOf`, `sentence`), changing nothing. Since 0.8.93 the server `*` is every server of the machine; `GET /targets` adds the targets of the other mesh members (each row with `machine` and `machineID`) and `machines` (`id`, `name`, `here`, `canSet`, `note`, `servers`); `POST /targets`, `POST /targets/check` and `GET /targets/normal` take `machine` (a member's id or name, or `all` to add on this machine and every member, answered with `results`). Members ask each other over the sealed `POST /mesh/targets`. `/metrics` adds `tokenmeter_target_budget_remaining` and `tokenmeter_target_burn_rate`. |
| `GET /bench`, `GET /bench/run?id=`, `POST /bench/run`, `POST /bench/cancel`, `DELETE /bench/run?id=`, `POST /bench/note`, `GET /bench/file?id=`, `GET /bench/compare?a=&b=`, `POST /bench/check` | Since 0.8.89: standard runs. `GET /bench` answers `recipes` (`id` such as `core-v2`, `title`, `purpose`, `hash`, `label`, `steps`), `servers` a run can go against (`id`, `title`, `stop` `enforced` or `asked`, `overNetwork`), `runs` kept here newest first without their samples, `progress` (`phase` `waiting`, `fitting`, `warming`, `steady` or `running`, `step`, `checks`, `waitUntil`) and this installation's `publicKey`. `POST /bench/run` with `{"server", "recipe": "core-v2", "anyway": false, "note"}` waits up to 10 minutes for a quiet machine (`anyway` starts at once and the result is Unofficial). `GET /bench/run` answers the `run` with every sample, `signature` (`valid`, `changed` or `unsigned`), `official` and `unofficialBecause`. `GET /bench/file` is the signed `.tmbench` file (no server, machine name or note, times moved to midnight UTC). `POST /bench/check` with a `.tmbench` body answers its `signature`, `knownRecipe` and the run in it. Starting, stopping, deleting and notes are for programs on this machine only. Since 0.8.94 `GET /bench` also has `elsewhere` (each other mesh member's `id`, `name`, its `state` or a `problem`) and `references`, and `POST /bench/run` and `POST /bench/cancel` take `from` (a member's id) to start or stop a run there, against that member's servers. |
| `GET /mesh/bench`, `POST /mesh/bench` | Members only, signed: one member reads another's standard runs, or starts (`{"action": "run", "server", "recipe", "anyway", "note"}`) or stops (`{"action": "cancel"}`) a run there. No prompt on that machine: being in the mesh is the permission. Since 0.8.94. |
| `GET /spend`, `POST /spend` | Since 0.8.86: the [cost ledger](Spend.md). `GET /spend?hours=24&by=key\|model` answers `machine`, `hours`, `by`, `rows` (each `name`, `key` when by key, `requests`, `prompt`, `cached`, `output`, `spent` reported, `wouldCost` calculated, and `with`: the models a key used or the keys a model served), the totals `spent` and `wouldCost` (never added together), `hourly`, `priced` and `priceChanges`; viewers may read it. `POST /spend` `{"action": "name", "key", "name"}` names a key. Since 0.8.87 the answer also has `notices` (each `id`, `kind` `spike` \| `newKey` \| `cap`, `key`, `name`, `severity`, `title`, `text`, `money`, `usual`, `reported`, `factors`, `details`, `who`) and `settings` (`factor`, `floor`, `fewest`, `newKey`, `caps`, `alert`); `POST /spend` also takes `{"action": "cap", "key", "dollars"}` and `{"action": "rules", "factor"?, "floor"?, "newKey"?, "alert"?}`. This machine only. |
| `POST /mesh/alert` | Members of the mesh only: another member hands its alerts to this machine, the mesh's sender (`{"alerts": [...]}`). Answers `{"taken": n}`, 0 when no channel is set here. Since 0.8.81. |
| `POST /viewer/pair`, `POST /viewer/session`, `POST /viewer/signout`, `GET /viewer` | [Viewers](Mesh.md#viewers-phones-tablets-and-browsers): pairing a phone or browser with the code from the Mesh page, a cookie for an app's web view, signing out, and who the viewer is with the mesh's machines. Since 0.8.10. |
| `GET /mesh/install`, `POST /mesh/install` | For programs on this machine: [installing the service on another machine](Mesh.md#installing-on-another-machine). The answer has the `candidates` known here, the `packages` (platforms) this machine can install, the `command` to paste, whether it is `offered` now, and the `jobs` with their steps. `{"host": "user@machine"}` starts an install over SSH; `{"offer": true}` lets other machines fetch `GET /mesh/install.sh` and `GET /mesh/package?platform=linux-aarch64` for half an hour |
| `GET /updates`, `POST /updates` | For programs on this machine: [updates](Mesh.md#updating-the-machines). The answer has this machine's `version`, the `state` (`current`, `available`, `downloaded`, `checking`, `downloading`, `installing`), the later version `available` and where it is `from`, a `problem`, the version kept to go back to (`previous`), the mesh's settings (`check`, `source`, `action`) and each of the `members` with its version and standing. `{"check": true}` looks now, `{"download": true}` fetches, `{"install": "here"}` or `"all"` installs, `{"back": true}` goes back, and `{"updateCheck": "off"}`, `{"updateSource": "folder"}`, `{"updateAction": "install"}` change the settings. `GET /mesh/update`, `GET /mesh/update/package` and `POST /mesh/update` are what the members ask each other |
| `GET /tools` | For programs on this machine: the [MCP servers](Coding-Agents.md#mcp-servers-and-tool-hosts) the coding agents named. `servers` has each one's `name`, the `agents` using it, its `host` and `port` or `command`, where it runs (`kind`: `here`, `member`, `elsewhere` or `outside`, and `machine`), the `process` behind its port when it is on this machine or a member (`listening`, `name`, `pid`, `cpu`, `memoryGB`) a `detail` line and, when two [MCP Proxies](MCP-Proxy.md#two-proxies-one-server) timed it, a `split` line and (since 0.8.20, when the calls were matched one by one) `pairs`: the `calls` of the last `hours`, and the `middle` and `slowest` call, each with `seconds`, `inServer`, `onTheWay` and `end`; `hosted` lists the servers other machines' agents use on this one; `hosts` maps member ids to the servers on them. `tokenmeter tools` prints it. Since 0.8.3. |
| `POST /gizmo/guide` | A page opened (`{"page": "usage"}`): whether Gizmo stands there, what he wears, his notes, the note he pops up with if any, and the page's tour |
| `GET /gizmo/notes?page=` | The same without opening the page: nothing pops up and nothing is remembered |
| `GET /gizmo/explain?figure=` | What a figure is (`monitor.gpu`), and what Gizmo's notes say about it now; 404 for an unknown figure |
| `POST /gizmo/ask` | Ask Gizmo about a page (`{"page": "usage", "question": "…"}`): starts the answer and returns it as `working`; 409 with the reason when Ask Gizmo is off, the question is empty, one is being answered or no model is running |
| `GET /gizmo/ask` | The latest question and its answer (`working`, `done` or `failed`); 404 when nothing has been asked |
| `GET /gizmo/glossary` | Every figure Gizmo explains; `?page=` for one page's, `?q=` for those matching words ("where is first token") |
| `GET /setup`, `POST /setup` | The Welcome page: what Tokenmeter is for, its five steps (each under its part of the page), how many are done, whether its row is in the sidebar and Gizmo's line. `POST` `{"shown": false}` closes it, `{"shown": true}` brings it back |
| `GET /palette?q=` | On Linux, the command palette's matches for what was typed: models, machines, actions, pages and settings, best first in each section |
| `GET /empty` | On Linux, what each page says when it is empty (`monitor`, `usage`, `performance`, `sessions`, `dig`, `engines`): a title, a text and the buttons, as command palette actions |
| `POST /proxies/port` | On Linux, moves an Engine Proxy to another listen port: `{"id": …, "listenPort": 9001}`. `GET /proxies` gives an Engine Proxy that can't listen its `problem`, and `freePort` and `freeAction` when another port would do |
| `GET /mcp-proxies`, `POST /mcp-proxies`, `DELETE /mcp-proxies?id=` | For programs on this machine: the [MCP Proxies](MCP-Proxy.md). Each of `proxies` has its `id`, `name`, `listenPort`, `target` (the server, without a query), `clientURL` (what an agent uses), `network` and `networkURLs`, the `calls`, `failed` and `seconds` that went through since the service started, the last `client`, a `detail` line and a `problem` when it can't listen. `POST` adds one: `{"name": "search", "url": "http://rack-2:8931/mcp"}`, with `listenPort` to choose the port. `POST /mcp-proxies/network` (`{"id": …, "network": true}`) opens one to other machines and `POST /mcp-proxies/port` moves it. Since 0.8.7. |
| `GET /mcp-proxies/settings`, `POST /mcp-proxies/rewire` | For programs on this machine: the MCP servers in the agents' settings files here (`servers`: `title`, `file`, `name`, `kind` `url` or `command`, `shown`, `proxied`, `action`), and putting one behind the MCP Proxy or taking it out: `{"file": "~/.copilot/mcp-config.json", "server": "search", "on": true}`. Since 0.8.7. |
| `GET /settings/search?q=` | On Linux, Settings' search field: the settings matching what was typed, best first, each with its part and section |
| `POST /mcp` | Tokenmeter's [MCP server](MCP-Server.md) for coding agents, to programs on this machine only |

It is read-only (apart from agent reports, and the MCP server's Tuning Lab runs and task reports) and has no key for reading. Agent reports and the agent setup files from another machine need the key shown in the Agents page → Connect an Agent (`Authorization: Bearer <key>`); reports from this machine need none.

```sh
curl -s http://127.0.0.1:7733/status | jq '.servers[] | {model, port}'
```

## The `tokenmeter` command

On the Mac, link it first (see [Install on macOS](Install-macOS.md#the-tokenmeter-command)). On Linux, the installer puts it in `~/.local/bin`.

```sh
tokenmeter status            # the machine, then a line per server
tokenmeter status --json     # the status JSON
tokenmeter tps               # tokens per second now, as a bare number
tokenmeter metrics           # the Prometheus text
tokenmeter status --host studio.local    # ask another machine's Tokenmeter
tokenmeter mcp               # an MCP server for coding agents (see MCP server)
tokenmeter tools             # the MCP servers your agents use, and where each runs
tokenmeter mcp-wrap --name files -- npx …   # time a local MCP server's calls (see MCP Proxy)
```

`--port` picks a port other than 7733.

### In a status bar

`tokenmeter tps` prints one number, which fits SketchyBar, Raycast, Waybar, polybar and the like. For example, a SketchyBar item:

```sh
sketchybar --add item tps right --set tps update_freq=2 script='sketchybar --set tps label="$(tokenmeter tps) tok/s"'
```

## Let other machines read it

The Linux service (and the Mac's background service) answers other machines from the start, so the machines of your [mesh](Mesh.md) can read each other. Switch **Keep This Machine to Itself** on to close it.

### Mac

**Keep This Mac to Itself** is under Settings › Network, below Status Endpoint.

### Linux: let other machines read this one

**Keep This Machine to Itself** is under Settings › Network. It is off unless you switch it on, takes effect at once, and the section shows the address to give the other machine. Starting the service with `tokenmeter serve --network` does the same whatever the setting says.

Other machines can read `/status`, `/metrics` and `/machine/history` only. The status report lists your saved engines by name, kind, address and port, so a machine watching this one can [show them](Engines.md#showing-a-whole-other-machine). API keys, your usage history and settings stay on this computer.

**Share Usage History Outside the Mesh**, on the Mesh page under This Machine, is separate and off by default. The machines of this machine's [mesh](Mesh.md) read its history either way; switched on, every other machine can also read `/shared/history`: your tokens by day, model and client, the log of finished requests and how long each server was busy; `/shared/insights`, your findings and forecasts; and `/shared/room`, the Machine Room's recording of this machine, which another machine uses to fill in a stretch it wasn't running. A Tokenmeter that has added this machine uses it to [show your Usage and Performance with its own](Engines.md#one-usage-and-performance-for-all-your-machines).

If this computer has a firewall, allow port 7733. On Fedora:

```sh
sudo firewall-cmd --add-port=7733/tcp --permanent && sudo firewall-cmd --reload
```

Then, from another machine: `tokenmeter status --host <this machine>`, or add it on that machine's **Mesh** page.

## Grafana

Point a Prometheus scrape job at the machine:

```yaml
scrape_configs:
  - job_name: tokenmeter
    scrape_interval: 15s
    static_configs:
      - targets: ['studio.local:7733']
```

The machine must let other machines read it (above). Run `tokenmeter metrics` to see the metric names to graph.

Since 0.9.11 there is a board to import: [`docs/grafana/tokenmeter.json`](../grafana/tokenmeter.json). In Grafana choose **Dashboards › New › Import**, upload the file and pick your Prometheus data source. It shows what is being written now, speed by server, the load, the machine (GPU, power, memory) and your [targets](Targets.md), with a **Machine** picker when several machines are scraped.

![The Grafana board](../images/grafana-board.png)

## OpenTelemetry export

Since 0.9.11, for those who already run a collector: **Settings › Network › OpenTelemetry Export** sends the same figures to it as OTLP over HTTP (JSON), under the same names, so the board above reads them whichever way they came. It is off until you give an address and switch it on, and each machine sends its own.

- **Collector:** the address of an OTLP/HTTP receiver, such as `http://localhost:4318` for an OpenTelemetry Collector or Grafana Alloy on the same machine. `/v1/metrics` is added unless the address already ends in it. The body is JSON, which the OpenTelemetry Collector and Grafana Alloy take as they are; from there the figures go on to Prometheus, Grafana Cloud, Datadog, Honeycomb or wherever your collector already sends. A hosted service can be given directly where its OTLP address accepts JSON.
- **Headers:** what the receiver wants as a key, one on a line: `x-honeycomb-team: your-key` or `Authorization: Basic …`. Their values are kept by the service and never shown again, here or by `GET /otlp`.
- **Send every:** 15 seconds to 5 minutes; a minute unless changed.

What is sent is exactly what `/metrics` lists: counts, speeds and sizes for each server (labelled with its engine, model, host and port), the machine's GPU, power and memory, today's tokens and requests, and your targets. No prompt, no reply and no client's name. The machine's name goes along as `host.name` and `service.instance.id`. Levels are sent as gauges; the three counts since a server started (`tokens_generated_total`, `prompt_tokens_total`, `requests_total`) as cumulative sums that begin when the server did. Settings shows when it last sent and what the collector answered.

| | |
|---|---|
| `GET /otlp` | From this machine only: `enabled`, `endpoint`, `target` (where it posts), `headerNames`, `seconds`, `status` and `points` (values in one export) |
| `POST /otlp` | From this machine only: `{"enabled": true, "endpoint": "http://localhost:4318", "headers": "name: value", "seconds": 60}`, each optional. An empty `endpoint` switches the export off |
