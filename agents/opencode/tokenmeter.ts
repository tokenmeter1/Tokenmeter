// Tokenmeter reporter for OpenCode 2 (opencode.ai).
//
// Tells Tokenmeter about every model request OpenCode makes: which server it went to, the model, the tokens, how
// long it took and the time to the first token. Tokenmeter shows that on the matching server's card and counts the
// tokens under this agent's name. Requests to servers Tokenmeter doesn't watch (cloud providers, for example) are
// ignored by Tokenmeter.
//
// It also tells what happens around the requests, for Tokenmeter's Sessions page: each task (your prompt to the
// agent's final answer) starting and ending, each tool running (its name only, never its input or output),
// retries, and the context being compacted.
//
// Install: copy this file to ~/.config/opencode/plugins/tokenmeter.ts (Tokenmeter's Settings can do it). OpenCode 1
// plugins work differently and are not supported. It writes one JSON line per event to
// ~/.tokenmeter/reports/<agent>.jsonl; the format is described in agents/README.md of the Tokenmeter repository. It
// never reads or sends prompts or replies: it reads the request's address and nothing else of it.

import { readFileSync, statSync } from "node:fs"
import { appendFile, mkdir } from "node:fs/promises"
import { homedir } from "node:os"
import { join } from "node:path"

const AGENT = process.env.TOKENMETER_AGENT || "opencode"
/** Where reports go and how they are signed. Read again whenever Tokenmeter's setup file (~/.tokenmeter/reporter.json,
 * written by its setup script where the agent runs in a container, a VM or on another computer) changes, so an agent
 * that was already running when the setup script ran reports to the right place without a restart. Looked at no more
 * than every two seconds. */
let where: { dir: string; file: string; machine: string; server: string; key: string } | undefined
let setupStamp = ""
let setupLooked = 0
function settings(): { dir: string; file: string; machine: string; server: string; key: string } {
  const now = Date.now()
  if (where && now - setupLooked < 2000) return where
  setupLooked = now
  const path = join(homedir(), ".tokenmeter", "reporter.json")
  let stamp = path
  try {
    const info = statSync(path)
    stamp = `${path}:${info.mtimeMs}:${info.size}`
  } catch {}
  if (where && stamp === setupStamp) return where
  setupStamp = stamp
  let setup: any = {}
  try {
    setup = JSON.parse(readFileSync(path, "utf8")) || {}
  } catch {}
  const dir = process.env.TOKENMETER_REPORTS_DIR || setup.reportsDir || join(homedir(), ".tokenmeter", "reports")
  where = {
    dir,
    file: join(dir, `${AGENT.replace(/[^A-Za-z0-9._-]+/g, "-")}.jsonl`),
    machine: process.env.TOKENMETER_MACHINE || setup.machine || "",
    // Tokenmeter's address and key, where its setup script set this machine up to report over the network.
    server: process.env.TOKENMETER_URL || setup.url || "",
    key: process.env.TOKENMETER_KEY || setup.key || "",
  }
  return where
}

let ready: Promise<unknown> | undefined
let readyFor = ""

/** Appends one event. Reporting must never disturb the agent, so every failure is swallowed. */
async function report(event: Record<string, unknown>): Promise<void> {
  try {
    const { dir, file, machine, server, key } = settings()
    const line = `${JSON.stringify({ v: 2, agent: AGENT, ...(machine ? { machine } : {}), ...event })}\n`
    if (server) {
      // Set up to report over the network: post to Tokenmeter's machine instead of writing a file.
      await fetch(`${server.replace(/\/+$/, "")}/v1/agent-reports`, {
        method: "POST",
        headers: { "Content-Type": "application/json", Authorization: `Bearer ${key}` },
        body: line,
        signal: AbortSignal.timeout(3000),
      })
      return
    }
    if (!ready || readyFor !== dir) {
      readyFor = dir
      ready = mkdir(dir, { recursive: true })
    }
    await ready
    await appendFile(file, line)
  } catch {
    ready = undefined
  }
}

function count(value: unknown): number {
  return typeof value === "number" && Number.isFinite(value) && value > 0 ? Math.round(value) : 0
}

/** Milliseconds since 1970 from an event's time, which may be in seconds. */
function millis(value: unknown): number | undefined {
  const n = count(value)
  if (!n) return undefined
  return n < 1e11 ? n * 1000 : n
}

/** The origin of a request's URL: what Tokenmeter matches to a server it watches. */
function origin(url: string): string | undefined {
  try {
    const parsed = new URL(url)
    return `${parsed.protocol}//${parsed.host}`
  } catch {
    return undefined
  }
}

interface Step {
  sessionID: string
  started: number
  first?: number
  provider?: string
  model?: string
}

/** Turns OpenCode's session events into report lines; separate from the plugin so it can be tested on its own. */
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

