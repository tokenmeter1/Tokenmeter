# Coding agents

A coding agent can report the requests it makes, so Tokenmeter knows what no server tells it: which agent asked, for which project, and how long the first token took. Its tokens are then counted under the agent's name in Usage (By Client), and the Monitor's **Agents Live** card shows its model requests and tool calls as they happen, the running ones on top.

The reports also feed the [Sessions](Features.md#sessions) page: when each task (your prompt to the agent's final answer) starts and ends, each tool's run (by name only), automatic retries and compactions, so tool time and tasks there are as the agent reported them rather than guessed.

Reports carry the server, model, token counts and timings, never a prompt, a reply or a tool's arguments or output. Reports about servers Tokenmeter doesn't watch (a cloud provider, say) are ignored, so an agent can report everything and only its requests to your own servers count.

## Installing a reporter

The **Agents** page (under App in the sidebar) lists every agent Tokenmeter can teach to report, with what it reports. **Install** puts the reporter in place, **Remove** takes it out again, and a reporter from an older Tokenmeter shows **Update**. Restart the agent after installing. Agents that aren't in their usual folder are folded under **Not Found on This Mac** (on Linux, Not Found on This Computer), each with the folder Tokenmeter looked in and a **Set Up…** button; see [Agents somewhere else](#agents-somewhere-else).

| Agent | How it reports | What Tokenmeter gets | Left to do |
| --- | --- | --- | --- |
| oh-my-pi | An extension, `~/.omp/agent/extensions/tokenmeter.ts` | Everything: every request with the wait for the first token, tasks, tools, retries, compaction | Restart omp |
| Claude Code | Hooks in `~/.claude/settings.json` that read the session transcript | Each reply's tokens and time, tasks, tools, compaction. **No wait for the first token**: Claude Code has no hook around a request, so times run from the previous step to the reply's end | Point `ANTHROPIC_BASE_URL` at a server that speaks Anthropic's Messages API (llama.cpp's llama-server does) |
| Codex | Hooks in `~/.codex/hooks.json` around every model request | Every request's tokens and time, tasks, tools, retries, compaction. **No wait for the first token** | Approve the new hooks when Codex asks at its next start. Use a `model_providers` entry with a `base_url`, or `--oss` |
| GitHub Copilot CLI | Hooks in `~/.copilot/hooks/tokenmeter.json`; the session's `events.jsonl` is read when the agent stops | Each model call's tokens and time, tasks, tools. Replies arrive when the agent stops, not live | Set `COPILOT_PROVIDER_BASE_URL` (Copilot CLI's setting for your own or a local model) |
| Mistral Vibe | Hooks in `~/.vibe/hooks.toml`; the session's journal is read at the end of a turn | **Partial**: each reply's tokens, tasks and tools; **no times** for replies. The journal's format isn't documented, so this may stop finding replies after a Vibe update | Use a local provider for the active model in `~/.vibe/config.toml` |
| Pi | An extension, `~/.pi/agent/extensions/tokenmeter.ts` | Everything: every request with the wait for the first token, tasks, tools, compaction | Restart Pi |
| OpenCode | A plugin, `~/.config/opencode/plugins/tokenmeter.ts` | Everything: every request with the wait for the first token, tasks, tools, retries, compaction. **OpenCode 2 only** | Restart OpenCode |
| OpenClaw | A plugin, `~/.openclaw/extensions/tokenmeter/` | Every request with the wait for the first byte, tasks, tools, compaction. Tokens arrive when a run ends, because OpenClaw's request hooks carry none | Run `openclaw plugins enable tokenmeter` and `openclaw config set plugins.entries.tokenmeter.hooks.allowConversationAccess true` (the plugin reads only each message's role, model, usage and stop reason), then restart the gateway |
| Hermes Agent | A plugin, `~/.hermes/plugins/tokenmeter/` | Everything: every request with the wait for the first token, tasks, tools, retries, compaction | Run `hermes plugins enable tokenmeter`, then restart Hermes |
| DeepSeek Harness | A plugin, `~/.dsh/tokenmeter/tokenmeter.mjs`, added to each profile's `cordis.patch.yml` | Every request through its OpenAI-compatible providers with the wait for the first token, turns, tools, retries, compaction. Its own DeepSeek providers aren't reported | Restart dsh. Run dsh once before installing; a profile made later needs Install again |

The hooks (Claude Code, Codex, Copilot CLI, Vibe) run one small script, `~/.tokenmeter/agents/tokenmeter_hook.py`, with **python3**, which macOS has once the Xcode command line tools are installed and Linux distributions have by default. Installing adds Tokenmeter's hooks next to the ones you have and leaves those alone; Remove takes out only Tokenmeter's.

For an agent whose reporter can't time requests, or to see every request whatever the agent, [the Engine Proxy](Proxy-Mode.md) times each request at the server's door, first token included.

## Connect an Agent

