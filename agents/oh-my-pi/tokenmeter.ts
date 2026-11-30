// Tokenmeter reporter for oh-my-pi (omp).
//
// Tells Tokenmeter about every model request this agent makes: which server it went to, the model, the
// tokens, how long it took and the time to the first token. Tokenmeter shows that on the matching server's
// card and counts the tokens under this agent's name. Requests to servers Tokenmeter doesn't watch (cloud
// providers, for example) are ignored by Tokenmeter.
//
// It also tells what happens around the requests, for Tokenmeter's Sessions page: each task (your prompt to the
// agent's final answer) starting and ending, each tool running (its name only, never its arguments or output),
// automatic retries, and the context being compacted.
//
// Install: copy this file to ~/.omp/agent/extensions/tokenmeter.ts (Tokenmeter's Settings can do it).
// It writes one JSON line per event to ~/.tokenmeter/reports/<agent>.jsonl; the format is described in
// agents/README.md of the Tokenmeter repository. It never reads or sends prompts or replies.

import { readFileSync, statSync } from "node:fs";
import { appendFile, mkdir } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";

const AGENT = process.env.TOKENMETER_AGENT || "oh-my-pi";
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

/** How big a value is in bytes, written out (a tool's answer): the number only, never sent as text. */
function size(value: unknown): number | undefined {
	if (value === undefined || value === null) return undefined;
	try {
		const text = typeof value === "string" ? value : JSON.stringify(value);
		return typeof text === "string" ? Buffer.byteLength(text, "utf8") : undefined;
	} catch {
		return undefined;
	}
}

function count(value: unknown): number {
	return typeof value === "number" && Number.isFinite(value) && value > 0 ? Math.round(value) : 0;
}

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

