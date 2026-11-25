# MCP Proxy

A coding agent spends much of its time waiting on tools, and the tools of an MCP server answer from another program, often on another machine. The MCP Proxy stands between the agent and one MCP server: the agent talks to Tokenmeter, which passes everything on unchanged and times each tool call. It works for any agent, with or without a reporter, and it is the only way Tokenmeter sees how many bytes a call sent and brought back. Since 0.8.7.

It is a different thing from the [Engine Proxy](Proxy-Mode.md), which stands in front of an inference server.

## Putting a server behind it

![The MCP Servers card of the Agents page, with a button next to each server of the agents' settings](../images/linux-agents-mcp-proxy.png)

**From the Agents page.** Under **MCP Servers**, **In your agents' settings on this machine** lists the servers Tokenmeter finds in the agents' own settings files. **Time Through the MCP Proxy** next to one changes that one server in the file:

- A server reached by URL gets the MCP Proxy's address in place of its host and port. The path, the query, the headers and everything else in the file stay as they are, comments included.
- A server the agent starts as a command gets `tokenmeter mcp-wrap --name <server> --` in front of its command.

The file as it was before Tokenmeter's first change is kept beside it, with `.tokenmeter-backup` added to its name. **Undo** puts the server's own address or command back. An agent reads its settings when it starts, so start a new session after either.

Tokenmeter changes these files, in your home folder:

| Agent | File |
| --- | --- |
| Claude Code | `~/.claude.json` (the servers for every project) |
| GitHub Copilot CLI | `~/.copilot/mcp-config.json` |
| oh-my-pi | `~/.omp/agent/mcp.json` |
| Pi | `~/.pi/agent/mcp.json` |
| OpenCode | `~/.config/opencode/opencode.json` or `opencode.jsonc` |
| OpenClaw | `~/.openclaw/openclaw.json` |

Codex and Vibe (`config.toml`), Hermes (`config.yaml`) and a project's own `.mcp.json` are not changed by Tokenmeter. For those, and for any other agent, do it by hand:

**By hand.** Open Settings › Proxies › **MCP Proxy**, enter the server's name and its URL (such as `http://rack-2:8931/mcp`) and press **Add**. Tokenmeter picks a free port from 9100 on. **Copy Address** gives the address to put in the agent's settings in place of the server's, such as `http://127.0.0.1:9100/mcp`. One MCP Proxy stands in front of one server; several agents can use it.

![Settings, Proxies: the Engine Proxy and the MCP Proxy](../images/linux-settings-proxies.png)

For a server the agent starts as a command, put the wrapper in front of the command yourself:

```json
"files": { "command": "tokenmeter", "args": ["mcp-wrap", "--name", "files", "--", "npx", "-y", "@modelcontextprotocol/server-filesystem", "/home/me"] }
```

`tokenmeter mcp-wrap` starts the command, passes its input and output through untouched and ends with its exit code. `--client <agent>` names the agent when its handshake doesn't.

## From Docker, a VM or another machine

As with the Engine Proxy, a new MCP Proxy answers this computer only. **Open to Docker, VMs and other machines** makes it listen on every IPv4 address of this computer, for private and local addresses only, and lists the addresses a guest can use.

## What it records

For each tool call (`tools/call`): the tool's name, when it started and how long it took, whether it failed, how many bytes the call and its answer were, and its JSON-RPC id (the number the agent gave the call). The agent is named by its own handshake (`clientInfo`), so no setup is needed on the agent's side. The MCP session the call belongs to is kept only as a short hash of its id (since 0.8.17; older lines are hashed when Tokenmeter next reads them), so the server's own session id is never written down or shared.

Since 0.8.30 it also notes when the first byte of each answer came and how long the rest took (for a streamed answer, only the answer's own message: progress before it counts as the server's time), with the network's round trip to the server's machine at the time, from calls Tokenmeter already makes there (0 on the same machine). Sessions uses them to tell a slow tool from a large answer coming back. An answer too large to read (over 8 MB) still ends its call with its size: its id is found in its first or last bytes. Before 0.8.30 such a call was saved as failed with nothing back.

Since 0.8.31 the calls it saw in the last two minutes are also teal parcels on the Machine Room's **Wire** side, each as big as its answer, with its verdict (see [Work and Wire](Features.md#work-and-wire)).

It keeps nothing else. No arguments, no results, no headers, no sign-in tokens and no query strings are written down or shown; a server's address is kept without its query. Sign-in (OAuth), sessions and streamed answers pass through as they are.

Each call is one line in the agents' history, kept 30 days like the agents' replies. Tool calls have their own limit (150,000 lines), so a busy agent's tools never push its model replies out.

### One call, however many saw it

The agent's reporter, the MCP Proxy on the agent's machine and a second MCP Proxy on the server's machine can all see the same call. Tokenmeter puts what they saw together into one call and counts it once:

- **Two MCP Proxies in a row** see the same session and the same JSON-RPC id, so their lines of one call are known as one, whatever each machine's clock says. The longer of the two is the one nearer the agent.
- **The reporter and the MCP Proxy** saw the same call when the tool is the same, the agents' names agree and the proxy's call lies inside the reporter's (within half a second, or a second and a half when they are on different machines, after the other machine's clock is set from calls that match without doubt).
- **Once two calls of an MCP session have matched calls of one agent session**, and none of another, the proxy's other calls in that session belong to the agent's session too.

