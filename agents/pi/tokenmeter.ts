// Tokenmeter reporter for Pi (the pi coding agent, github.com/badlogic/pi-mono).
//
// Tells Tokenmeter about every model request this agent makes: which server it went to, the model, the tokens,
// how long it took and the time to the first token. Tokenmeter shows that on the matching server's card and counts
// the tokens under this agent's name. Requests to servers Tokenmeter doesn't watch (cloud providers, for example)
// are ignored by Tokenmeter.
//
// It also tells what happens around the requests, for Tokenmeter's Sessions page: each task (your prompt to the
// agent's final answer) starting and ending, each tool running (its name only, never its arguments or output), and
// the context being compacted.
//
// Install: copy this file to ~/.pi/agent/extensions/tokenmeter.ts (Tokenmeter's Settings can do it). It writes one
// JSON line per event to ~/.tokenmeter/reports/<agent>.jsonl; the format is described in agents/README.md of the
// Tokenmeter repository. It never reads or sends prompts or replies.

import { readFileSync } from "node:fs";
import { appendFile, mkdir } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";

const AGENT = process.env.TOKENMETER_AGENT || "pi";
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

export default function (pi: any) {
	/** The server each model was last sent to, by "provider/model". */
	const servers = new Map<string, string>();
	/** When the reply now streaming in each session showed its first token. */
	const firstTokens = new Map<string, number>();
	/** Whether a task is open, by session, and the stop reason of its latest reply. */
	const openTasks = new Map<string, string | undefined>();

	function sessionOf(ctx: any): string {
		try {
			const id = ctx?.sessionManager?.getSessionId?.();
			return typeof id === "string" ? id : "";
		} catch {
			return "";
		}
	}

	function common(ctx: any): Record<string, unknown> {
		return { session: sessionOf(ctx) || undefined, project: ctx?.cwd };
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

	// A request is about to go out: lets Tokenmeter show this agent as waiting on that server.
	pi.on("before_provider_request", (_event: any, ctx: any) => {
		const model = ctx?.model;
		firstTokens.delete(sessionOf(ctx));
		if (!model?.baseUrl || !model?.id) return;
		servers.set(`${model.provider}/${model.id}`, model.baseUrl);
		// Not awaited: the request must not wait for the report.
		void report({ event: "start", time: Date.now(), baseUrl: model.baseUrl, provider: model.provider, model: model.id, ...common(ctx) });
	});

	// The first streamed piece of a reply: the wait for the first token ends here.
	pi.on("message_update", (event: any, ctx: any) => {
		if (event?.message?.role !== "assistant") return;
		const session = sessionOf(ctx);
		if (!firstTokens.has(session)) firstTokens.set(session, Date.now());
	});

	// A reply finished (or failed): its tokens and timing. Pi stamps each reply with when its request started and
	// how long it took.
	pi.on("message_end", async (event: any, ctx: any) => {
		const message = event?.message;
		if (message?.role !== "assistant" || !message.model) return;
		const session = sessionOf(ctx);
		const first = firstTokens.get(session);
		firstTokens.delete(session);
		if (openTasks.has(session)) openTasks.set(session, message.stopReason);
		const baseUrl = baseUrlFor(message.provider, message.model, ctx);
		if (!baseUrl) return;
		const usage = message.usage ?? {};
		const cached = count(usage.cacheRead);
		const started = count(message.timestamp);
		const duration = count(message.durationMs);
		await report({
			event: "reply",
			time: started && duration ? started + duration : Date.now(),
			baseUrl,
			provider: message.provider,
			model: message.model,
			promptTokens: count(usage.input) + cached + count(usage.cacheWrite),
			cachedTokens: cached,
			outputTokens: count(usage.output),
			durationMs: duration || undefined,
			ttftMs: started && first && first > started ? first - started : undefined,
			stop: message.stopReason,
			error: message.errorMessage ? String(message.errorMessage).slice(0, 200) : undefined,
			...common(ctx),
		});
	});

	// Around the requests (format 2). Every handler only notes the time and never waits for the report.

	// A run starts on your prompt: a task begins, unless one is already open (a retry or a queued message).
	pi.on("agent_start", (_event: any, ctx: any) => {
		const session = sessionOf(ctx);
		if (openTasks.has(session)) return;
		openTasks.set(session, undefined);
		void report({ event: "task_start", time: Date.now(), ...common(ctx) });
	});

	// Pi won't continue by itself any more: the task is over.
	pi.on("agent_settled", (event: any, ctx: any) => {
		const session = sessionOf(ctx);
		if (!openTasks.has(session)) return;
		const stop = openTasks.get(session);
		openTasks.delete(session);
		const aborted = event?.aborted === true || stop === "aborted";
		void report({
			event: "task_end",
			time: Date.now(),
			stop: aborted ? "aborted" : stop,
			ok: !aborted && stop !== "error",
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
			...common(ctx),
		});
	});

	pi.on("session_compact", (event: any, ctx: any) => {
		void report({
			event: "compaction",
			time: Date.now(),
			stop: event?.reason,
			tokensBefore: count(event?.compactionEntry?.tokensBefore) || undefined,
			...common(ctx),
		});
	});
}