**Connect an Agent…** (on the Agents page) puts everything an agent needs in one place. Pick the agent and where it runs: **On This Computer** (On This Mac), **In a Docker Container**, or **On a VM or Another Computer**. When Insights notices a container or another computer calling a model without a reporter, its finding opens this at the right place.

1. **Point the agent at the model.** It shows the model's address to use as the agent's base URL from there. Inside a container, `127.0.0.1` is the container itself: on Linux the address is Docker's bridge (`172.17.0.1`), or `host.docker.internal` when the container was started with `--add-host=host.docker.internal:host-gateway`; on a Mac, `host.docker.internal`. A VM or another computer gets this computer's network addresses. On Linux, Tokenmeter also sees when the model listens on `127.0.0.1` only, which a container or VM can't reach, and offers to open its [proxy](Proxy-Mode.md) in front of the model to them, with **Undo**.
2. **Let it report who is calling.** On this computer, install the reporter (or choose the agent's folder). In a container or a VM, the steps below.
3. **Restart the agent and send it one prompt.**

The **Live Check** beside the steps turns green as each part arrives: a request reached the model (through the Engine Proxy, with the address it came from), the reporter said hello, and the first request came in under the agent's name. When a check stays grey, the box below it says what to try. Nothing is sent to test it: Tokenmeter only watches what the agent sends anyway.

## Agents somewhere else

Connect an Agent's second step, for each place:

**In another folder.** Choose the agent's own folder, the one it uses instead of `~/.claude`, `~/.codex` and so on, and **Use This Folder and Install**. Tokenmeter remembers the folder for that agent and looks there from now on. The row's **…** menu changes it later or goes back to the usual folder. Claude Code, Codex, Copilot CLI and Vibe also say where their folder is through `CLAUDE_CONFIG_DIR`, `CODEX_HOME`, `COPILOT_HOME` and `VIBE_HOME`; Tokenmeter reads those from your login shell, so an agent moved that way is found without choosing anything.

**In a Docker container.** Two steps, with no network and no port to open:

1. Share Tokenmeter's folder with the container: `docker run -v ~/.tokenmeter:/tokenmeter …`, or under the service's `volumes:` in a compose file.
2. Inside the container, run `python3 /tokenmeter/kit/setup.py install <agent>` (add `--name dev-box` to give it a name; the container's host name otherwise).

Tokenmeter keeps every reporter and the setup script in `~/.tokenmeter/kit`. The script installs the reporter just as the Agents page does, tells the container's reporters to write to the shared reports folder and to sign their reports with the container's name, and says hello: the agent appears at once under **Elsewhere** as waiting, and turns green on its first request. Requests to `host.docker.internal`, `host.containers.internal` and the like count as the host's own servers. The container needs python3; run the command again when the container is made anew, or add it to the image. Share the folder at `/tokenmeter` only, not also at the container's own `~/.tokenmeter` (the setup script notices either, even when the same folder is mounted twice), or the reports can't carry the container's name. Since 0.9.3 an agent that was already running when the script ran follows it within a few seconds; before, it went on writing to the container's own folder, which Tokenmeter never sees, until it was restarted.

A VM that shares a folder with the host (UTM, Parallels, virtiofs and the like) works the same way: share `~/.tokenmeter` and run `setup.py` from the shared copy of `kit`.

**On a VM or another computer.** Over the network, when no folder is shared:

1. Switch on **Accept Agent Reports From Other Machines**. This opens the [status endpoint](Status-Endpoint.md) to your network (as it is unless Keep This Machine to Itself is on); reports and the setup files then need Tokenmeter's key.
2. Pick the address the other machine reaches this one at (a VM usually reaches its host at its bridge address, such as 192.168.64.1 in UTM or 192.168.122.1 with libvirt), and run the command Connect an Agent shows there:
   `curl -fsS 'http://192.168.1.30:7733/agents/setup.py?key=…' | python3 - install claude-code`

The script comes from Tokenmeter with its address and key written in. It downloads the reporter, installs it, and has every reporter on that machine post its reports to Tokenmeter instead of writing a file. Nothing else is installed there; it needs python3 and curl. **New Key** makes a new key, and machines set up with the old one stop being heard until they are set up again.

**Forget** takes an agent off the Elsewhere list; `setup.py remove <agent>` there stops it reporting.

Since 0.9.3 every machine of the mesh lists the agents set up elsewhere that report to the others too, marked **reports to** that machine; they come with its shared history, within half a minute, and only the machine they report to can forget them. The Monitor's **Named Requests** lists the latest requests of every agent on every machine, with a **Machine** column: the container, VM or computer the agent runs in, or the Tokenmeter it reports to. Requests to a server no machine watches are listed too; only those to a watched server count as its usage.

## MCP servers and tool hosts

Since 0.8.3 Tokenmeter gives every tool call its MCP server and the machine that server runs on, so a session's tool time is split by server and machine. Two things make that possible.

**The reporter sends the agent's server list.** When a task starts, the reporter reads the agent's own MCP settings and sends, for each server, its name and either its host and port or the name of the program the agent starts. Nothing else leaves the settings: no arguments, headers, environment or tokens, and of a URL only the host and port. The list is sent once a session and again when it changes.

| Agent | Where its servers are read from | How its MCP tools are named |
| --- | --- | --- |
| Claude Code | `~/.claude.json` (also this project's entry in it), the project's `.mcp.json` | `mcp__<server>__<tool>` |
| Codex | `[mcp_servers.<name>]` in `~/.codex/config.toml` | `mcp__<server>__<tool>` |
| GitHub Copilot CLI | `~/.copilot/mcp-config.json`, the project's `.mcp.json` | not documented; told with the list |
| Mistral Vibe | `[[mcp_servers]]` in `~/.vibe/config.toml` | `<server>_<tool>`, told only with the list |
| oh-my-pi | `~/.omp/agent/mcp.json`, the project's `.mcp.json` and `.omp/mcp.json` | `mcp__<server>_<tool>`, lower case |
| Pi | `~/.pi/agent/mcp.json`, the project's `.pi/mcp.json` | `mcp__<server>__<tool>` |
| OpenCode | `mcp` in `opencode.json` or `opencode.jsonc`, yours and the project's | `<server>_<tool>`, told only with the list |
| OpenClaw | `mcp.servers` in `~/.openclaw/openclaw.json` | not documented; told with the list |
| Hermes Agent | `mcp_servers` in `~/.hermes/config.yaml` (needs PyYAML, which Hermes uses) | `mcp_<server>_<tool>` or `mcp__<server>__<tool>` |
| DeepSeek Harness | the `@deepseek-ai/dsh-mcp-client` entries of each profile's `cordis.patch.yml` under `~/.dsh/profiles/` (entries written as a block, a field a line) | `mcp__<server>__<tool>` |

None of this was tried against a running agent: the file places and tool names are from each agent's documentation. Where a name doesn't split as the table says, the tool counts as one of the agent's own, and Tool Time by Server leaves it there. Reinstall a reporter from the Agents page to get the one that sends the list.

**Tokenmeter places each server on a machine.** A program the agent starts runs on the agent's own machine. A server reached over the network is matched to a machine of the [mesh](Mesh.md) by the names and addresses that machine goes by; a host that is no member is "outside the mesh" (a cloud server, say).

- **Agents** page, **MCP Servers:** every server the agents named, which agents use it and where it runs. For a server on this machine or on a member, the process that listens on its port, with its CPU and memory. The member is asked only while this page (or `tokenmeter tools`) is looked at.
- **Sessions**, **Tool Time by Server:** a session's tool time by MCP server and machine, with the agent's own tools as one row.
- **Mesh** page: a member that agents use an MCP server on says **hosts tools** and names them. A machine with only an MCP server on it is a full member: install the service there and it reports processor, memory, disk and network like any other.
- **Machine Room** (since 0.8.5): a teal workshop on each machine that runs MCP servers, with tiles on their way to it while an agent waits on a call. See [Machine Room](Features.md#machine-room).
- **Doctor** (since 0.8.5): two findings from the last hour of the sessions reported to this machine. **Waiting on a tool host** when an agent spent at least 40% of its working time (model requests and tools, not time waiting for you) and at least a minute in one MCP server's calls, and the machine that server runs on was at 85% of its processor or more, or under memory pressure, in the minutes of those calls. **Most of the time goes to a tool** when the share is half or more and the machine was not busy, or its figures aren't here (a server outside the mesh, or a member whose charts haven't arrived). The host's figures are the one-a-minute history each member already keeps, so nothing new is measured.

- **MCP Proxy** (since 0.8.7): for an agent with no reporter, or to see each call's size, put a server behind the [MCP Proxy](MCP-Proxy.md) with **Time Through the MCP Proxy** on the Agents page.

A process is found by the port it listens on, among the processes of the user the service runs as. A server run by another user or inside a container shows as listening, without figures. An MCP server on a machine without Tokenmeter is shown by its host only.

`tokenmeter tools` prints the same list; `GET /tools` answers it as JSON.

## Any other agent, script or hook

Append one JSON line per finished request to `~/.tokenmeter/reports/<agent>.jsonl`. This works whether or not Tokenmeter is running:

```sh
mkdir -p ~/.tokenmeter/reports
printf '%s\n' '{"v":1,"event":"reply","agent":"my-script","baseUrl":"http://127.0.0.1:1234/v1","model":"gemma-3","promptTokens":900,"outputTokens":120,"durationMs":3000}' \
  >> ~/.tokenmeter/reports/my-script.jsonl
```

Or post the same line to the [status endpoint](Status-Endpoint.md) at `POST http://127.0.0.1:7733/v1/agent-reports`.

The full format (the optional `start` event, `ttftMs`, `session`, `project` and the rest) and how to add a one-click reporter for another agent are in [agents/README.md](../../agents/README.md).

## Asking Tokenmeter from the agent

Agents that support MCP can also ask Tokenmeter which server is free, why one is slow and what their last session cost, and report their tasks with a tool when they have no reporter. See [MCP server](MCP-Server.md).
