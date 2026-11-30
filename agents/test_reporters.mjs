// Checks the plugin reporters (Pi, OpenCode, OpenClaw, DeepSeek Harness) against made-up agent events.
// Run: node --experimental-strip-types --test agents/test_reporters.mjs (Node 22.6 or later).

import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";

const folder = mkdtempSync(join(tmpdir(), "tokenmeter-reporters-"));
process.env.TOKENMETER_REPORTS_DIR = folder;
process.on("exit", () => rmSync(folder, { recursive: true, force: true }));

const opencode = await import("./opencode/tokenmeter.ts");
const openclaw = await import("./openclaw/index.ts");
const deepseek = await import("./deepseek-harness/tokenmeter.mjs");
const pi = await import("./pi/tokenmeter.ts");
const omp = await import("./oh-my-pi/tokenmeter.ts");

function collector() {
  const lines = [];
  return { lines, send: (line) => lines.push(line), of: (kind) => lines.filter((line) => line.event === kind) };
}

test("OpenCode: a step becomes a start and a reply on the server its request went to", () => {
  const { send, of } = collector();
  const T = 1_790_000_000_000;
  const reports = opencode.reporter("/work", send);
  reports.request("s1", "http://127.0.0.1:8000/v1/chat/completions", "title");
  reports.event({ type: "session.step.started", created: T + 1000, data: { sessionID: "s1", assistantMessageID: "m0", model: { providerID: "p", id: "m" } } });
  assert.equal(of("start").length, 0, "a title request doesn't name the server");
  reports.request("s1", "http://127.0.0.1:8000/v1/chat/completions", "primary");
  reports.event({ type: "session.execution.started", created: T + 1000, data: { sessionID: "s1" } });
  reports.event({ type: "session.step.started", created: T + 1000, data: { sessionID: "s1", assistantMessageID: "m1", model: { providerID: "p", id: "m" } } });
  reports.event({ type: "session.step.first-token", created: T + 1300, data: { sessionID: "s1", assistantMessageID: "m1" } });
  reports.event({
    type: "session.step.ended",
    created: T + 3000,
    data: { sessionID: "s1", assistantMessageID: "m1", finish: "tool-calls", tokens: { input: 100, output: 20, reasoning: 5, cache: { read: 50, write: 10 } } },
  });
  reports.event({ type: "session.tool.input.started", created: T + 3000, data: { sessionID: "s1", id: "c1", name: "bash" } });
  reports.event({ type: "session.tool.called", created: T + 3001, data: { sessionID: "s1", id: "c1" } });
  reports.event({ type: "session.tool.failed", created: T + 3500, data: { sessionID: "s1", id: "c1" } });
  reports.event({ type: "session.execution.succeeded", created: T + 4000, data: { sessionID: "s1" } });
  const [start] = of("start");
  assert.equal(start.baseUrl, "http://127.0.0.1:8000");
  const [reply] = of("reply");
  assert.deepEqual(
    { prompt: reply.promptTokens, cached: reply.cachedTokens, output: reply.outputTokens, duration: reply.durationMs, ttft: reply.ttftMs },
    { prompt: 160, cached: 50, output: 25, duration: 2000, ttft: 300 },
  );
  assert.deepEqual({ reasoning: reply.reasoningTokens, written: reply.cacheWriteTokens }, { reasoning: 5, written: 10 });
  assert.equal(reply.project, "/work");
  assert.deepEqual(of("tool_end")[0], { event: "tool_end", time: T + 3500, tool: "bash", callId: "c1", ok: false, session: "s1", project: "/work" });
  assert.equal(of("task_end")[0].ok, true);
});

