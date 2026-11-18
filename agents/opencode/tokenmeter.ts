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

import { readFileSync } from "node:fs"
import { appendFile, mkdir } from "node:fs/promises"
import { homedir } from "node:os"
import { join } from "node:path"

const AGENT = process.env.TOKENMETER_AGENT || "opencode"
/** Written by Tokenmeter's setup script where the agent runs in a container, a VM or on another computer: the
 * reports folder that reaches Tokenmeter and the machine's name. Empty on Tokenmeter's own machine. */
const SETUP: any = (() => {
  try {
    return JSON.parse(readFileSync(join(homedir(), ".tokenmeter", "reporter.json"), "utf8")) || {}
  } catch {
    return {}
  }
})()
const DIR = process.env.TOKENMETER_REPORTS_DIR || SETUP.reportsDir || join(homedir(), ".tokenmeter", "reports")
const MACHINE = process.env.TOKENMETER_MACHINE || SETUP.machine || ""
/** Tokenmeter's address and key, where its setup script set this machine up to report over the network. */
const SERVER = process.env.TOKENMETER_URL || SETUP.url || ""
const KEY = process.env.TOKENMETER_KEY || SETUP.key || ""
const FILE = join(DIR, `${AGENT.replace(/[^A-Za-z0-9._-]+/g, "-")}.jsonl`)

let ready: Promise<unknown> | undefined

/** Appends one event. Reporting must never disturb the agent, so every failure is swallowed. */
async function report(event: Record<string, unknown>): Promise<void> {
  try {
    const line = `${JSON.stringify({ v: 2, agent: AGENT, ...(MACHINE ? { machine: MACHINE } : {}), ...event })}\n`
    if (SERVER) {
      // Set up to report over the network: post to Tokenmeter's machine instead of writing a file.
      await fetch(`${SERVER.replace(/\/+$/, "")}/v1/agent-reports`, {
        method: "POST",
        headers: { "Content-Type": "application/json", Authorization: `Bearer ${KEY}` },
        body: line,
        signal: AbortSignal.timeout(3000),
      })
      return
    }
    ready ??= mkdir(DIR, { recursive: true })
    await ready
    await appendFile(FILE, line)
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
