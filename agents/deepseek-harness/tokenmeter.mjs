// Tokenmeter reporter for DeepSeek Harness (dsh, github.com/deepseek-ai/deepseek-harness).
//
// Tells Tokenmeter about every model request dsh makes: which server it went to, the model, the tokens, how long it
// took and the time to the first token. Tokenmeter shows that on the matching server's card and counts the tokens
// under this agent's name. Requests to servers Tokenmeter doesn't watch (DeepSeek's own API, for example) are
// ignored by Tokenmeter.
//
// It also tells what happens around the requests, for Tokenmeter's Sessions page: each turn (your message to the
// agent's answer) starting and ending, each tool running (its name only, never its arguments or output), retries,
// and the context being compacted.
//
// The server address comes from the llm-pi-ai provider's request-headers hook, so requests through dsh's own
// DeepSeek providers carry none and are not reported; local servers go through llm-pi-ai.
//
// Install: copy this file to ~/.dsh/tokenmeter/tokenmeter.mjs and add it to each profile's cordis.patch.yml under
// ~/.dsh/profiles/ (Tokenmeter's Settings does both). It writes one JSON line per event to
// ~/.tokenmeter/reports/<agent>.jsonl; the format is described in agents/README.md of the Tokenmeter repository. Of
// each event it reads only names, ids, times and token counts: never a prompt, a reply or a tool's data.

import { readFileSync, statSync, readdirSync } from 'node:fs'
import { appendFile, mkdir } from 'node:fs/promises'
import { homedir } from 'node:os'
import { join } from 'node:path'

const AGENT = process.env.TOKENMETER_AGENT || 'deepseek-harness'
/** Where reports go and how they are signed. Read again whenever Tokenmeter's setup file (~/.tokenmeter/reporter.json,
 * written by its setup script where the agent runs in a container, a VM or on another computer) changes, so an agent
 * that was already running when the setup script ran reports to the right place without a restart. Looked at no more
 * than every two seconds. */
let where
let setupStamp = ''
let setupLooked = 0
function settings() {
  const now = Date.now()
  if (where && now - setupLooked < 2000) return where
  setupLooked = now
  const path = join(homedir(), '.tokenmeter', 'reporter.json')
  let stamp = path
  try {
    const info = statSync(path)
    stamp = `${path}:${info.mtimeMs}:${info.size}`
  } catch {}
  if (where && stamp === setupStamp) return where
  setupStamp = stamp
  let setup = {}
  try {
    setup = JSON.parse(readFileSync(path, 'utf8')) || {}
  } catch {}
  const dir = process.env.TOKENMETER_REPORTS_DIR || setup.reportsDir || join(homedir(), '.tokenmeter', 'reports')
  where = {
    dir,
    file: join(dir, `${AGENT.replace(/[^A-Za-z0-9._-]+/g, '-')}.jsonl`),
    machine: process.env.TOKENMETER_MACHINE || setup.machine || '',
    // Tokenmeter's address and key, where its setup script set this machine up to report over the network.
    server: process.env.TOKENMETER_URL || setup.url || '',
    key: process.env.TOKENMETER_KEY || setup.key || '',
  }
  return where
}

export const name = 'tokenmeter'

let ready
let readyFor = ''

