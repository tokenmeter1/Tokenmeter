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

import { readFileSync } from "node:fs";
import { appendFile, mkdir } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";

const AGENT = process.env.TOKENMETER_AGENT || "openclaw";
/** Written by Tokenmeter's setup script where the agent runs in a container, a VM or on another computer: the
 * reports folder that reaches Tokenmeter and the machine's name. Empty on Tokenmeter's own machine. */
const SETUP: any = (() => {
  try {
    return JSON.parse(readFileSync(join(homedir(), ".tokenmeter", "reporter.json"), "utf8")) || {};
  } catch {
    return {};
  }
})();
const DIR = process.env.TOKENMETER_REPORTS_DIR || SETUP.reportsDir || join(homedir(), ".tokenmeter", "reports");
const MACHINE = process.env.TOKENMETER_MACHINE || SETUP.machine || "";
/** Tokenmeter's address and key, where its setup script set this machine up to report over the network. */
const SERVER = process.env.TOKENMETER_URL || SETUP.url || "";
const KEY = process.env.TOKENMETER_KEY || SETUP.key || "";
const FILE = join(DIR, `${AGENT.replace(/[^A-Za-z0-9._-]+/g, "-")}.jsonl`);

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

/** Appends one event. Reporting must never disturb the agent, so every failure is swallowed. */
async function report(event: Record<string, unknown>): Promise<void> {
  try {
    const line = `${JSON.stringify({ v: 2, agent: AGENT, ...(MACHINE ? { machine: MACHINE } : {}), ...event })}\n`;
    if (SERVER) {
      // Set up to report over the network: post to Tokenmeter's machine instead of writing a file.
      await fetch(`${SERVER.replace(/\/+$/, "")}/v1/agent-reports`, {
        method: "POST",
        headers: { "Content-Type": "application/json", Authorization: `Bearer ${KEY}` },
        body: line,
        signal: AbortSignal.timeout(3000),
      });
      return;
    }
    ready ??= mkdir(DIR, { recursive: true });
    await ready;
    await appendFile(FILE, line);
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