test("OpenClaw: call timings and the run's messages become replies", () => {
  const { send, of } = collector();
  const reports = openclaw.reporter({ models: { providers: { mine: { baseUrl: "http://10.0.0.2:1234/v1" } } } }, send);
  const ctx = { sessionId: "s", workspaceDir: "/w" };
  reports.model_call_started({ callId: "a", runId: "r", provider: "mine", model: "qwen" }, ctx);
  reports.model_call_ended({ callId: "a", durationMs: 900, timeToFirstByteMs: 120, outcome: "ok" });
  reports.model_call_started({ callId: "b", runId: "r", provider: "ollama", model: "llama" }, ctx);
  reports.model_call_ended({ callId: "b", durationMs: 400 });
  const now = Date.now();
  reports.agent_end({
    runId: "r",
    success: true,
    messages: [
      { role: "user", timestamp: now },
      { role: "assistant", provider: "mine", model: "qwen", timestamp: now, usage: { input: 10, output: 5, cacheRead: 4 }, stopReason: "toolUse" },
      { role: "assistant", provider: "ollama", model: "llama", timestamp: now, usage: { input: 7, output: 3 }, stopReason: "stop" },
    ],
  }, ctx);
  assert.equal(of("task_start").length, 1);
  assert.deepEqual(of("start").map((line) => line.baseUrl), ["http://10.0.0.2:1234/v1", "http://127.0.0.1:11434"]);
  const replies = of("reply");
  assert.equal(replies.length, 2);
  assert.deepEqual([replies[0].promptTokens, replies[0].cachedTokens, replies[0].durationMs, replies[0].ttftMs], [14, 4, 900, 120]);
  assert.deepEqual([replies[1].baseUrl, replies[1].durationMs, replies[1].ttftMs], ["http://127.0.0.1:11434", 400, undefined]);
  assert.equal(of("task_end")[0].ok, true);
});

test("OpenClaw: compaction carries the tokens before and after", () => {
  const { send, of } = collector();
  const reports = openclaw.reporter({}, send);
  reports.before_compaction({ tokenCount: 9000 }, { sessionId: "s" });
  reports.after_compaction({ tokenCount: 2000 }, { sessionId: "s" });
  assert.deepEqual([of("compaction")[0].tokensBefore, of("compaction")[0].tokensAfter], [9000, 2000]);
});

test("DeepSeek Harness: a turn with one request and one tool", () => {
  const { send, of } = collector();
  const reports = deepseek.reporter("/repo", send);
  reports.request({ provider: "local", model: "qwen", sessionId: "s", purpose: "session-title", baseURL: "http://127.0.0.1:8080/v1" });
  assert.equal(of("start").length, 0, "side requests are left out");
  reports.event("s", { type: "turn/start", time: 1000, data: { turn: 1 } });
  reports.event("s", { type: "step/start", time: 1000, data: { turn: 1, step: 1 } });
  reports.request({ provider: "local", model: "qwen", sessionId: "s", baseURL: "http://127.0.0.1:8080/v1" });
  const started = of("start")[0].time;
  reports.event("s", {
    type: "assistant/message",
    time: started + 2000,
    data: {
      message: { source: { provider: "local", model: "qwen" }, content: [{ type: "tool-call", id: "c1", name: "read" }] },
      stream: [{ type: "text-chunks", time0: started + 250, dt: [], texts: [] }, { type: "chunk", time: started + 400 }],
      usage: { inputTokens: 30, outputTokens: 12, cacheReadTokens: 70 },
    },
  });
  reports.event("s", { type: "tool/call", time: started + 2001, data: { callId: "c1", name: "read", arguments: "{}" } });
  reports.event("s", { type: "tool/result", time: started + 2100, data: { message: { source: { kind: "tool", callId: "c1" }, toolCallId: "c1" } } });
  reports.event("s", { type: "llm/retry", time: started + 2200, data: { retry: 2, failure: { message: "overloaded" } } });
  reports.event("s", { type: "turn/end", time: started + 3000, data: { turn: 1, reason: { kind: "error", error: { message: "boom" } } } });
  const [reply] = of("reply");
  assert.deepEqual(
    [reply.baseUrl, reply.promptTokens, reply.cachedTokens, reply.outputTokens, reply.durationMs, reply.ttftMs, reply.stop],
    ["http://127.0.0.1:8080/v1", 100, 70, 12, 2000, 250, "tool_calls"],
  );
  assert.deepEqual(of("tool_end")[0], { event: "tool_end", time: started + 2100, tool: "read", callId: "c1", ok: true, session: "s", project: "/repo" });
  assert.deepEqual([of("retry")[0].attempt, of("retry")[0].error], [2, "overloaded"]);
  assert.deepEqual([of("task_end")[0].ok, of("task_end")[0].stop, of("task_end")[0].error], [false, "error", "boom"]);
});

