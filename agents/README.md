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

| Agent | Reporter | Install |
| --- | --- | --- |
| [oh-my-pi](https://github.com/can1357/oh-my-pi) | [`oh-my-pi/tokenmeter.ts`](oh-my-pi/tokenmeter.ts) | Settings → Agents → Install, or copy the file to `~/.omp/agent/extensions/` |

To add an agent that has an extension or hook system, write a reporter for it under `agents/<agent>/`, run
`scripts/embed-agents.sh` (and add the file to it) and list the agent in `AgentReporter.all`
(`App/AgentInstaller.swift`), so Settings can install it. Nothing else in the app changes: every reporter
writes the same lines.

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
several per request:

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
| `promptTokens` | reply | Every prompt token, cached ones included. |
| `cachedTokens` | reply | How many prompt tokens came from the prompt cache. |
| `outputTokens` | reply | Tokens written, reasoning included. |
| `durationMs` | reply | The whole request, in milliseconds. Optional. |
| `ttftMs` | reply | The wait for the first token, in milliseconds. Optional. |
| `stop` | reply | Why the reply ended, such as `"stop"` or `"toolUse"`. Optional. |
| `error` | reply | A short error message when the request failed. Optional. |

Unknown fields are ignored, and a line Tokenmeter can't read is skipped.

### Events around requests

Format 2 (`"v":2`) adds six events. They need `agent`, `time` and `session`, and no `baseUrl` or `model`.
Without them Tokenmeter still tells a session's story, but infers tool time from the gaps after a reply that
stopped with `toolUse`, and tasks from replies that ended the turn. With them, tool time is each tool's run and
tasks start and end where the agent says.

| Event | Fields | Meaning |
| --- | --- | --- |
| `task_start` | | You sent a prompt: the agent started working on it. |
| `task_end` | `stop`, `error`, `ok` | The agent finished with its final answer (`ok: true`), or stopped on an error or an abort (`ok: false`). |
| `tool_start` | `tool`, `callId` | A tool started. `tool` is its name only; never send its arguments. `callId` pairs it with its end. |
| `tool_end` | `tool`, `callId`, `ok` | The tool finished; `ok: false` when it failed. |
| `retry` | `attempt`, `error` | The agent is retrying a failed request by itself. |
| `compaction` | `tokensBefore`, `tokensAfter`, `stop` | The context was compacted; `stop` may say how. |

```json
{"v":2,"event":"tool_start","agent":"oh-my-pi","session":"7f3a","time":1794887065123,"tool":"bash","callId":"call_12"}
{"v":2,"event":"tool_end","agent":"oh-my-pi","session":"7f3a","time":1794887069020,"tool":"bash","callId":"call_12","ok":true}
```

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