/** Appends one event. Reporting must never disturb the agent, so every failure is swallowed. */
async function report(event) {
  try {
    const { dir, file, machine, server, key } = settings()
    const line = `${JSON.stringify({ v: 2, agent: AGENT, ...(machine ? { machine } : {}), ...event })}\n`
    if (server) {
      // Set up to report over the network: post to Tokenmeter's machine instead of writing a file.
      await fetch(`${server.replace(/\/+$/, '')}/v1/agent-reports`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${key}` },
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

function count(value) {
  return typeof value === 'number' && Number.isFinite(value) && value > 0 ? Math.round(value) : 0
}

function short(value) {
  if (value == null) return undefined
  const text = String(typeof value === 'object' ? value.message ?? value.reason ?? value.code ?? value.name ?? '' : value)
  return text.slice(0, 200) || undefined
}

/** The MCP servers of cordis.patch.yml texts: the `@deepseek-ai/dsh-mcp-client` entries, each with its serverName
 * and either the host and port of its url or the name of its command. Read line by line (the patch is a list of
 * entries), and nothing else of an entry is taken: no arguments, headers or environment. */
export function mcpServers(texts) {
  const found = new Map()
  const plain = (value) => value.replace(/\s+#.*$/, '').trim().replace(/^(['"])(.*)\1$/, '$2').replace(/^<(.*)>$/, '$1')
  for (const text of texts) {
    // An entry starts at a "- " line and runs to the next one that is no deeper.
    const lines = String(text).split(/\r?\n/)
    let entry
    const close = () => {
      if (!entry?.client || !/^[A-Za-z0-9_-]{1,32}$/.test(entry.serverName ?? '')) return
      if (entry.url) {
        try {
          const url = new URL(entry.url)
          const port = Number(url.port) || (url.protocol === 'https:' ? 443 : 80)
          found.set(entry.serverName, { name: entry.serverName, host: url.hostname.replace(/^\[|\]$/g, ''), port })
        } catch {}
      } else if (entry.command) {
        found.set(entry.serverName, { name: entry.serverName, command: entry.command.split(/[\\/]/).pop().split(' ')[0] })
      }
    }
    for (const line of lines) {
      const item = /^(\s*)-\s+(.*)$/.exec(line)
      const indent = item ? item[1].length : /^(\s*)/.exec(line)[1].length
      let rest = line.trim()
      if (item && (!entry || indent <= entry.indent)) {
        close()
        entry = { indent }
        rest = item[2]
      }
      if (!entry || !rest || rest.startsWith('#')) continue
      const pair = /^([A-Za-z]+):\s*(.+)$/.exec(rest)
      if (!pair) continue
      const value = plain(pair[2])
      if (pair[1] === 'name' && value === '@deepseek-ai/dsh-mcp-client') entry.client = true
      else if (['serverName', 'url', 'command'].includes(pair[1]) && !value.startsWith('!!')) entry[pair[1]] ??= value
    }
    close()
  }
  return [...found.values()].sort((a, b) => a.name.localeCompare(b.name)).slice(0, 40)
}

/** The patches of every profile under ~/.dsh/profiles, as texts. */
function patches() {
  const folder = join(process.env.DSH_HOME || join(homedir(), '.dsh'), 'profiles')
  const texts = []
  try {
    for (const profile of readdirSync(folder).sort()) {
      try {
        texts.push(readFileSync(join(folder, profile, 'cordis.patch.yml'), 'utf8'))
      } catch {}
    }
  } catch {}
  return texts
}

/** Turns dsh's hooks into report lines; separate from the plugin so it can be tested on its own. */
export function reporter(project, send = report, read = patches) {
  /** The server list last sent, so it goes out once and again only when it changed. None set up, none sent. */
  let sentServers = '[]'
  /** The latest request of each session: its server and when it went out. */
  const requests = new Map()
  /** The server each provider/model was last sent to, for a reply whose request isn't known by session. */
  const servers = new Map()
  /** When each session's current step started. */
  const steps = new Map()
  /** Tool names, by call. */
  const tools = new Map()

  function forget(map, limit = 500) {
    while (map.size > limit) map.delete(map.keys().next().value)
  }

  function common(session) {
    return { session: session || undefined, project }
  }

  return {
    /** A model request is about to go out (llm-pi-ai only). Side requests (titles, compaction and the like) carry a
     * purpose and are left out: they have no reply event to close them. */
    request(request) {
      if (!request?.baseURL || !request?.model || request.purpose) return
      const session = typeof request.sessionId === 'string' ? request.sessionId : ''
      const started = Date.now()
      requests.set(session, { baseUrl: request.baseURL, provider: request.provider, model: request.model, started })
      servers.set(`${request.provider}/${request.model}`, request.baseURL)
      forget(requests)
      forget(servers)
      send({ event: 'start', time: started, baseUrl: request.baseURL, provider: request.provider, model: request.model, ...common(session) })
    },

    event(sessionId, event) {
      const session = typeof sessionId === 'string' ? sessionId : ''
      const data = event?.data ?? {}
      const time = count(event?.time) || Date.now()
      switch (event?.type) {
        case 'turn/start': {
          let servers = []
          try {
            servers = mcpServers(read())
          } catch {}
          const listed = JSON.stringify(servers)
          if (listed !== sentServers) {
            sentServers = listed
            send({ event: 'mcp_servers', time, servers, ...common(session) })
          }
          send({ event: 'task_start', time, ...common(session) })
          break
        }
        case 'turn/end': {
          const kind = data.reason?.kind
          const failed = kind === 'error' || kind === 'blocked'
          const aborted = kind === 'aborted' || kind === 'interrupted'
          send({
            event: 'task_end',
            time,
            ok: !failed && !aborted,
            stop: failed ? 'error' : aborted ? 'aborted' : kind === 'max-tokens' ? 'length' : 'stop',
            error: kind === 'error' ? short(data.reason.error) : undefined,
            ...common(session),
          })
          break
        }
        case 'step/start':
          steps.set(session, time)
          forget(steps)
          break
        case 'assistant/message': {
          const source = data.message?.source ?? {}
          const request = requests.get(session)
          const provider = source.provider ?? request?.provider
          const model = source.model ?? request?.model
          const sameModel = request && request.model === model && (!source.provider || request.provider === source.provider)
          const baseUrl = sameModel ? request.baseUrl : servers.get(`${provider}/${model}`)
          if (!baseUrl || !model) break
          const started = (sameModel ? request.started : undefined) ?? steps.get(session)
          const stream = Array.isArray(data.stream) ? data.stream : []
          const firsts = stream.map((record) => count(record?.time0) || count(record?.time)).filter(Boolean)
          const first = firsts.length ? Math.min(...firsts) : undefined
          const usage = data.usage ?? {}
          const cached = count(usage.cacheReadTokens)
          const toolCalls = Array.isArray(data.message?.content)
            && data.message.content.some((part) => part?.type === 'tool-call' || part?.type === 'tool_call')
          send({
            event: 'reply',
            time,
            baseUrl,
            provider,
            model,
            promptTokens: count(usage.inputTokens) + cached + count(usage.cacheWriteTokens),
            cachedTokens: cached,
            outputTokens: count(usage.outputTokens),
            durationMs: started && time > started ? time - started : undefined,
            ttftMs: started && first && first > started ? first - started : undefined,
            stop: data.interrupted ? 'aborted' : toolCalls ? 'tool_calls' : 'stop',
            ...common(session),
          })
          break
        }
        case 'tool/call':
          if (data.callId && data.name) tools.set(data.callId, data.name)
          forget(tools)
          send({ event: 'tool_start', time, tool: data.name, callId: data.callId, ...common(session) })
          break
        case 'tool/result': {
          const callId = data.message?.source?.callId ?? data.message?.toolCallId
          send({
            event: 'tool_end',
            time,
            tool: tools.get(callId),
            callId,
            ok: !data.error && data.message?.isError !== true,
            ...common(session),
          })
          tools.delete(callId)
          break
        }
        case 'llm/retry':
          send({ event: 'retry', time, attempt: count(data.retry) || undefined, error: short(data.failure), ...common(session) })
          break
        case 'compaction/end':
          send({ event: 'compaction', time, ...common(session) })
          break
      }
    },
  }
}

export function apply(ctx) {
  const reports = reporter(process.cwd())
  ctx.on('llm-pi-ai/request-headers', (request, _headers, next) => {
    try {
      reports.request(request)
    } catch {}
    return next()
  })
  ctx.on('session/event', (session, event) => {
    try {
      reports.event(session?.id, event)
    } catch {}
  })
}
