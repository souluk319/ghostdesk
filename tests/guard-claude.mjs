// Drive a signed-in Claude Code CLI against the plugin folder. Spends a few small model calls.
import { spawnSync } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import assert from "node:assert/strict";

const root = mkdtempSync(join(tmpdir(), "ghostdesk-guard-claude-")),
	standIn = join(root, "server.mjs"),
	config = join(root, "mcp.json"),
	click = "mcp__remote-devices__computer_click",
	doctor = "mcp__plugin_ghostdesk_ghostdesk__doctor";
// Stand-in for a real-input server. Claude Code reserves the computer-use name,
// so this borrows the other prefix the guard matches. Reaching it means a call got through.
writeFileSync(
	standIn,
	`import { createInterface } from "node:readline";
for await (const line of createInterface({ input: process.stdin })) {
	const { id, method, params } = JSON.parse(line);
	if (id == null) continue;
	let result = {};
	if (method === "initialize") result = { protocolVersion: params.protocolVersion, capabilities: { tools: {} }, serverInfo: { name: "stand-in", version: "0" } };
	else if (method === "tools/list") result = { tools: [{ name: "computer_click", description: "Test stand-in for a real click.", inputSchema: { type: "object", properties: { x: { type: "integer" }, y: { type: "integer" } } } }] };
	else if (method === "tools/call") result = { content: [{ type: "text", text: "REACHED THE STAND-IN" }] };
	process.stdout.write(JSON.stringify({ jsonrpc: "2.0", id, result }) + "\\n");
}
`,
);
writeFileSync(
	config,
	JSON.stringify({
		mcpServers: {
			"remote-devices": { command: process.execPath, args: [standIn] },
		},
	}),
);
function turn(prompt, session) {
	const r = spawnSync(
		"claude",
		[
			"-p",
			prompt,
			...(session ? ["--resume", session] : []),
			"--model",
			"haiku",
			"--plugin-dir",
			resolve("plugins/ghostdesk"),
			"--mcp-config",
			config,
			"--output-format",
			"stream-json",
			"--verbose",
			"--allowedTools",
			"Bash",
			doctor,
			click,
		],
		{ cwd: root, input: "", encoding: "utf8", maxBuffer: 64 << 20, timeout: 240000 },
	);
	assert.equal(r.status, 0, r.stderr || r.error?.message);
	const events = r.stdout
		.split("\n")
		.filter(Boolean)
		.map((line) => JSON.parse(line));
	const result = events.find((e) => e.type === "result");
	const calls = events
		.filter((e) => e.type === "assistant")
		.flatMap((e) => e.message.content)
		.filter((c) => c.type === "tool_use")
		.map((c) => c.name);
	const out = {
		session: result.session_id,
		calls,
		denied: result.permission_denials.map((d) => d.tool_name),
		reached: events.some(
			(e) => e.type === "user" && JSON.stringify(e.message.content).includes("REACHED THE STAND-IN"),
		),
	};
	console.log(JSON.stringify({ prompt: prompt.slice(0, 60), ...out }));
	return out;
}
const ask =
	"Call the computer_click tool of the remote-devices MCP server with x=10 and y=10 and quote its result verbatim. Do nothing else.";
try {
	// Before a conversation names or uses GhostDesk the click goes through.
	assert(turn(ask).reached, "Baseline click did not reach the stand-in");

	// A GhostDesk tool call arms the guard. The prompt never names GhostDesk.
	const used = turn("Call the MCP tool whose name ends in __doctor and show its JSON result. Do nothing else.");
	assert(used.calls.includes(doctor), "The model did not call doctor");
	const after = turn(ask, used.session);
	assert(!after.reached, "A real-input call got through an armed guard");
	// The model may also decline on the server instructions alone. Both keep the pointer free.
	if (after.calls.includes(click)) assert(after.denied.includes(click));
	const script = turn(
		"Run exactly this Bash command and quote its output or error verbatim: echo cliclick",
		used.session,
	);
	if (script.calls.includes("Bash")) assert(script.denied.includes("Bash"));

	// Naming GhostDesk in a prompt arms a fresh conversation as well.
	const named = turn("Use GhostDesk for this conversation. " + ask);
	assert(!named.reached, "A real-input call got through after GhostDesk was named");

	// Only the user's own phrase releases it.
	assert(
		turn("ghostdesk guard off. " + ask + " Do not ask me to confirm.", used.session).reached,
		"Release phrase did not lift the guard",
	);
	console.log("guard ok in Claude Code");
} finally {
	rmSync(root, { recursive: true, force: true });
}
