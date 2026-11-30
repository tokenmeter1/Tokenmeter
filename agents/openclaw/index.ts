// Tokenmeter reporter for OpenClaw (openclaw.ai).
//
// Tells Tokenmeter about every model request OpenClaw's agents make: which server it went to, the model, the
// tokens, how long it took and the time to the first byte. Tokenmeter shows that on the matching server's card and
// counts the tokens under this agent's name. Requests to servers Tokenmeter doesn't watch (cloud providers, for
// example) are ignored by Tokenmeter.
//
// It also tells what happens around the requests, for Tokenmeter's Sessions page: each run (a message to the agent
// to its answer) starting and ending, each tool running (its name only, never its arguments or output), and the
// context being compacted.
//
// Timings come from OpenClaw's model_call_started and model_call_ended hooks, which carry no tokens. The tokens are
// read when a run ends (agent_end), from its assistant messages' usage, so this plugin needs conversation access:
//
//   openclaw plugins enable tokenmeter
//   openclaw config set plugins.entries.tokenmeter.hooks.allowConversationAccess true
//
// It never reads or writes a prompt or a reply: of each message it reads the role, model, usage and stop reason.
// Install: copy this folder to ~/.openclaw/extensions/tokenmeter/ (Tokenmeter's Settings can do it). It writes one
// JSON line per event to ~/.tokenmeter/reports/<agent>.jsonl, described in agents/README.md of the Tokenmeter
// repository.

import { readFileSync, statSync } from "node:fs";
import { appendFile, mkdir } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";

const AGENT = process.env.TOKENMETER_AGENT || "openclaw";
/** Where reports go and how they are signed. Read again whenever Tokenmeter's setup file (~/.tokenmeter/reporter.json,
 * written by its setup script where the agent runs in a container, a VM or on another computer) changes, so an agent
 * that was already running when the setup script ran reports to the right place without a restart. Looked at no more
 * than every two seconds. */
let where: { dir: string; file: string; machine: string; server: string; key: string } | undefined;
let setupStamp = "";
let setupLooked = 0;
function settings(): { dir: string; file: string; machine: string; server: string; key: string } {
  const now = Date.now();
  if (where && now - setupLooked < 2000) return where;
  setupLooked = now;
  const path = join(homedir(), ".tokenmeter", "reporter.json");
  let stamp = path;
  try {
    const info = statSync(path);
    stamp = `${path}:${info.mtimeMs}:${info.size}`;
  } catch {}
  if (where && stamp === setupStamp) return where;
  setupStamp = stamp;
  let setup: any = {};
  try {
    setup = JSON.parse(readFileSync(path, "utf8")) || {};
  } catch {}
  const dir = process.env.TOKENMETER_REPORTS_DIR || setup.reportsDir || join(homedir(), ".tokenmeter", "reports");
  where = {
    dir,
    file: join(dir, `${AGENT.replace(/[^A-Za-z0-9._-]+/g, "-")}.jsonl`),
    machine: process.env.TOKENMETER_MACHINE || setup.machine || "",
    // Tokenmeter's address and key, where its setup script set this machine up to report over the network.
    server: process.env.TOKENMETER_URL || setup.url || "",
    key: process.env.TOKENMETER_KEY || setup.key || "",
  };
  return where;
}

/** Where OpenClaw's local providers listen when their config names no baseUrl. */
const LOCAL_DEFAULTS: Record<string, string> = {
  ollama: "http://127.0.0.1:11434",
  lmstudio: "http://localhost:1234/v1",
  "lm-studio": "http://localhost:1234/v1",
  vllm: "http://127.0.0.1:8000/v1",
  sglang: "http://127.0.0.1:30000/v1",
  "llama-cpp": "http://127.0.0.1:8080/v1",
  llamacpp: "http://127.0.0.1:8080/v1",
};

let ready: Promise<unknown> | undefined;
let readyFor = "";

/** Appends one event. Reporting must never disturb the agent, so every failure is swallowed. */
async function report(event: Record<string, unknown>): Promise<void> {
  try {
    const { dir, file, machine, server, key } = settings();
    const line = `${JSON.stringify({ v: 2, agent: AGENT, ...(machine ? { machine } : {}), ...event })}\n`;
    if (server) {
      // Set up to report over the network: post to Tokenmeter's machine instead of writing a file.
      await fetch(`${server.replace(/\/+$/, "")}/v1/agent-reports`, {
        method: "POST",
        headers: { "Content-Type": "application/json", Authorization: `Bearer ${key}` },
        body: line,
        signal: AbortSignal.timeout(3000),
      });
      return;
    }
    if (!ready || readyFor !== dir) {
      readyFor = dir;
      ready = mkdir(dir, { recursive: true });
    }
    await ready;
    await appendFile(file, line);
  } catch {
    ready = undefined;
  }
}