test("DeepSeek Harness: the MCP servers of the profiles' patches, sent once", () => {
  const patch = `
insert:
  - id: tokenmeter
    name: ~/.dsh/tokenmeter/tokenmeter.mjs
  - id: mcp-github
    name: '@deepseek-ai/dsh-mcp-client'
    config:
      serverName: github   # the reference server
      transport: stdio
      command: /usr/local/bin/npx
      args:
        - '-y'
        - '@modelcontextprotocol/server-github'
      env:
        GITHUB_TOKEN: SECRET-TOKEN
  - id: mcp-search
    name: "@deepseek-ai/dsh-mcp-client"
    config:
      serverName: search
      transport: streamable-http
      url: https://mcp-box.local:8931/mcp?key=SECRET-KEY
      headers:
        x-api-key: SECRET-HEADER
        url: http://not-the-server.example/
  - id: other
    name: some-other-plugin
    config:
      serverName: not-mcp
      url: http://127.0.0.1:1/
`;
  const servers = deepseek.mcpServers([patch, "[]"]);
  assert.deepEqual(servers, [{ name: "github", command: "npx" }, { name: "search", host: "mcp-box.local", port: 8931 }]);
  assert.ok(!JSON.stringify(servers).includes("SECRET"), "nothing else of an entry is taken");
  const { send, of } = collector();
  const reports = deepseek.reporter("/repo", send, () => [patch]);
  reports.event("s", { type: "turn/start", time: 1000, data: {} });
  reports.event("s", { type: "turn/start", time: 2000, data: {} });
  assert.equal(of("mcp_servers").length, 1, "the list goes out once");
  assert.deepEqual(of("mcp_servers")[0].servers, servers);
  assert.equal(of("task_start").length, 2);
  const none = collector();
  deepseek.reporter("/repo", none.send, () => []).event("s", { type: "turn/start", time: 1000, data: {} });
  assert.equal(none.of("mcp_servers").length, 0, "none set up, none sent");
});

test("DeepSeek Harness: the plugin hooks into dsh and passes headers on", () => {
  const handlers = {};
  deepseek.apply({ on: (name, handler) => (handlers[name] = handler) });
  const headers = new Map();
  assert.equal(handlers["llm-pi-ai/request-headers"]({ model: "m" }, headers, () => headers), headers);
  handlers["session/event"]({ id: "s" }, { type: "nothing/known" });
  assert.equal(deepseek.name, "tokenmeter");
});

test("Pi: a request, a streamed reply and a task end up in the report file", async () => {
  const handlers = {};
  pi.default({ on: (name, handler) => (handlers[name] = handler) });
  const ctx = { cwd: "/p", sessionManager: { getSessionId: () => "s" }, model: { provider: "local", id: "m", baseUrl: "http://127.0.0.1:1234/v1" } };
  handlers.agent_start({}, ctx);
  handlers.before_provider_request({}, ctx);
  const started = Date.now() - 50;
  handlers.message_update({ message: { role: "assistant" } }, ctx);
  await new Promise((resolve) => setTimeout(resolve, 300));
  handlers.message_update({ message: { role: "assistant" } }, ctx);
  await handlers.message_end({
    message: { role: "assistant", provider: "local", model: "m", timestamp: started, durationMs: 1500, usage: { input: 9, output: 4, cacheRead: 1 }, stopReason: "stop" },
  }, ctx);
  handlers.agent_settled({}, ctx);
  await new Promise((resolve) => setTimeout(resolve, 50));
  const lines = readFileSync(join(folder, "pi.jsonl"), "utf8").trim().split("\n").map((line) => JSON.parse(line));
  assert.deepEqual(lines.map((line) => line.event).sort(), ["reply", "start", "task_end", "task_start"]);
  const reply = lines.find((line) => line.event === "reply");
  assert.deepEqual([reply.promptTokens, reply.durationMs, reply.time, reply.agent, reply.v], [10, 1500, started + 1500, "pi", 2]);
  assert.ok(reply.ttftMs >= 0 && reply.ttftMs < 1000);
  assert.ok(reply.longestGapMs >= 250 && reply.longestGapMs < 1000, "the quiet stretch between the two pieces");
  assert.ok(reply.gapAtMs >= 0 && reply.gapAtMs < 1000, "and when it began");
  assert.equal(lines.find((line) => line.event === "task_end").ok, true);
});

