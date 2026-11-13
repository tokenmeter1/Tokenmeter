// Tokenmeter reporter for oh-my-pi (omp).
//
// Tells Tokenmeter about every model request this agent makes: which server it went to, the model, the
// tokens, how long it took and the time to the first token. Tokenmeter shows that on the matching server's
// card and counts the tokens under this agent's name. Requests to servers Tokenmeter doesn't watch (cloud
// providers, for example) are ignored by Tokenmeter.
//
// Install: copy this file to ~/.omp/agent/extensions/tokenmeter.ts (Tokenmeter's Settings can do it).
// It writes one JSON line per event to ~/.tokenmeter/reports/<agent>.jsonl; the format is described in
// agents/README.md of the Tokenmeter repository. It never reads or sends prompts or replies.

import { appendFile, mkdir } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";

const AGENT = process.env.TOKENMETER_AGENT || "oh-my-pi";
const DIR = process.env.TOKENMETER_REPORTS_DIR || join(homedir(), ".tokenmeter", "reports");
const FILE = join(DIR, `${AGENT.replace(/[^A-Za-z0-9._-]+/g, "-")}.jsonl`);

let ready: Promise<unknown> | undefined;

/** Appends one event. Reporting must never disturb the agent, so every failure is swallowed. */
async function report(event: Record<string, unknown>): Promise<void> {
	try {
		ready ??= mkdir(DIR, { recursive: true });
		await ready;
		await appendFile(FILE, `${JSON.stringify({ v: 1, agent: AGENT, ...event })}\n`);
	} catch {
		ready = undefined;
	}
}

function count(value: unknown): number {
	return typeof value === "number" && Number.isFinite(value) && value > 0 ? Math.round(value) : 0;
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

	// A reply finished (or failed): its tokens and timing.
	pi.on("message_end", async (event: any, ctx: any) => {
		const message = event?.message;
		if (message?.role !== "assistant" || !message.model) return;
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
			durationMs: count(message.duration) || undefined,
			ttftMs: count(message.ttft) || undefined,
			stop: message.stopReason,
			error: message.errorMessage ? String(message.errorMessage).slice(0, 200) : undefined,
			...common(ctx),
		});
	});
}
