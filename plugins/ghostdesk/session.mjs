// Connect to the installed Iris MCP in native-plugin mode. No profile cloning,
// cookie export, remote debugging port or arbitrary JavaScript interface.
import { spawn } from "node:child_process";
import { existsSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { basename, join, dirname } from "node:path";
import { createInterface } from "node:readline";
import { once } from "node:events";
import { setTimeout as sleep } from "node:timers/promises";

export function linkedIris(executable, config) {
	const grant = config()?.irisSession;
	const tab = grant?.tab;
	if (!Number.isSafeInteger(tab) || tab <= 0 || !grant?.url)
		throw Error(
			"Set irisSession.tab and irisSession.url yourself to authorize one Iris document",
		);
	const url = new URL(grant.url);
	if (
		!["https:", "http:"].includes(url.protocol) ||
		url.password ||
		url.username
	)
		throw Error("An HTTP(S) URL without credentials is required");
	if (!executable) throw Error("Install Iris first");
	const server = join(dirname(executable), "../Resources/mcp/server.mjs");
	const profile =
		process.env.IRIS_PROFILE_DIR ||
		join(
			homedir(),
			"Library/Application Support",
			basename(executable) === "Lensbow" ? "Lensbow" : "Iris Lens Standalone",
		);
	const socket = join(profile, "iris-agent.sock");
	if (
		!existsSync(server) ||
		!existsSync(socket) ||
		!statSync(socket).isSocket()
	)
		throw Error("Open Iris with its agent bridge first");
	const proc = spawn(process.execPath, [server], {
		env: {
			...process.env,
			IRIS_PROFILE_DIR: profile,
			IRIS_NATIVE_PLUGIN: "1",
			IRIS_APP: "/dev/null/ghostdesk-no-autostart",
		},
		stdio: ["pipe", "pipe", "ignore"],
	});
	const lines = createInterface({ input: proc.stdout })[Symbol.asyncIterator]();
	let id = 0,
		closed = false,
		seen = false,
		refs = new Set();
	function release() {
		if (closed) return;
		closed = true;
		proc.stdin.end();
		if (proc.exitCode === null && !proc.signalCode) proc.kill();
	}
	proc.on("error", release);
	proc.stdin.on("error", release);
	async function rpc(method, params) {
		if (closed) throw Error("Session ended. Stop and reconnect explicitly.");
		const timer = setTimeout(release, 20000);
		try {
			proc.stdin.write(
				JSON.stringify({ jsonrpc: "2.0", id: ++id, method, params }) + "\n",
			);
			while (true) {
				const line = await lines.next();
				if (line.done) throw Error("Iris connection ended");
				const msg = JSON.parse(line.value);
				if (msg.id !== id) continue;
				if (msg.error || msg.result?.isError)
					throw Error(
						"Iris refused the operation. Check the original tab before retrying.",
					);
				return msg.result;
			}
		} finally {
			clearTimeout(timer);
		}
	}
	const tool = async (name, args) =>
		JSON.parse(
			(await rpc("tools/call", { name, arguments: args })).content[0].text,
		);
	async function verify() {
		const current = config()?.irisSession;
		if (
			current?.tab !== tab ||
			current.url !== grant.url ||
			current.allowClick !== grant.allowClick
		)
			throw Error("Iris authorization changed");
		const t = (await tool("tabs", {})).find((t) => t.tab === tab);
		if (!t || t.url !== url.href)
			throw Error("Approved Iris tab closed or changed address");
		return t;
	}
	const state = {
		target: "iris_session",
		tab,
		origin: url.origin,
		allowClick: grant.allowClick === true,
	};
	async function start() {
		await rpc("initialize", {
			protocolVersion: "2025-06-18",
			clientInfo: { name: "ghostdesk", version: "0.5.2" },
			capabilities: {},
		});
		proc.stdin.write(
			'{"jsonrpc":"2.0","method":"notifications/initialized"}\n',
		);
		await verify();
		return state;
	}
	async function execute(op, args) {
		if (!["status", "iris_read", "iris_click", "scroll"].includes(op))
			throw Error(
				"Use iris_read on the authorized tab. No navigation, credentials or screen capture.",
			);
		if (op === "iris_click" && (!state.allowClick || !refs.has(args.ref)))
			throw Error(
				"Click requires explicit configuration and a current reference",
			);
		if (op === "scroll" && !seen) throw Error("Read the approved tab first");
		try {
			const t = await verify();
			if (op === "scroll" && !t.active)
				throw Error(
					"Iris cannot scroll an inactive tab. No tab was activated.",
				);
			if (op === "status") return state;
			// After the first read, omitting tab on read preserves Iris's document and identity binding.
			const page =
				op === "iris_read"
					? await tool(
							"read",
							seen ? { maxText: 6000 } : { tab, maxText: 6000 },
						)
					: await tool(
							"act",
							op === "iris_click"
								? { tab, op: "click", ref: args.ref }
								: { tab, op: "scroll", value: args.delta < 0 ? "up" : "down" },
						);
			await verify();
			if (page.tab !== tab || page.url !== url.href)
				throw Error("Unexpected Iris page");
			seen = true;
			const controls = page.actable ?? [];
			refs = new Set(
				controls.flatMap((line) => {
					const m = /^\[(\d+)\]/.exec(line);
					return m ? [Number(m[1])] : [];
				}),
			);
			return {
				...state,
				title: page.title,
				text: page.text,
				controls,
				scroll: page.scroll,
			};
		} catch (error) {
			release();
			throw error;
		}
	}
	async function stop() {
		release();
		if (proc.exitCode === null && !proc.signalCode)
			await Promise.race([once(proc, "exit"), sleep(1200)]);
		return {
			stopped: proc.exitCode !== null || !!proc.signalCode,
			browserKept: true,
		};
	}
	return { start, execute, release, stop };
}