Nothing saved is changed: the matching is done each time a page reads the calls.

Where you see it:

- **Settings › Proxies › MCP Proxy:** the calls that went through each one since Tokenmeter started, the seconds they took and the agent that made the last.
- **Agents**, **MCP Servers:** the server under its own address, with the agent that used it.
- **Machine Room:** the calls in the workshop of the machine the server runs on, and a tile on its way while an agent waits.
- **Sessions** tells each task's wait part by part from the joined calls: before the server, on the way and in the server, with who saw each call ([Where the wait went](Features.md#where-the-wait-went), since 0.8.18). The **Doctor** reads the same joined calls: it names the biggest part of the slowest task lately, doesn't blame a server for the time before its calls reached the proxy or on the way to it, and says when the way to the tool host is slow ([Agents and their tools](Features.md#agents-and-their-tools), since 0.8.19). In the Machine Room, a call that the reporter and the MCP Proxy (or two MCP Proxies) saw is counted once.

## Two proxies, one server

When the server is on another machine of the mesh, put an MCP Proxy in front of it there too (opened to other machines), and point this machine's MCP Proxy at that one. Both then time the same calls, and the Agents page and `tokenmeter tools` say how a call's time splits: so much in the server, the rest on the way there and back.

Since 0.8.20 that is worked out call by call: both proxies see the same MCP session and JSON-RPC id, so each call is matched exactly, whatever each machine's clock says ([how](#one-call-however-many-saw-it)). Over the last day it gives the middle call and the slowest one: *Over the last day, 24 calls timed by both MCP Proxies: the middle one took 4.2 s, 1.8 s in the server on studio and 2.4 s on the way there and back. The slowest took 12 s, at 14:05, 9.1 s of it on the way.* This needs the server's machine to share its usage history with this one (Share Usage History on the Mesh page). Without it, the averages since each service started are compared instead, and the line says so.

## Limits

- An agent's request with a chunked body is refused (411); the MCP clients we know send a length.
- A wrapped command shows as started by `mcp-wrap` on the Agents page; its own process isn't looked up.
- An agent seen only through the MCP Proxy shows on the Agents page, in the Machine Room, in `tokenmeter tools`, in Sessions as a session of tool calls only, labelled MCP Proxy, and in the Doctor's waits on tool hosts. Without its model requests, the Doctor can't say how much of its working time a tool took.
- Don't press **Time Through the MCP Proxy** while the agent itself is writing its settings file (Claude Code rewrites `~/.claude.json` often): the later write wins. The backup is there if a change is lost.
