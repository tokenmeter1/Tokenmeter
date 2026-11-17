# Coding agents

A coding agent can report the requests it makes, so Tokenmeter knows what no server tells it: which agent asked, for which project, and how long the first token took. Its tokens are then counted under the agent's name in Usage (By Client), and the Monitor lists its latest requests under **Coding Agents** and shows when it is waiting on a reply.

The reports also feed the [Sessions](Features.md#sessions) page. The oh-my-pi reporter tells when each task (your prompt to its final answer) starts and ends, each tool's run (by name only), automatic retries and compactions, so tool time and tasks there are as omp reported them rather than guessed.

Reports carry the server, model, token counts and timings, never a prompt, a reply or a tool's arguments or output. Reports about servers Tokenmeter doesn't watch (a cloud provider, say) are ignored, so an agent can report everything.

## oh-my-pi

Settings › **Agents** › **Install** (on Linux, Settings › Coding Agents). This puts a small extension at `~/.omp/agent/extensions/tokenmeter.ts`. Restart omp afterwards. **Remove** takes it out again. An older copy shows as out of date there; update it to get tool and task reporting.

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
