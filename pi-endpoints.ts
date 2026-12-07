// A pi extension that adds the models of OpenAI-compatible endpoints listed
// in ~/.pi/agent/endpoints and /run/cyac-pi/endpoints, usually cyac services
// such as a cyac-inject proxy that adds the real API key on its way out.
// Each line is
//
//	[name] <base URL> [key=<api key>] [models=<pattern>,...]
//
// where <base>/models lists the models and <base>/chat/completions serves
// them. The name becomes the provider in /model and defaults to the first
// label of the URL's host (nanogpt for http://nanogpt.cyac.internal). The key
// takes pi's syntax ($VAR, !command) and defaults to a placeholder, since pi
// hides models it has no key for. Fields can't contain spaces. # starts a
// comment.
//
// An endpoint whose name or URL contains a provider ID from
// ~/.pi/agent/endpoint-presets.json (models.json's format) gets that
// provider's compat and only its models, in its order and with its metadata,
// as far as the endpoint lists them. That is for services such as NanoGPT
// and OpenRouter, which list hundreds. models= keeps only the IDs that match
// one of its patterns (* matches anything), preset or not. Whatever a preset
// doesn't say comes from what the endpoint reports, else from pi's own
// catalog when the ID matches a model it knows, else from defaults.
//
// A preset's "subscription" names, relative to the base URL, a list of the
// models a subscription covers ("models", tagged [sub] in /model) and the
// subscription's usage ("usage", shown by /usage), in NanoGPT's shapes.
//
// Every endpoint is asked once at startup. One that doesn't answer (DNS or
// its gateway may not be up yet when a box boots) is asked again in the
// background, backing off to once a minute, until it does. /endpoints asks
// them all again now. Edit the files, then /reload.
//
// /run/cyac-pi/endpoints is the list the cyac host gives the box (its
// credential endpoints, copied there by cyac-endpoints.service). Its lines
// win over the home's lines of the same name. The extension checks it every
// few seconds and adds, changes and drops its endpoints as it changes, since
// the host may write it only after pi has started.
import { exec } from "node:child_process";
import { promisify } from "node:util";
import { readFileSync, unwatchFile, watchFile } from "node:fs";
import { join } from "node:path";
import { getAgentDir, type ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { getBuiltinModels, getBuiltinProviders } from "@earendil-works/pi-ai/providers/all";

const LIST = join(getAgentDir(), "endpoints");
const HOST_LIST = "/run/cyac-pi/endpoints";
const PRESETS = join(getAgentDir(), "endpoint-presets.json");
const TIMEOUT_MS = 3000;

type Def = Record<string, any> & { id: string };
type Preset = { name?: string; compat?: object; models?: Def[]; subscription?: { models?: string; usage?: string } };
type Endpoint = { name: string; label?: string; baseUrl: string; apiKey: string; keep?: RegExp; preset?: Preset; catalog?: string };

function read(path: string): string | undefined {
	try {
		return readFileSync(path, "utf8");
	} catch {
		return undefined;
	}
}

// glob turns patterns such as openai/gpt-5* into one anchored,
// case-insensitive expression.
function glob(patterns: string[]): RegExp {
	const escaped = patterns.map((p) => p.split("*").map((s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")).join(".*"));
	return new RegExp(`^(?:${escaped.join("|")})$`, "i");
}

// parse reads the endpoints of a list, which warnings call file, leaving
// out those named in taken.
export function parse(text: string, presets: Record<string, Preset> = {}, file = LIST, taken = new Set<string>()): Endpoint[] {
	const out: Endpoint[] = [];
	for (const [n, raw] of text.split("\n").entries()) {
		const fields = raw.replace(/#.*/, "").trim().split(/\s+/).filter(Boolean);
		if (fields.length === 0) continue;
		// The line may hold a key, so warnings name it by number only.
		const skip = (why: string) => console.warn(`[pi-endpoints] ${file}:${n + 1}: skipped: ${why}`);
		const at = fields.findIndex((f) => /^https?:\/\//.test(f));
		const opts = new Map(fields.slice(at + 1).map((f) => [f.slice(0, f.indexOf("=")), f.slice(f.indexOf("=") + 1)]));
		if (at < 0 || at > 1 || [...opts.keys()].some((k) => k !== "key" && k !== "models")) {
			skip("want [name] <url> [key=...] [models=...]");
			continue;
		}
		const baseUrl = fields[at].replace(/\/+$/, "");
		let host: string;
		try {
			host = new URL(baseUrl).hostname;
		} catch {
			skip("not a URL");
			continue;
		}
		const name = at === 1 ? fields[0] : host.split(".")[0];
		if (taken.has(name)) continue;
		// pi would send a built-in provider's stored key (auth.json) to this
		// URL instead of ours, and the line would replace that provider.
		if ((getBuiltinProviders() as string[]).includes(name)) {
			skip(`${name} is one of pi's own providers; give the endpoint a name of its own`);
			continue;
		}
		if (out.some((e) => e.name === name)) {
			skip(`a second endpoint named ${name}; give it a name of its own`);
			continue;
		}
		const models = opts.get("models")?.split(",").filter(Boolean);
		const id = Object.keys(presets).find((p) => `${name} ${baseUrl}`.toLowerCase().includes(p.toLowerCase()));
		out.push({
			name,
			label: id && presets[id].name,
			baseUrl,
			apiKey: opts.get("key") || "none",
			keep: models?.length ? glob(models) : undefined,
			preset: id ? presets[id] : undefined,
			catalog: id,
		});
	}
	return out;
}

// load reads both lists, the host's first, so its lines win.
export function load(own: string, host: string, presets: Record<string, Preset> = {}): Endpoint[] {
	const fromHost = parse(host, presets, HOST_LIST);
	return [...fromHost, ...parse(own, presets, LIST, new Set(fromHost.map((e) => e.name)))];
}

// same tells whether two endpoints of the same name are asked the same way.
function same(a: Endpoint, b: Endpoint): boolean {
	return a.baseUrl === b.baseUrl && a.apiKey === b.apiKey && a.keep?.source === b.keep?.source && a.catalog === b.catalog;
}

// What pi's own catalog says about a model ID: first that of the built-in
// provider the preset is named after, then any provider's, matched exactly or
// by the part after the last slash. Another provider's prices and request
// quirks don't apply, so those come only from the same provider.
let everyone: Map<string, any>;
function known(id: string, provider?: string): Partial<Def> {
	const same = (getBuiltinProviders() as string[]).includes(provider ?? "")
		? getBuiltinModels(provider as any).find((m) => m.id === id)
		: undefined;
	if (same) {
		const { reasoning, thinkingLevelMap, input, inputLimits, contextWindow, maxTokens, cost } = same;
		return { reasoning, thinkingLevelMap, input, inputLimits, contextWindow, maxTokens, cost, ...(same.api === "openai-completions" && { compat: same.compat }) };
	}
	if (!everyone) {
		everyone = new Map();
		for (const p of getBuiltinProviders()) {
			for (const m of getBuiltinModels(p)) {
				if (m.type !== "chat") continue;
				for (const key of [m.id, m.id.split("/").pop()!]) if (!everyone.has(key)) everyone.set(key, m);
			}
		}
	}
	const m = everyone.get(id) ?? everyone.get(id.split("/").pop()!);
	return m ? { reasoning: m.reasoning, input: m.input, contextWindow: m.contextWindow, maxTokens: m.maxTokens } : {};
}

// secret resolves a key the way pi does, for our own requests: !command
// from its output (within the request timeout), else $NAME and ${NAME}
// from the environment, with $$ for a literal $.
async function secret(key: string): Promise<string> {
	if (key.startsWith("!")) return (await promisify(exec)(key.slice(1), { timeout: TIMEOUT_MS })).stdout.trim();
	return key.replace(/\$\$|\$\{(\w+)\}|\$(\w+)/g, (m, a, b) => (m === "$$" ? "$" : (process.env[a ?? b] ?? "")));
}

type Listed = {
	id: string;
	name?: string;
	context_length?: number;
	context_window?: number;
	max_tokens?: number;
	max_output_tokens?: number;
	capabilities?: { reasoning?: boolean; vision?: boolean };
};

async function get(e: Endpoint, path: string, signal?: AbortSignal): Promise<any> {
	const url = new URL(path, `${e.baseUrl}/`).href;
	const timeout = AbortSignal.timeout(TIMEOUT_MS);
	const res = await fetch(url, {
		headers: e.apiKey === "none" ? {} : { Authorization: `Bearer ${await secret(e.apiKey)}` },
		signal: signal ? AbortSignal.any([signal, timeout]) : timeout,
	});
	if (!res.ok) throw new Error(`${url}: HTTP ${res.status}`);
	return res.json();
}

async function ids(e: Endpoint, path: string): Promise<Map<string, Listed>> {
	const { data } = (await get(e, path)) as { data?: Listed[] };
	if (!Array.isArray(data)) throw new Error(`${path}: no data list`);
	return new Map(data.filter((m) => typeof m?.id === "string").map((m) => [m.id, m]));
}

async function probe(e: Endpoint) {
	const listed = await ids(e, "models");
	const sub = e.preset?.subscription?.models;
	const covered = sub
		? await ids(e, sub).catch((err) => {
				console.warn(`[pi-endpoints] ${e.name}: no subscription tags: ${why(err)}`);
				return new Map();
			})
		: new Map();
	const wanted = e.preset?.models ?? [...listed.keys()].map((id) => ({ id }));
	return wanted
		.filter((d) => listed.has(d.id) && (!e.keep || e.keep.test(d.id)))
		.map((d) => {
			const m = listed.get(d.id)!;
			const k = known(d.id, e.catalog);
			// What the endpoint reports, leaving out what it doesn't.
			const reported = Object.fromEntries(
				Object.entries({
					reasoning: m.capabilities?.reasoning,
					input: m.capabilities?.vision === undefined ? undefined : m.capabilities.vision ? ["text", "image"] : ["text"],
					contextWindow: m.context_length ?? m.context_window,
					maxTokens: m.max_output_tokens ?? m.max_tokens,
				}).filter(([, v]) => v !== undefined),
			);
			const def = {
				name: m.name ?? d.id,
				reasoning: false,
				input: ["text" as const],
				cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
				contextWindow: 128000,
				maxTokens: 16384,
				...k,
				...reported,
				...d,
				compat: { ...k.compat, ...e.preset?.compat, ...d.compat },
			};
			return covered.has(d.id) ? { ...def, name: `${def.name} [sub]` } : def;
		});
}

// usage formats one counter of NanoGPT's subscription usage.
function usage(label: string, c?: { used?: number; remaining?: number; percentUsed?: number; resetAt?: number } | null) {
	if (!c || c.used == null) return `${label} unknown`;
	const pct = Math.round((c.percentUsed ?? 0) * 100);
	const reset = c.resetAt ? `, resets ${new Date(c.resetAt).toLocaleString()}` : "";
	return `${label} ${pct}% (${c.used.toLocaleString()} used, ${(c.remaining ?? 0).toLocaleString()} left${reset})`;
}

// why says why a request failed: fetch only says "fetch failed" and keeps
// the reason (ENOTFOUND, ECONNREFUSED, ...) in its cause.
function why(err: unknown): string {
	const e = err as Error & { cause?: { code?: string; message?: string } };
	return e.cause?.code ?? e.cause?.message ?? e.message;
}

export default async function (pi: ExtensionAPI) {
	let presets: Record<string, Preset> = {};
	try {
		presets = JSON.parse(read(PRESETS) ?? "{}").providers ?? {};
	} catch (err) {
		console.warn(`[pi-endpoints] ${PRESETS}: ${(err as Error).message}`);
	}
	let hostText = read(HOST_LIST) ?? "";
	let endpoints = load(read(LIST) ?? "", hostText, presets);

	const register = (e: Endpoint, models: Awaited<ReturnType<typeof probe>>) =>
		pi.registerProvider(e.name, {
			name: e.label ?? e.name,
			baseUrl: e.baseUrl,
			apiKey: e.apiKey,
			api: "openai-completions",
			models,
		});
	// ask probes e and registers what it lists; false if it didn't answer.
	const ask = async (e: Endpoint, quiet = false, current = () => true) => {
		try {
			const models = await probe(e);
			if (!current()) return false;
			register(e, models);
			return true;
		} catch (err) {
			if (!quiet) console.warn(`[pi-endpoints] ${e.name}: ${why(err)}; retrying`);
			return false;
		}
	};

	const pending = new Set<Endpoint>();
	await Promise.all(
		endpoints.map(async (e) => {
			if (!(await ask(e))) {
				register(e, []);
				pending.add(e);
			}
		}),
	);

	// Retry what didn't answer, from the session (not the factory, which
	// also runs for --list-models), backing off from 2s to once a minute.
	const timers = new Set<NodeJS.Timeout>();
	// generation changes at every shutdown, so a retry that was waiting on
	// an answer then stops instead of rescheduling; the next session_start
	// picks up what is still pending.
	let generation = 0;
	let notify = (_msg: string) => {};
	const chase = (e: Endpoint) => {
		const mine = generation;
		let wait = 2000;
		const retry = () => {
			const t = setTimeout(async () => {
				timers.delete(t);
				if (!pending.has(e) || generation !== mine) return;
				const answered = await ask(e, true, () => generation === mine && pending.has(e));
				if (generation !== mine || !pending.has(e)) return;
				if (answered) {
					pending.delete(e);
					notify(`${e.name} answered; its models are in /model`);
				} else {
					wait = Math.min(wait * 2, 60_000);
					retry();
				}
			}, wait);
			t.unref();
			timers.add(t);
		};
		retry();
	};

	// changed takes up a new host list: it drops the endpoints that are
	// gone, and asks those that are new or changed.
	const changed = async () => {
		const text = read(HOST_LIST) ?? "";
		if (text === hostText) return;
		hostText = text;
		const mine = generation;
		const next = load(read(LIST) ?? "", text, presets).map((n) => endpoints.find((e) => e.name === n.name && same(e, n)) ?? n);
		for (const e of endpoints) {
			if (next.includes(e)) continue;
			pending.delete(e);
			if (!next.some((n) => n.name === e.name)) pi.unregisterProvider(e.name);
		}
		const fresh = next.filter((n) => !endpoints.includes(n));
		endpoints = next;
		await Promise.all(
			fresh.map(async (e) => {
				const current = () => generation === mine && endpoints.includes(e);
				if (await ask(e, false, current)) return notify(`the cyac host's list changed; ${e.name}'s models are in /model`);
				if (!current()) return;
				register(e, []);
				pending.add(e);
				chase(e);
			}),
		);
	};
	const check = () => void changed();

	pi.on("session_start", async (_event, ctx) => {
		notify = (msg) => {
			try {
				if (ctx.hasUI) ctx.ui.notify(msg, "info");
			} catch {
				// the session this ctx belonged to has been replaced
			}
		};
		for (const e of pending) chase(e);
		unwatchFile(HOST_LIST, check);
		watchFile(HOST_LIST, { interval: 5000, persistent: false }, check);
	});
	pi.on("session_shutdown", async () => {
		generation++;
		unwatchFile(HOST_LIST, check);
		for (const t of timers) clearTimeout(t);
		timers.clear();
	});

	pi.registerCommand("endpoints", {
		description: "Ask every endpoint in ~/.pi/agent/endpoints and the cyac host's list for its models again",
		handler: async (_args, ctx) => {
			const lines = await Promise.all(
				endpoints.map(async (e) => {
					try {
						const models = await probe(e);
						register(e, models);
						pending.delete(e);
						return `${e.name}: ${models.length} models`;
					} catch (err) {
						return `${e.name}: ${why(err)}`;
					}
				}),
			);
			ctx.ui.notify(lines.join("\n") || `no endpoints in ${LIST} or ${HOST_LIST}`, "info");
		},
	});

	pi.registerCommand("usage", {
		description: "Show subscription usage of the endpoints that have it",
		handler: async (_args, ctx) => {
			const withUsage = endpoints.filter((e) => e.preset?.subscription?.usage);
			const lines = await Promise.all(
				withUsage.map(async (e) => {
					try {
						const u = await get(e, e.preset!.subscription!.usage!);
						return [
							`${e.name}: ${u.state ?? (u.active ? "active" : "inactive")}`,
							usage("  daily input", u.dailyInputTokens),
							usage("  weekly input", u.weeklyInputTokens),
							...(u.routing?.recommendedMode ? [`  routing: ${u.routing.recommendedMode}`] : []),
						].join("\n");
					} catch (err) {
						return `${e.name}: ${why(err)}`;
					}
				}),
			);
			ctx.ui.notify(lines.join("\n") || "no endpoint has subscription usage", "info");
		},
	});
}