export function reporter(project: string | undefined, send: (event: Record<string, unknown>) => unknown = report) {
  /** The server each session's requests last went to. */
  const servers = new Map<string, string>()
  /** Model steps under way, by assistant message. */
  const steps = new Map<string, Step>()
  /** Tool names, by call. */
  const tools = new Map<string, string>()

  function common(sessionID: string): Record<string, unknown> {
    return { session: sessionID || undefined, project }
  }

  function forget<T>(map: Map<string, T>, limit = 500) {
    while (map.size > limit) map.delete(map.keys().next().value as string)
  }

  return {
    /** A request of the agent loop is being sent: remembers where to. Title and other side requests can go to
     * another model, so they are left out. */
    request(sessionID: string, url: string, kind?: string) {
      if (kind && kind !== "primary") return
      const server = origin(url)
      if (server && sessionID) servers.set(sessionID, server)
      forget(servers)
    },

    event(event: any) {
      const data = event?.data ?? {}
      const sessionID: string = typeof data.sessionID === "string" ? data.sessionID : ""
      const time = millis(event?.created) ?? Date.now()
      switch (event?.type) {
        case "session.execution.started":
          send({ event: "task_start", time, ...common(sessionID) })
          {
            const home = process.env.OPENCODE_CONFIG_DIR || join(process.env.XDG_CONFIG_HOME || join(homedir(), ".config"), "opencode")
            const folders = [home, ...(project ? [project] : [])]
            const servers = serversToSend(folders.flatMap((folder) => [join(folder, "opencode.json"), join(folder, "opencode.jsonc")]), ["mcp", "mcp.servers"])
            if (servers) send({ event: "mcp_servers", time, session: sessionID || undefined, servers })
          }
          break
        case "session.execution.succeeded":
        case "session.execution.failed":
        case "session.execution.interrupted": {
          const failed = event.type === "session.execution.failed"
          const interrupted = event.type === "session.execution.interrupted"
          send({
            event: "task_end",
            time,
            ok: !failed && !interrupted,
            stop: failed ? "error" : interrupted ? "aborted" : "stop",
            error: failed ? String(data.error?.message ?? data.error?.type ?? "").slice(0, 200) || undefined : undefined,
            ...common(sessionID),
          })
          break
        }
        case "session.step.started": {
          const step: Step = {
            sessionID,
            started: millis(data.started) ?? time,
            provider: data.model?.providerID,
            model: data.model?.id,
          }
          steps.set(data.assistantMessageID, step)
          forget(steps)
          const baseUrl = servers.get(sessionID)
          if (baseUrl && step.model) {
            send({ event: "start", time: step.started, baseUrl, provider: step.provider, model: step.model, ...common(sessionID) })
          }
          break
        }
        case "session.step.first-token": {
          const step = steps.get(data.assistantMessageID)
          if (step && !step.first) step.first = time
          break
        }
        case "session.step.ended":
        case "session.step.failed": {
          const step = steps.get(data.assistantMessageID)
          steps.delete(data.assistantMessageID)
          const baseUrl = servers.get(sessionID)
          if (!step?.model || !baseUrl) break
          const tokens = data.tokens ?? {}
          const cached = count(tokens.cache?.read)
          const failed = event.type === "session.step.failed"
          send({
            event: "reply",
            time,
            baseUrl,
            provider: step.provider,
            model: step.model,
            promptTokens: count(tokens.input) + cached + count(tokens.cache?.write),
            cachedTokens: cached,
            outputTokens: count(tokens.output) + count(tokens.reasoning),
            reasoningTokens: count(tokens.reasoning) || undefined,
            cacheWriteTokens: count(tokens.cache?.write) || undefined,
            durationMs: time > step.started ? time - step.started : undefined,
            ttftMs: step.first && step.first > step.started ? step.first - step.started : undefined,
            stop: failed ? "error" : data.finish,
            error: failed ? String(data.error?.message ?? data.error?.type ?? "").slice(0, 200) || undefined : undefined,
            ...common(sessionID),
          })
          break
        }
        case "session.tool.input.started":
          if (data.id && data.name) tools.set(data.id, data.name)
          forget(tools)
          break
        case "session.tool.called":
          send({ event: "tool_start", time, tool: tools.get(data.id), callId: data.id, ...common(sessionID) })
          break
        case "session.tool.success":
        case "session.tool.failed":
          send({
            event: "tool_end",
            time,
            tool: tools.get(data.id),
            callId: data.id,
            ok: event.type === "session.tool.success",
            ...common(sessionID),
          })
          tools.delete(data.id)
          break
        case "session.retry.scheduled":
          send({
            event: "retry",
            time,
            attempt: count(data.attempt) || undefined,
            error: String(data.error?.message ?? data.error?.type ?? "").slice(0, 200) || undefined,
            ...common(sessionID),
          })
          break
        case "session.compaction.ended":
          send({ event: "compaction", time, ...common(sessionID) })
          break
      }
    },
  }
}

const TYPES = [
  "session.execution.started",
  "session.execution.succeeded",
  "session.execution.failed",
  "session.execution.interrupted",
  "session.step.started",
  "session.step.first-token",
  "session.step.ended",
  "session.step.failed",
  "session.tool.input.started",
  "session.tool.called",
  "session.tool.success",
  "session.tool.failed",
  "session.retry.scheduled",
  "session.compaction.ended",
]

export default {
  id: "tokenmeter",
  async setup(ctx: any) {
    const reports = reporter(ctx?.location?.directory)
    const registration = await ctx.session.hook("http.request", (event: any) => {
      try {
        reports.request(event.sessionID, event.request?.url, event.kind)
      } catch {}
    })
    const controller = new AbortController()
    void (async () => {
      try {
        for await (const event of ctx.event.subscribe({ types: TYPES, signal: controller.signal })) {
          try {
            reports.event(event)
          } catch {}
        }
      } catch {}
    })()
    return async () => {
      controller.abort()
      await registration?.dispose?.()
    }
  },
}
