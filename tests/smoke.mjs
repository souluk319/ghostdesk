import { spawn } from "node:child_process";
import { createInterface } from "node:readline";
import assert from "node:assert/strict";
import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { setTimeout as sleep } from "node:timers/promises";
import { desktopBlockers } from "../plugins/ghostdesk/engine.mjs";
const p = spawn(
	process.execPath,
	[process.env.GHOSTDESK_SERVER || "plugins/ghostdesk/server.mjs"],
	{ stdio: ["pipe", "pipe", "inherit"] },
);
const lines = createInterface({ input: p.stdout })[Symbol.asyncIterator]();
let id = 0;
async function rpc(method, params = {}) {
	p.stdin.write(
		JSON.stringify({ jsonrpc: "2.0", id: ++id, method, params }) + "\n",
	);
	const { value } = await lines.next();
	const r = JSON.parse(value);
	assert.equal(r.id, id);
	return r.result;
}
async function call(name, args = {}, fail = false) {
	const r = await rpc("tools/call", { name, arguments: args });
	const msg = r.content[0].text;
	console.log(name, msg.slice(0, 180));
	assert.equal(!!r.isError, fail, msg);
	if (fail) {
		assert.match(msg, /[.!?] Do not fall back to real mouse or keyboard control\.$/);
		return;
	}
	if (name === "snapshot") {
		const img = Buffer.from(r.content[1].data, "base64");
		assert.equal(img.toString("ascii", 1, 4), "PNG");
		if (process.env.GHOSTDESK_SHOTS)
			writeFileSync(join(process.env.GHOSTDESK_SHOTS, id + ".png"), img);
	}
	return JSON.parse(msg);
}
try {
	const init = await rpc("initialize", {
		protocolVersion: "2025-06-18",
		clientInfo: { name: "test", version: "1" },
		capabilities: {},
	});
	assert.equal(init.serverInfo.name, "ghostdesk");
	assert.match(init.instructions, /never moves the user's real pointer/);
	const ready = {
		accessibility: true,
		capture: true,
		post: true,
		displayAPI: true,
		windowCoordinates: true,
		screens: 1,
	};
	assert.deepEqual(desktopBlockers(ready), []);
	assert.deepEqual(desktopBlockers({ ...ready, screens: 2 }), [
		"Desktop targets need exactly one active display. Found 2",
	]);
	assert.equal(desktopBlockers({ screens: 1 }).length, 5);
	assert.equal((await rpc("tools/list")).tools.length, 24);
	await call("start", { target: "shell" }, true);
	await call("drag", { x: 2 }, true);
	await call("status", { pid: 1 }, true);
	await call("snapshot", {}, true);
	const target = process.argv[2];
	if (target) {
		assert.equal((await call("doctor")).screens, 1);
		await call("start", { target });
		await call("start", { target }, true);
		await call("click", { x: 9000, y: 34 }, true);
		await call("snapshot");
		if (target === "textedit") {
			await call("drag", { x: 11, y: 40, toX: 143, toY: 40, command: true });
			assert.ok((await call("status")).selectionLengths.some((n) => n > 0));
		} else if (target === "native") {
			await call("press", { label: "7" });
			await call("press", { label: "8" });
		} else if (process.env.GHOSTDESK_FIXTURES) {
			await call("drop", { x: 500, y: 185, file: "../test.mp4" }, true);
			await call("drop", { x: 500, y: 185, file: "demo.mp4" });
			await sleep(2300);
			if (process.env.GHOSTDESK_FULL === "1") {
				await call("click", { x: 34, y: 320 });
				await call("click", { x: 360, y: 430 });
				await call("snapshot");
				await call("click", { x: 1050, y: 290 });
				await call("type", { text: " GhostDesk 789" });
				await call("snapshot");
				await call("scroll", { x: 1050, y: 289, delta: 320 });
				await call("snapshot");
				await call("scroll", { x: 1050, y: 289, delta: -350 });
				await call("drag", { x: 638, y: 179, toX: 569, toY: 146 });
				await call("snapshot");
				await call("click", { x: 1031, y: 204 });
				await call("choose", { x: 1070, y: 259, file: "jade.png" });
			}
		}
		await call("snapshot");
		assert.ok((await call("stop")).stopped);
		await sleep(500);
		assert.equal((await call("doctor")).screens, 1);
	}
} finally {
	p.stdin.end();
}
