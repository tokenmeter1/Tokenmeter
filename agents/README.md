# Agent reports

A coding agent can tell Tokenmeter about the model requests it makes. The agent knows things no inference
server reports: which app asked, for which project, and how long the first token took to arrive. Tokenmeter
uses a report to

- count the request's tokens under the agent's name in Usage ("By Client"), and
- show the agent's requests on the Monitor page, with the wait for the first token and who is waiting now, and
- tell each session as a story on the Sessions page: model time, tool time, waiting for you, and each task.

Reports about servers Tokenmeter doesn't watch (a cloud provider, for example) are ignored, so an agent can
report every request without checking where it went. A report never contains a prompt or a reply.

## Agents

| Agent | Reporter | What it reports | Install |
| --- | --- | --- | --- |
| [oh-my-pi](https://github.com/can1357/oh-my-pi) | [`oh-my-pi/tokenmeter.ts`](oh-my-pi/tokenmeter.ts), an extension | Every request with the wait for the first token; tasks, tools, retries, compaction | the Agents page, or copy the file to `~/.omp/agent/extensions/` |
| [Claude Code](https://code.claude.com) | [`hooks/tokenmeter_hook.py`](hooks/tokenmeter_hook.py) on its hooks | Each reply's tokens and time from the session transcript, no wait for the first token; tasks, tools, compaction | the Agents page, or `python3 tokenmeter_hook.py install claude-code` |
| [Codex](https://github.com/openai/codex) | the same script on its model-request hooks | Every request's tokens and time, no wait for the first token; tasks, tools, retries, compaction | the Agents page, or `… install codex`, then approve the hooks when Codex asks |
| [GitHub Copilot CLI](https://github.com/github/copilot-cli) | the same script on its hooks | Each model call's tokens and time from the session's `events.jsonl` when the agent stops; tasks, tools | the Agents page, or `… install copilot-cli` |
| [Mistral Vibe](https://github.com/mistralai/mistral-vibe) | the same script on its `hooks.toml` hooks | Partial: each reply's tokens from the session journal at the end of a turn, without times; tasks, tools | the Agents page, or `… install mistral-vibe` |
| [Pi](https://github.com/badlogic/pi-mono) | [`pi/tokenmeter.ts`](pi/tokenmeter.ts), an extension | Every request with the wait for the first token; tasks, tools, compaction | the Agents page, or copy the file to `~/.pi/agent/extensions/` |
| [OpenCode](https://opencode.ai) 2 | [`opencode/tokenmeter.ts`](opencode/tokenmeter.ts), a plugin | Every request with the wait for the first token; tasks, tools, retries, compaction | the Agents page, or copy the file to `~/.config/opencode/plugins/` |
| [OpenClaw](https://openclaw.ai) | [`openclaw/`](openclaw/), a plugin | Every request with the wait for the first byte; tokens arrive when a run ends; tasks, tools, compaction | the Agents page, or copy the folder to `~/.openclaw/extensions/tokenmeter/`; then `openclaw plugins enable tokenmeter` and `openclaw config set plugins.entries.tokenmeter.hooks.allowConversationAccess true` |
| [Hermes Agent](https://github.com/NousResearch/hermes-agent) | [`hermes/`](hermes/), a plugin | Every request with the wait for the first token; tasks, tools, retries, compaction | the Agents page, or copy the folder to `~/.hermes/plugins/tokenmeter/`; then `hermes plugins enable tokenmeter` |
| [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) | [`deepseek-harness/tokenmeter.mjs`](deepseek-harness/tokenmeter.mjs), a Cordis plugin | Every request through its OpenAI-compatible (llm-pi-ai) providers with the wait for the first token; turns, tools, retries, compaction | the Agents page, which copies it to `~/.dsh/tokenmeter/` and adds it to each profile's `cordis.patch.yml` |

Requests to a server Tokenmeter doesn't watch are ignored, so each agent counts only when it talks to a local (or
watched) server: Claude Code through `ANTHROPIC_BASE_URL`, Codex through a `model_providers` entry with a `base_url`
or its `--oss` providers, Copilot CLI through `COPILOT_PROVIDER_BASE_URL`, Vibe through the active model's provider.
The plugins read the server from the agent's own provider settings (OpenClaw's local providers without a `baseUrl`
use their usual ports). DeepSeek Harness's own DeepSeek providers carry no server address and are not reported.

The plugin reporters are checked with `node --experimental-strip-types --test agents/test_reporters.mjs` (Node 22.6
or newer) and `python3 agents/hermes/test_hermes_plugin.py`.

### The hook script

Claude Code, Codex, Copilot CLI and Vibe run commands on their hooks rather than loading extensions, so they share
one script, [`hooks/tokenmeter_hook.py`](hooks/tokenmeter_hook.py) (Python 3.8 or newer, standard library only).
The Agents page copies it to `~/.tokenmeter/agents/tokenmeter_hook.py` and runs it with `install <agent>`, which adds its
hooks to the agent's settings next to the hooks already there:

| Agent | Settings it changes | Hooks |
| --- | --- | --- |
| Claude Code | `~/.claude/settings.json` (`CLAUDE_CONFIG_DIR`) | `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PostToolUseFailure`, `PostToolBatch`, `PreCompact`, `PostCompact`, `SubagentStop`, `Stop`, `StopFailure`, `SessionEnd`, all `async` |
| Codex | `~/.codex/hooks.json` (`CODEX_HOME`) | `PreModelRequest`, `PostModelRequest`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PostCompact`, `Stop`, all `async` |
| Copilot CLI | its own `~/.copilot/hooks/tokenmeter.json` (`COPILOT_HOME`) | `userPromptSubmitted`, `preToolUse`, `postToolUse`, `postToolUseFailure`, `agentStop`, `sessionEnd` |
| Mistral Vibe | `~/.vibe/hooks.toml` (`VIBE_HOME`), between two marker comments | `pre_agent`, `post_agent`, `pre_tool`, `post_tool` |

`remove <agent>` takes them out again and `status <agent>` prints whether they are in. A hook run reads the event
on stdin, prints nothing and always exits 0. What a session's hooks need to remember between runs (how far the
transcript was read, when a request started) is kept in `~/.tokenmeter/reports/.state/` and forgotten after a week.
`python3 agents/hooks/test_tokenmeter_hook.py` checks the script against made-up events of each agent.

### Adding an agent

To add an agent that has an extension or hook system, write a reporter for it under `agents/<agent>/` (or teach
the hook script its hooks), run `scripts/embed-agents.sh` (and add the file to it) and list the agent in
`AgentReporter.all` (`App/AgentInstaller.swift`), so the Agents page can install it. Nothing else in the app changes:
every reporter writes the same lines.

## Agents somewhere else

The Agents page installs reporters for agents in their usual folder on Tokenmeter's own machine. For the rest, its **Set Up…**
button chooses another folder (remembered per agent) or gives the steps for a Docker container or a VM. Those use
[`setup.py`](setup.py), which the app keeps in `~/.tokenmeter/kit` with every reporter (the same tree as this folder):

```sh
docker run -v ~/.tokenmeter:/tokenmeter …                      # share Tokenmeter's folder
python3 /tokenmeter/kit/setup.py install claude-code --name dev-box   # inside the container
python3 /tokenmeter/kit/setup.py status|remove claude-code
python3 /tokenmeter/kit/setup.py list
```

`--home` names the agent's folder when it isn't the usual one (the agents' own `CLAUDE_CONFIG_DIR`, `CODEX_HOME`,
`COPILOT_HOME` and `VIBE_HOME` are read too). Besides installing the reporter, the script writes
`~/.tokenmeter/reporter.json` on that machine with the reports folder to use (the shared one) and the machine's name,
which every reporter reads (again within two seconds of it changing, so an agent already running needn't be restarted), and appends a `hello` line (below). It writes no `reporter.json` when Tokenmeter's folder
is shared at the machine's own `~/.tokenmeter` (also when that is a second mount of the same folder, found by a
marker file), which would sign the host's reports too. `python3
agents/test_setup.py` checks it.

On a VM or another computer that shares no folder, Tokenmeter serves the script itself, with its address and the
agents' key written in (Settings shows the command), and the script fetches the reporters from it too:

```sh
curl -fsS 'http://192.168.1.30:7733/agents/setup.py?key=<key>' | python3 - install claude-code
python3 setup.py install claude-code --server http://192.168.1.30:7733 --key <key>   # the same, from a copy of the kit
```

`reporter.json` then holds `url` and `key` instead of a folder, and the reporters post each line to
`<url>/v1/agent-reports` with `Authorization: Bearer <key>` instead of writing a file. Tokenmeter takes reports
from another machine only while Accept Agent Reports From Other Machines is on, and only with the key.

Every reporter also honours `TOKENMETER_REPORTS_DIR`, `TOKENMETER_MACHINE`, `TOKENMETER_URL` and `TOKENMETER_KEY`
from its environment.

## Sending reports

Append one JSON object per line to

```
~/.tokenmeter/reports/<agent>.jsonl
```

Create the folder if it is missing. (Files named `mcp-<agent>.jsonl` are written by Tokenmeter's own MCP server when an agent calls its `report_task` tool; see [docs/wiki/MCP-Server.md](../docs/wiki/MCP-Server.md).) Tokenmeter reads new lines every two seconds, remembers how far it read,
and empties a file that has grown past 2 MB once it has read all of it. Writing a file needs no port and works
whether or not Tokenmeter is running. Open the file for appending for each line (or keep it open in append
mode) and write a whole line at once, under 4 KB.

When the local status endpoint is switched on in Settings, the same lines can be posted instead, one or
several per request (from another machine, with `Authorization: Bearer <key>`; see above):

```sh
curl -s http://127.0.0.1:7733/v1/agent-reports --data-binary @- <<'EOF'
{"v":1,"event":"reply","agent":"my-agent","baseUrl":"http://127.0.0.1:8080/v1","model":"qwen3-coder","promptTokens":5210,"cachedTokens":4800,"outputTokens":312,"durationMs":6400,"ttftMs":410}
EOF
```

## Format

Two events are about a model request. `start` says a request is on its way, so Tokenmeter can show the agent
as waiting; it is optional. `reply` says the request finished. Format 2 adds optional events about what the
agent does around its requests, for the Sessions page (see [Events around requests](#events-around-requests)).

| Field | In | Meaning |
| --- | --- | --- |
| `v` | both | Format version, `1` or `2`. |
| `event` | both | `"start"` or `"reply"`. |
| `agent` | both | The agent's name, such as `"oh-my-pi"`. Tokens are counted under it. |
| `baseUrl` | both | The server the request went to, such as `"http://127.0.0.1:8080/v1"`. Tokenmeter matches its host and port to a server it watches. |
| `model` | both | The model id as sent to the server. |
| `time` | both | Milliseconds since 1970: when the request started (`start`) or finished (`reply`). Now, when left out. |
| `session` | both | The agent's session or conversation id. Pairs a `start` with its `reply`. Optional. |
| `project` | both | The folder the agent works in. Its last part is shown. Optional. |
| `provider` | both | The agent's own name for the server. Optional. |
| `machine` | both | Set where the agent runs in a container, a VM or on another computer: that machine's name. Settings lists it under Elsewhere. Optional. |
| `promptTokens` | reply | Every prompt token, cached ones included. |
| `cachedTokens` | reply | How many prompt tokens came from the prompt cache. |
| `outputTokens` | reply | Tokens written, reasoning included. |
| `reasoningTokens` | reply | Of `outputTokens`, the tokens spent thinking. Optional (OpenCode, Codex and Copilot CLI send it from 0.8.40). Sessions splits a task's output into thinking, answer and tool calls with it. |
| `cacheWriteTokens` | reply | Of `promptTokens`, the tokens written into the provider's prompt cache. Optional. |
| `durationMs` | reply | The whole request, in milliseconds. Optional. |
| `ttftMs` | reply | The wait for the first token, in milliseconds. Optional. |
| `longestGapMs` | reply | The longest quiet stretch between two streamed pieces as the agent saw them, in milliseconds. Optional (pi and oh-my-pi send it from 0.8.24). Tokenmeter shows it beside the Engine Proxy's heartbeat of the same reply, as reporter-confirmed. |
| `gapAtMs` | reply | When that stretch began, in milliseconds from the request's start. Optional. |
| `stop` | reply | Why the reply ended, such as `"stop"` or `"toolUse"`. Optional. |
| `error` | reply | A short error message when the request failed. Optional. |
| `toolCalls` | reply | The ids of the tool calls this reply asked for, the same ids the tools' `callId` carry; never their names or arguments. At most 64. Optional (pi, oh-my-pi and Claude Code send it from 0.8.39). Sessions' Trace puts each tool under the step that asked for it; without it, under the last step that ended before the tool started, marked inferred. |
| `subagent` | any | `true` on lines a subagent sent (one the agent started for part of the work). Its steps and tools are shown under the agent's own tool call that was running, and its own `task_start`/`task_end` don't split your task. Optional. |

Unknown fields are ignored, and a line Tokenmeter can't read is skipped.

### Setup

`setup.py` appends one `hello` line when it installs a reporter somewhere else, so Settings shows the agent under
Elsewhere before its first request: `{"v":2,"event":"hello","agent":"claude-code","machine":"dev-box","place":"docker","time":…}`.
`place` is `docker`, `container`, `vm` or `computer`. It needs `agent` and `machine`.

### Events around requests

Format 2 (`"v":2`) adds six events. They need `agent`, `time` and `session`, and no `baseUrl` or `model`.
Without them Tokenmeter still tells a session's story, but infers tool time from the gaps after a reply that
stopped with `toolUse`, and tasks from replies that ended the turn. With them, tool time is each tool's run and
tasks start and end where the agent says.

| Event | Fields | Meaning |
| --- | --- | --- |
| `task_start` | `askChars` | You sent a prompt: the agent started working on it. `askChars` (optional) is the prompt's length in characters, the number only, never the text; Sessions uses it to compare tasks of a similar size. |
| `task_end` | `stop`, `error`, `ok` | The agent finished with its final answer (`ok: true`), or stopped on an error or an abort (`ok: false`). |
| `tool_start` | `tool`, `callId` | A tool started. `tool` is its name only; never send its arguments. `callId` pairs it with its end. |
| `tool_end` | `tool`, `callId`, `ok`, `resultBytes` | The tool finished; `ok: false` when it failed. `resultBytes` (optional) is the size of its answer in bytes, the number only, never the answer. |
| `retry` | `attempt`, `error` | The agent is retrying a failed request by itself. |
| `compaction` | `tokensBefore`, `tokensAfter`, `stop` | The context was compacted; `stop` may say how. |

A seventh event, `mcp_servers`, tells Tokenmeter which MCP servers the agent is set up with, so each tool call can
be given its server and the machine that server runs on (Sessions, Tool Time by Server). It needs `agent` and
`servers`, a list of at most 40 entries, each with a `name` and either `host` and `port` (a server reached over the
network) or `command` (the name of the program the agent starts). Send nothing else of the agent's settings: no
arguments, headers, environment or tokens. Tokenmeter drops whatever else is there, and of a `url` keeps only the
host and port. Send it when a task starts if the list changed since it was last sent; `machine` says where the agent
runs, as on every event. A tool's name is split into server and tool as `mcp__<server>__<tool>`,
`mcp__<server>_<tool>` or, with the list, `<server>_<tool>`.

```json
{"v":2,"event":"mcp_servers","agent":"my-agent","time":1794887060000,"servers":[{"name":"search","host":"mcp-box.local","port":8931},{"name":"files","command":"npx"}]}
```

```json
{"v":2,"event":"tool_start","agent":"oh-my-pi","session":"7f3a","time":1794887065123,"tool":"bash","callId":"call_12"}
{"v":2,"event":"tool_end","agent":"oh-my-pi","session":"7f3a","time":1794887069020,"tool":"bash","callId":"call_12","ok":true}
```

Tokenmeter's own [MCP Proxy](../docs/wiki/MCP-Proxy.md) and `tokenmeter mcp-wrap` write the same two tool events for
the calls they pass on, with three more fields: `via` (`mcp-proxy` or `mcp-wrap`), and `bytesIn` and `bytesOut` on
`tool_end`, the size of the call and of its answer. A reporter doesn't send these; it may send `resultBytes`, which Sessions shows for calls no proxy saw (the pi, oh-my-pi and Claude Code reporters do, since 0.8.27).

A shell script or hook can report with one line:

```sh
mkdir -p ~/.tokenmeter/reports
printf '%s\n' '{"v":1,"event":"reply","agent":"my-script","baseUrl":"http://127.0.0.1:1234/v1","model":"gemma-3","promptTokens":900,"outputTokens":120,"durationMs":3000}' >> ~/.tokenmeter/reports/my-script.jsonl
```

## What Tokenmeter does with a reply

- It is shown under Coding Agents on the Monitor page when its server is one Tokenmeter watches and it is
  less than a day old.
- Its tokens are counted under the agent's name when it arrives within two minutes of finishing. Older
  replies, read after Tokenmeter was closed for a while, are shown but not counted.
- A request that started more than ten minutes ago without a reply stops showing as waiting.