export default function (pi: any) {
	/** The server each model was last sent to, by "provider/model", for replies from a model other than the session's. */
	const servers = new Map<string, string>();

	function common(ctx: any): Record<string, unknown> {
		let session: string | undefined;
		try {
			session = ctx?.sessionManager?.getSessionId?.();
		} catch {}
		return { session, project: ctx?.cwd, subagent: ctx?.agent?.kind === "sub" ? true : undefined };
	}

	function baseUrlFor(provider: string, model: string, ctx: any): string | undefined {
		const known = servers.get(`${provider}/${model}`);
		if (known) return known;
		const current = ctx?.model;
		if (current?.provider === provider && current?.id === model && current?.baseUrl) return current.baseUrl;
		try {
			return ctx?.modelRegistry?.find?.(provider, model)?.baseUrl;
		} catch {
			return undefined;
		}
	}

	// A request is about to go to the provider: lets Tokenmeter show this agent as waiting on that server.
	pi.on("before_provider_request", (_event: any, ctx: any) => {
		const model = ctx?.model;
		beats.delete(sessionOf(ctx));
		if (!model?.baseUrl || !model?.id) return;
		servers.set(`${model.provider}/${model.id}`, model.baseUrl);
		// Not awaited: the request must not wait for the report.
		void report({
			event: "start",
			time: Date.now(),
			baseUrl: model.baseUrl,
			provider: model.provider,
			model: model.id,
			...common(ctx),
		});
	});

	// Around the requests (format 2). Every handler only notes the time and never waits for the report.

	/** Whether a task is open, by session, so a loop that continues by itself stays one task. */
	const openTasks = new Set<string>();
	/** The reply now streaming in each session: when its last piece came, its longest quiet stretch so far and when
	 * that began. */
	const beats = new Map<string, { last: number; gap: number; at: number }>();
	function sessionOf(ctx: any): string {
		const id = common(ctx).session;
		return typeof id === "string" ? id : "";
	}

	// The agent loop starts on your prompt: a task begins.
	// How long your prompt is (the number of characters only), for the task that starts on it.
	const asks = new Map<string, number>();
	pi.on("before_agent_start", (event: any, ctx: any) => {
		if (typeof event?.prompt === "string") asks.set(sessionOf(ctx), event.prompt.length);
	});

	pi.on("agent_start", (_event: any, ctx: any) => {
		const session = sessionOf(ctx);
		if (openTasks.has(session)) return;
		openTasks.add(session);
		const askChars = asks.get(session);
		asks.delete(session);
		void report({ event: "task_start", time: Date.now(), askChars, ...common(ctx) });
		const cwd = ctx?.cwd || process.cwd();
		const servers = serversToSend(
			[join(homedir(), ".omp", "agent", "mcp.json"), join(cwd, ".mcp.json"), join(cwd, ".omp", "mcp.json")],
			["mcpServers", "servers"],
		);
		if (servers) void report({ event: "mcp_servers", time: Date.now(), session, servers });
	});

	// The loop settled. It is the task's end unless it will continue by itself.
	pi.on("agent_end", (event: any, ctx: any) => {
		if (event?.willContinue) return;
		const session = sessionOf(ctx);
		if (!openTasks.delete(session)) return;
		const messages: any[] = Array.isArray(event?.messages) ? event.messages : [];
		const last = [...messages].reverse().find(message => message?.role === "assistant");
		void report({
			event: "task_end",
			time: Date.now(),
			stop: last?.stopReason,
			error: last?.errorMessage ? String(last.errorMessage).slice(0, 200) : undefined,
			ok: last ? last.stopReason !== "error" && last.stopReason !== "aborted" : undefined,
			...common(ctx),
		});
	});

	pi.on("tool_execution_start", (event: any, ctx: any) => {
		void report({ event: "tool_start", time: Date.now(), tool: event?.toolName, callId: event?.toolCallId, ...common(ctx) });
	});

	pi.on("tool_execution_end", (event: any, ctx: any) => {
		void report({
			event: "tool_end",
			time: Date.now(),
			tool: event?.toolName,
			callId: event?.toolCallId,
			ok: event?.isError ? false : true,
			resultBytes: size(event?.result),
			...common(ctx),
		});
	});

	pi.on("auto_retry_start", (event: any, ctx: any) => {
		void report({
			event: "retry",
			time: Date.now(),
			attempt: count(event?.attempt) || undefined,
			error: event?.errorMessage ? String(event.errorMessage).slice(0, 200) : undefined,
			...common(ctx),
		});
	});

	pi.on("auto_compaction_end", (event: any, ctx: any) => {
		if (event?.aborted || event?.skipped || !event?.result) return;
		const result = event.result;
		void report({
			event: "compaction",
			time: Date.now(),
			stop: event?.action,
			tokensBefore: count(result?.tokensBefore) || undefined,
			tokensAfter: count(result?.tokensAfter) || undefined,
			...common(ctx),
		});
	});

	// Each streamed piece of a reply: its longest quiet stretch, which Tokenmeter compares with what its Engine
	// Proxy saw pass.
	pi.on("message_update", (event: any, ctx: any) => {
		if (event?.message?.role !== "assistant") return;
		const session = sessionOf(ctx);
		const now = Date.now();
		const beat = beats.get(session);
		if (!beat) {
			beats.set(session, { last: now, gap: 0, at: 0 });
		} else {
			if (now - beat.last > beat.gap) {
				beat.gap = now - beat.last;
				beat.at = beat.last;
			}
			beat.last = now;
		}
	});

	// A reply finished (or failed): its tokens and timing.
	pi.on("message_end", async (event: any, ctx: any) => {
		const message = event?.message;
		if (message?.role !== "assistant" || !message.model) return;
		const session = sessionOf(ctx);
		const beat = beats.get(session);
		beats.delete(session);
		const completed = count(message.completedAt), duration = count(message.duration);
		const started = completed && duration ? completed - duration : 0;
		const baseUrl = baseUrlFor(message.provider, message.model, ctx);
		if (!baseUrl) return;
		const usage = message.usage ?? {};
		const cached = count(usage.cacheRead);
		await report({
			event: "reply",
			time: count(message.completedAt) || Date.now(),
			baseUrl,
			provider: message.provider,
			model: message.model,
			promptTokens: count(usage.input) + cached + count(usage.cacheWrite),
			cachedTokens: cached,
			outputTokens: count(usage.output),
			cacheWriteTokens: count(usage.cacheWrite) || undefined,
			durationMs: count(message.duration) || undefined,
			ttftMs: count(message.ttft) || undefined,
			// The longest quiet stretch between two streamed pieces, as this agent saw it, and when it began.
			longestGapMs: beat && beat.gap >= 250 ? beat.gap : undefined,
			gapAtMs: beat && beat.gap >= 250 && started && beat.at >= started ? beat.at - started : undefined,
			stop: message.stopReason,
			// The ids of the tool calls this reply asked for (the same ids its tools' events carry), never their arguments.
			toolCalls: toolCallIds(message),
			error: message.errorMessage ? String(message.errorMessage).slice(0, 200) : undefined,
			...common(ctx),
		});
	});
}

/** The ids of the tool calls an assistant message asked for, at most 64; undefined when it asked for none. */
function toolCallIds(message: any): string[] | undefined {
	const content = Array.isArray(message?.content) ? message.content : [];
	const ids = content
		.filter((part: any) => part?.type === "toolCall" && typeof part.id === "string" && part.id)
		.map((part: any) => String(part.id).slice(0, 80))
		.slice(0, 64);
	return ids.length ? ids : undefined;
}