test("oh-my-pi: a streamed reply's longest quiet stretch goes with it", async () => {
  const handlers = {};
  omp.default({ on: (name, handler) => (handlers[name] = handler) });
  const ctx = { cwd: "/p", sessionManager: { getSessionId: () => "o" }, model: { provider: "local", id: "m", baseUrl: "http://127.0.0.1:1234/v1" } };
  handlers.before_provider_request({}, ctx);
  const started = Date.now() - 50;
  handlers.message_update({ message: { role: "assistant" } }, ctx);
  await new Promise((resolve) => setTimeout(resolve, 300));
  handlers.message_update({ message: { role: "assistant" } }, ctx);
  await handlers.message_end({
    message: { role: "assistant", provider: "local", model: "m", completedAt: started + 1500, duration: 1500, usage: { input: 9, output: 4 }, stopReason: "stop" },
  }, ctx);
  await new Promise((resolve) => setTimeout(resolve, 50));
  const lines = readFileSync(join(folder, "oh-my-pi.jsonl"), "utf8").trim().split("\n").map((line) => JSON.parse(line));
  const reply = lines.find((line) => line.event === "reply");
  assert.ok(reply.longestGapMs >= 250 && reply.longestGapMs < 1000, "the quiet stretch between the two pieces");
  assert.ok(reply.gapAtMs >= 0 && reply.gapAtMs < 1000, "and when it began");
});

test("pi and oh-my-pi: a reply names the tool calls it asked for, by id only", async () => {
  for (const [name, module, file] of [["pi", pi, "pi.jsonl"], ["omp", omp, "oh-my-pi.jsonl"]]) {
    const handlers = {};
    module.default({ on: (event, handler) => (handlers[event] = handler) });
    const ctx = { cwd: "/p", sessionManager: { getSessionId: () => "ids-" + name }, model: { provider: "local", id: "m", baseUrl: "http://127.0.0.1:1234/v1" } };
    handlers.before_provider_request({}, ctx);
    const content = [{ type: "text", text: "secret plan" }, { type: "toolCall", id: "call_1", name: "read", arguments: { path: "secret.txt" } },
      { type: "toolCall", id: "call_2", name: "grep", arguments: {} }];
    await handlers.message_end({
      message: { role: "assistant", provider: "local", model: "m", timestamp: Date.now() - 100, durationMs: 100, completedAt: Date.now(),
        duration: 100, usage: { input: 9, output: 4 }, stopReason: "toolUse", content },
    }, ctx);
    await new Promise((resolve) => setTimeout(resolve, 50));
    const lines = readFileSync(join(folder, file), "utf8").trim().split("\n").map((line) => JSON.parse(line)).filter((line) => line.session === "ids-" + name);
    const reply = lines.find((line) => line.event === "reply");
    assert.deepEqual(reply.toolCalls, ["call_1", "call_2"], name + ": the ids");
    assert.ok(!JSON.stringify(reply).includes("secret"), name + ": never the text or the arguments");
  }
});

test("pi and oh-my-pi: your prompt's length and a tool answer's size, as numbers only", async () => {
  for (const [name, module, file] of [["pi", pi, "pi.jsonl"], ["omp", omp, "oh-my-pi.jsonl"]]) {
    const handlers = {};
    module.default({ on: (event, handler) => (handlers[event] = handler) });
    const ctx = { cwd: "/p", sessionManager: { getSessionId: () => "ask-" + name }, model: { provider: "local", id: "m", baseUrl: "http://127.0.0.1:1234/v1" } };
    handlers.before_agent_start({ prompt: "Fix the failing test in parser.ts" }, ctx);
    handlers.agent_start({}, ctx);
    handlers.tool_execution_start({ toolName: "read", toolCallId: "r1" }, ctx);
    handlers.tool_execution_end({ toolName: "read", toolCallId: "r1", result: { content: [{ type: "text", text: "x".repeat(5000) }] } }, ctx);
    await new Promise((resolve) => setTimeout(resolve, 50));
    const lines = readFileSync(join(folder, file), "utf8").trim().split("\n").map((line) => JSON.parse(line)).filter((line) => line.session === "ask-" + name);
    const start = lines.find((line) => line.event === "task_start");
    assert.equal(start.askChars, 33, name + ": the prompt's length");
    assert.ok(!JSON.stringify(lines).includes("parser.ts"), name + ": never the prompt itself");
    const end = lines.find((line) => line.event === "tool_end");
    assert.ok(end.resultBytes > 5000 && end.resultBytes < 5100, name + ": the answer's size");
    assert.ok(!JSON.stringify(end).includes("xxxx"), name + ": never the answer itself");
  }
});

