# MCP server

Tokenmeter is also an [MCP](https://modelcontextprotocol.io) server. A coding agent that supports MCP (Claude Code, Codex, opencode, Cursor, Zed and others) can ask it which local server is free, why one is slow, what Insights noticed, and what its last session cost in time and energy. It can also start a Tuning Lab run, and tell Tokenmeter when a task starts and ends.

Every answer comes from what Tokenmeter already measured on your machine. Asking costs your inference server nothing and is answered in milliseconds.

## The tools

| Tool | What the agent gets |
| --- | --- |
| `servers` | Each machine's free memory, GPU and power draw, then each server: model, engine, address, **free** or **busy**, how many requests are running and waiting, speed now and usually, context size. It ends with the servers that are free now. Connected machines are included. |
| `why_slow` | What the [Doctor](Features.md#why-is-it-slow) finds now, with its evidence and the fix to try. Then the slowest request of the last day, [dug into](Features.md#dig-deeper): where its extra seconds went, how each figure is known, what stays unexplained and what was ruled out. `server` narrows it to one server. |
| `last_session` | The latest [session](Features.md#sessions): how long it ran, model time, tool time, time waiting for you, requests and tasks, tokens, how big the context got, energy above idle, compactions, retries and errors, the tools it used, and the last task. `agent` picks an agent by name. |
| `task_receipt` | A task's [receipt](Features.md#task-receipts) (since 0.8.29): the one sentence of where the wait went (model, tools, not seen), then turns, retries, time lost to failures, what ran alongside, tokens and what the tool answers added, bytes, and energy above idle named by what the meter covers, each with how it is known. It ends with how [alike tasks](Features.md#compare-alike-tasks) of the last week went, model by model. `agent` picks an agent by name, `task` a task of its latest session (the last by default). |
| `tool_stats` | Each tool's calls of the last week (since @TOOLSVER@), the most time first: how many, how many worked, median and p90 time, the time on the critical path, calls run again after failing, about how many tokens a call's answer added to the next prompt and how many later prompts carried them, and the p90 the week before when it moved a lot. `tool` narrows it to tools whose name has that in it. |
| `tuning_lab` | `status` (the default): the run going now, or the latest run's figures for each test and the fastest, best-throughput and quietest profiles. `start` begins a run on the server you name (`quick` for a shorter one, `note` for what you changed). The run sends requests to that server for a few minutes. `cancel` stops it. |
| `insights` | What [Insights](Features.md#insights) noticed: the open findings, highest priority first, with model, engine and server; the forecasts waiting, as predictions; what connected machines that share their history found; and the changes of the last day (restarts, new versions, models loaded). `server` narrows it to one server. |
| `report_task` | `event: "start"` or `"end"` (with `ok`), and optionally `project`. See [Reporting tasks](#reporting-tasks). |

The answers are a few lines of plain text, not raw history.

### What it costs the agent

Each tool's name, short description and arguments are sent with every prompt: about 700 tokens for the eight, the size of a short paragraph of instructions. On a local model that adds a little to the first reply when the prompt cache misses, and nothing once it is cached. Tools are called only when the agent decides to, and an agent that loads tools only when needed (Claude Code can) doesn't pay even that until it uses one.

## Setting it up

The agent starts `tokenmeter mcp`, which passes each message to the running Tokenmeter.

- **Linux**: the installer puts `tokenmeter` in `~/.local/bin`, and the service is always running. With the Flatpak, the command is `flatpak run --command=tokenmeter io.github.tokenmeter1.tokenmeter mcp`.
- **macOS**: link the command first (see [Install on macOS](Install-macOS.md#the-tokenmeter-command)), and switch on Settings › Network › **Status Endpoint**. The MCP server is part of the status endpoint and answers this Mac only, even when other machines may read the endpoint.

If the agent can't find `tokenmeter` on its path, use the full path: `~/.local/bin/tokenmeter` on Linux, `/Applications/Tokenmeter.app/Contents/MacOS/Tokenmeter` on a Mac.

**Claude Code**

```sh
claude mcp add tokenmeter -- tokenmeter mcp
```

**Codex**, in `~/.codex/config.toml`:

```toml
[mcp_servers.tokenmeter]
command = "tokenmeter"
args = ["mcp"]
```

**Most other agents** take the same three lines in their MCP settings (`mcpServers` in Cursor's `mcp.json`, Claude Desktop's config and many others):

```json
{
  "mcpServers": {
    "tokenmeter": { "command": "tokenmeter", "args": ["mcp"] }
  }
}
```

**Agents that speak MCP over HTTP** can skip the command and use `http://127.0.0.1:7733/mcp` (Streamable HTTP; answers are plain JSON, with no event stream). For example: `claude mcp add --transport http tokenmeter http://127.0.0.1:7733/mcp`. Use another port if you changed it in Settings.

### When Tokenmeter isn't running

`tokenmeter mcp` still starts, so the agent doesn't report a broken server. It lists the tools. `report_task` still writes its line, and Tokenmeter reads it when it next starts. The other tools answer that Tokenmeter isn't running and how to start it.

## Reporting tasks

`report_task` tells Tokenmeter that a task (your prompt to the agent's final answer) started or ended. The [Sessions](Features.md#sessions) page then shows tasks where the agent said they were, not where Tokenmeter guessed them.

The agent has to choose to call the tool, so reports can be patchy. Use it only for an agent with no reporter of its own. A reporter that hooks into the agent ([oh-my-pi's](Coding-Agents.md#oh-my-pi), or any [hook or script](Coding-Agents.md#any-other-agent-script-or-hook)) misses nothing and costs no tokens. To have the agent use it, add a line to its instructions (`CLAUDE.md`, `AGENTS.md`), such as:

> Call Tokenmeter's `report_task` with `event: "start"` when you begin a task and `event: "end"` when you finish it.

Each call appends one line to `~/.tokenmeter/reports/mcp-<agent>.jsonl` in the [agent report format](../../agents/README.md) (format 2, `task_start` and `task_end`). The agent's name is the one it gives when it connects, such as `claude-code`. These reports carry no server or model, so they join the session Tokenmeter found on the server at that time, which is then named after the agent.

## Who can use it

Only programs on the same machine. A request from another machine is refused, and so is one from a web page on another site (checked by its `Origin` header). Answers include model names, timings, token counts and project folder names, never a prompt or a reply.

## Trying it by hand

```sh
printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"me"}}}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"servers"}}' \
  | tokenmeter mcp
```

The second answer reads something like:

```
studio: 15 of 64 GB memory free, GPU 12%, 38 W
  qwen3-coder · llama.cpp · 127.0.0.1:8080: busy (1 running of 4 slots, 42 tok/s now, usually 40 tok/s, context 32K)
  gemma-3 · oMLX · 127.0.0.1:8000: free (usually 55 tok/s, context 128K)
Free now: gemma-3 at 127.0.0.1:8000.
```