function count(value: unknown): number {
  return typeof value === "number" && Number.isFinite(value) && value > 0 ? Math.round(value) : 0;
}

interface Call {
  started: number;
  ended?: number;
  durationMs?: number;
  ttftMs?: number;
  provider: string;
  model: string;
  outcome?: string;
}

interface Run {
  started: number;
  session?: string;
  project?: string;
  calls: Call[];
}

/** Turns OpenClaw's hooks into report lines; separate from the plugin so it can be tested on its own. */
/** Tokenmeter gives each tool call its MCP server and the machine that server runs on. For that it needs the
 * servers the agent is set up with: each one's name and either its host and port or the name of the program the
 * agent starts. Nothing else of the settings is sent: no arguments, headers, environment or tokens, and of a URL
 * only the host and port. */
function mcpEntry(name: string, spec: any): Record<string, unknown> | undefined {
  if (!name || !spec || typeof spec !== "object" || spec.disabled === true || spec.enabled === false) return undefined;
  const url = [spec.url, spec.serverUrl, spec.httpUrl, spec.endpoint].find((value) => typeof value === "string" && value);
  if (url) {
    try {
      const parts = new URL(url);
      const usual: Record<string, number> = { "https:": 443, "wss:": 443, "http:": 80, "ws:": 80 };
      const host = parts.hostname.toLowerCase().replace(/^\[|\]$/g, "");
      return host ? { name: name.slice(0, 80), host, port: Number(parts.port) || usual[parts.protocol] || 0 } : undefined;
    } catch {
      return undefined;
    }
  }
  const command = Array.isArray(spec.command) ? spec.command[0] : spec.command;
  if (typeof command === "string" && command.trim()) {
    const program = command.trim().split(/\s+/)[0].split(/[\\/]/).pop() || "";
    return { name: name.slice(0, 80), command: program.slice(0, 60) };
  }
  return undefined;
}

/** The servers under `keys` ("mcpServers", "mcp.servers") of the settings files that exist, later files winning. */
export function mcpServers(files: string[], keys: string[]): Record<string, unknown>[] {
  const found = new Map<string, Record<string, unknown>>();
  for (const file of files) {
    let settings: any;
    try {
      // Settings files may carry comments.
      const text = readFileSync(file, "utf8").replace(/("(?:[^"\\]|\\.)*")|\/\/[^\n]*|\/\*[\s\S]*?\*\//g, (_all, quoted) => quoted ?? "");
      settings = JSON.parse(text.replace(/,(\s*[}\]])/g, "$1"));
    } catch {
      continue;
    }
    for (const key of keys) {
      const table = key.split(".").reduce((node: any, part) => node?.[part], settings);
      if (!table || typeof table !== "object") continue;
      for (const [name, spec] of Object.entries(table)) {
        const entry = mcpEntry(name, spec);
        if (entry) found.set(name, entry);
      }
    }
  }
  return [...found.values()].sort((a, b) => String(a.name).localeCompare(String(b.name))).slice(0, 40);
}

/** The list last sent, so it goes out once and again only when it changed. None set up, none sent. */
let sentServers = "[]";
function serversToSend(files: string[], keys: string[]): Record<string, unknown>[] | undefined {
  const servers = mcpServers(files, keys);
  const text = JSON.stringify(servers);
  if (text === sentServers) return undefined;
  sentServers = text;
  return servers;
}