test("MCP servers: only a name and a host and port, or a program's name, leave the settings", async () => {
  const { writeFileSync } = await import("node:fs");
  const folder = mkdtempSync(join(tmpdir(), "tokenmeter-mcp-"));
  try {
    const file = join(folder, "opencode.jsonc");
    writeFileSync(file, `{
      // comments are allowed here
      "mcp": {
        "search": { "type": "remote", "url": "https://mcp-box.local:8931/mcp?key=SECRET", "headers": { "Authorization": "Bearer SECRET" } },
        "files": { "type": "local", "command": ["/usr/bin/npx", "-y", "server", "--token", "SECRET"], "environment": { "KEY": "SECRET" } },
        "off": { "type": "local", "command": ["x"], "enabled": false },
      }
    }`);
    const servers = opencode.mcpServers([join(folder, "missing.json"), file], ["mcp", "mcp.servers"]);
    assert.deepEqual(servers, [
      { name: "files", command: "npx" },
      { name: "search", host: "mcp-box.local", port: 8931 },
    ]);
    assert.ok(!JSON.stringify(servers).includes("SECRET"));
    const plain = join(folder, "mcp.json");
    writeFileSync(plain, JSON.stringify({ mcpServers: { wiki: { url: "http://[::1]:9000/sse" }, docs: { command: "uvx docs-mcp --key SECRET" } } }));
    assert.deepEqual(openclaw.mcpServers([plain], ["mcp.servers", "mcpServers"]), [
      { name: "docs", command: "uvx" },
      { name: "wiki", host: "::1", port: 9000 },
    ]);
  } finally {
    rmSync(folder, { recursive: true, force: true });
  }
});

test("oh-my-pi: a setup file written while the agent runs is followed without a restart", async () => {
  // An agent started before the setup script ran in its container: its first reports go to the usual folder, the
  // ones after the setup file appears to the shared folder it names, signed with the machine's name.
  const home = mkdtempSync(join(tmpdir(), "tokenmeter-home-"));
  const shared = mkdtempSync(join(tmpdir(), "tokenmeter-shared-"));
  const saved = { home: process.env.HOME, dir: process.env.TOKENMETER_REPORTS_DIR };
  process.env.HOME = home;
  delete process.env.TOKENMETER_REPORTS_DIR;
  try {
    const handlers = {};
    omp.default({ on: (name, handler) => (handlers[name] = handler) });
    const ctx = { cwd: "/p", sessionManager: { getSessionId: () => "late" }, model: { provider: "local", id: "m", baseUrl: "http://127.0.0.1:1234/v1" } };
    const reply = { message: { role: "assistant", provider: "local", model: "m", completedAt: Date.now(), duration: 100, usage: { input: 1, output: 1 }, stopReason: "stop" } };
    // Wait out the two seconds a look at the setup file is kept, from the tests before.
    await new Promise((resolve) => setTimeout(resolve, 2100));
    await handlers.message_end(reply, ctx);
    assert.equal(readFileSync(join(home, ".tokenmeter", "reports", "oh-my-pi.jsonl"), "utf8").trim().split("\n").length, 1);
    mkdirSync(join(home, ".tokenmeter"), { recursive: true });
    writeFileSync(join(home, ".tokenmeter", "reporter.json"), JSON.stringify({ machine: "box", place: "docker", reportsDir: shared }));
    await new Promise((resolve) => setTimeout(resolve, 2100));
    await handlers.message_end(reply, ctx);
    const lines = readFileSync(join(shared, "oh-my-pi.jsonl"), "utf8").trim().split("\n").map((line) => JSON.parse(line));
    assert.deepEqual(lines.map((line) => [line.event, line.machine]), [["reply", "box"]]);
  } finally {
    process.env.HOME = saved.home;
    process.env.TOKENMETER_REPORTS_DIR = saved.dir;
    rmSync(home, { recursive: true, force: true });
    rmSync(shared, { recursive: true, force: true });
  }
});