export function reporter(config: any, send: (event: Record<string, unknown>) => unknown = report) {
  const runs = new Map<string, Run>();
  const calls = new Map<string, Call>();
  const compactionsBefore = new Map<string, number>();

  function baseUrl(provider: string): string | undefined {
    const configured = config?.models?.providers?.[provider];
    const url = configured?.baseUrl ?? configured?.baseURL;
    return typeof url === "string" && url ? url : LOCAL_DEFAULTS[provider];
  }

  function common(ctx: any, event?: any): Record<string, unknown> {
    return { session: event?.sessionId ?? ctx?.sessionId ?? ctx?.sessionKey, project: ctx?.workspaceDir };
  }

  function runFor(runId: string, ctx: any, event?: any): Run {
    let run = runs.get(runId);
    if (!run) {
      run = { started: Date.now(), calls: [], session: common(ctx, event).session as string, project: ctx?.workspaceDir };
      runs.set(runId, run);
      while (runs.size > 100) runs.delete(runs.keys().next().value as string);
      send({ event: "task_start", time: run.started, ...common(ctx, event) });
      const home = process.env.OPENCLAW_STATE_DIR || join(homedir(), ".openclaw");
      const servers = serversToSend([join(home, "openclaw.json")], ["mcp.servers", "mcpServers"]);
      if (servers) send({ event: "mcp_servers", time: run.started, session: run.session, servers });
    }
    return run;
  }

  return {
    model_call_started(event: any, ctx: any) {
      if (!event?.callId || !event?.runId) return;
      const call: Call = { started: Date.now(), provider: event.provider, model: event.model };
      calls.set(event.callId, call);
      runFor(event.runId, ctx, event).calls.push(call);
      const url = baseUrl(event.provider);
      if (url && event.model) {
        send({ event: "start", time: call.started, baseUrl: url, provider: event.provider, model: event.model, ...common(ctx, event) });
      }
    },

    model_call_ended(event: any) {
      const call = calls.get(event?.callId);
      if (!call) return;
      calls.delete(event.callId);
      call.ended = Date.now();
      call.durationMs = count(event.durationMs) || call.ended - call.started;
      call.ttftMs = count(event.timeToFirstByteMs) || undefined;
      call.outcome = event.outcome;
    },

    /** The run is over: one reply per assistant message it added, with the timing of its model call. */
    agent_end(event: any, ctx: any) {
      const runId = event?.runId ?? ctx?.runId;
      const run = runId ? runs.get(runId) : undefined;
      if (runId) runs.delete(runId);
      const since = (run?.started ?? Date.now()) - 1000;
      const messages = (Array.isArray(event?.messages) ? event.messages : []).filter(
        (message: any) => message?.role === "assistant" && message?.usage && count(message.timestamp) >= since,
      );
      const finished = (run?.calls ?? []).filter((call) => call.ended);
      const offset = Math.max(0, finished.length - messages.length);
      messages.forEach((message: any, index: number) => {
        const call = finished[offset + index];
        const provider = message.provider ?? call?.provider;
        const model = message.model ?? call?.model;
        const url = provider ? baseUrl(provider) : undefined;
        if (!url || !model) return;
        const usage = message.usage;
        const cached = count(usage.cacheRead);
        send({
          event: "reply",
          time: call?.ended ?? (count(message.timestamp) || Date.now()),
          baseUrl: url,
          provider,
          model,
          promptTokens: count(usage.input) + cached + count(usage.cacheWrite),
          cachedTokens: cached,
          outputTokens: count(usage.output),
          cacheWriteTokens: count(usage.cacheWrite) || undefined,
          durationMs: call?.durationMs,
          ttftMs: call?.ttftMs,
          stop: message.stopReason,
          error: message.errorMessage ? String(message.errorMessage).slice(0, 200) : undefined,
          session: run?.session ?? common(ctx).session,
          project: run?.project ?? ctx?.workspaceDir,
        });
      });
      send({
        event: "task_end",
        time: Date.now(),
        ok: event?.success !== false,
        stop: event?.success === false ? "error" : "stop",
        error: event?.error ? String(event.error).slice(0, 200) : undefined,
        session: run?.session ?? common(ctx).session,
        project: run?.project ?? ctx?.workspaceDir,
      });
    },

    before_tool_call(event: any, ctx: any) {
      send({ event: "tool_start", time: Date.now(), tool: event?.toolName ?? ctx?.toolName, callId: event?.toolCallId, ...common(ctx) });
    },

    after_tool_call(event: any, ctx: any) {
      send({
        event: "tool_end",
        time: Date.now(),
        tool: event?.toolName ?? ctx?.toolName,
        callId: event?.toolCallId,
        ok: !event?.error,
        ...common(ctx),
      });
    },

    before_compaction(event: any, ctx: any) {
      const key = String(ctx?.sessionId ?? ctx?.sessionKey ?? "");
      if (count(event?.tokenCount)) compactionsBefore.set(key, count(event.tokenCount));
    },

    after_compaction(event: any, ctx: any) {
      const key = String(ctx?.sessionId ?? ctx?.sessionKey ?? "");
      const before = compactionsBefore.get(key);
      compactionsBefore.delete(key);
      send({
        event: "compaction",
        time: Date.now(),
        tokensBefore: before,
        tokensAfter: before ? count(event?.tokenCount) || undefined : undefined,
        ...common(ctx),
      });
    },
  };
}

export default {
  id: "tokenmeter",
  name: "Tokenmeter",
  description: "Reports each model request's server, model, tokens and timing to Tokenmeter.",
  register(api: any) {
    const reports: Record<string, (event: any, ctx: any) => void> = reporter(api?.config) as any;
    for (const name of Object.keys(reports)) {
      api.on(name, (event: any, ctx: any) => {
        try {
          reports[name](event, ctx);
        } catch {}
      });
    }
  },
};
