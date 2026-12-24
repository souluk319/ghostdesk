// A second, independently owned Iris instance. Never connect to a personal profile.
import { browser, executable } from "../plugins/ghostdesk/browser.mjs";
import { createServer } from "node:http";
import { createConnection } from "node:net";
import { once } from "node:events";
import { spawn } from "node:child_process";
import { setTimeout as sleep } from "node:timers/promises";
import { createInterface } from "node:readline";
import {
	mkdtempSync,
	mkdirSync,
	readdirSync,
	symlinkSync,
	writeFileSync,
	rmSync,
	existsSync,
} from "node:fs";
import { join, resolve } from "node:path";
import assert from "node:assert/strict";
const home = mkdtempSync("/tmp/ghostdesk-login-");
const api = createServer((req, res) => {
	if (req.url === "/signin") {
		res.writeHead(302, {
			"Set-Cookie": "demo=auth; HttpOnly; SameSite=Strict; Path=/",
			Location: "/account",
		});
		return res.end();
	}
	res.setHeader("Content-Type", "text/html; charset=utf-8");
	res.end(
		req.headers.cookie === "demo=auth"
			? '<title>Same</title><button onclick="this.textContent=12345">Check</button><div style="height:2500px">회원 전용 9876</div>'
			: "Guest",
	);
});
api.listen(0, "127.0.0.1");
await once(api, "listening");
const site = "http://127.0.0.1:" + api.address().port;
process.env.TMPDIR = home;
const owner = browser("iris");
let server;
try {
	const first = (await owner.start()).tabs[0].id;
	await owner.execute("navigate", { url: site + "/signin" });
	const profile = join(
		home,
		readdirSync(home).find((n) => n.startsWith("ghostdesk-browser-")),
	);
	const path = join(profile, "iris-agent.sock");
	for (let n = 0; n < 50 && !existsSync(path); n++) await sleep(100);
	assert(existsSync(path));
	const client = createConnection(path);
	const input = createInterface({ input: client })[Symbol.asyncIterator]();
	client.write(JSON.stringify({ id: 1, method: "tabs", params: {} }) + "\n");
	const { result } = JSON.parse((await input.next()).value);
	client.destroy();
	const { tab, url } = result.find((t) => t.url === site + "/account");
	await owner.execute("new_tab", { url: site + "/other" });
	mkdirSync(join(home, "Applications"));
	symlinkSync(
		resolve(executable("iris"), "../../.."),
		join(home, "Applications/Iris Lens.app"),
	);
	const folder = join(home, ".config/ghostdesk");
	mkdirSync(folder, { recursive: true });
	const authorize = (grant) =>
		writeFileSync(
			join(folder, "config.json"),
			JSON.stringify({ irisSession: grant }),
		);
	server = spawn(
		process.execPath,
		[process.env.GHOSTDESK_SERVER || "plugins/ghostdesk/server.mjs"],
		{
			env: { ...process.env, HOME: home, IRIS_PROFILE_DIR: profile },
			stdio: ["pipe", "pipe", "inherit"],
		},
	);
	const lines = createInterface({ input: server.stdout })[
		Symbol.asyncIterator
	]();
	let seq = 0;
	async function call(name, args = {}, reject = false) {
		server.stdin.write(
			JSON.stringify({
				jsonrpc: "2.0",
				id: ++seq,
				method: "tools/call",
				params: { name, arguments: args },
			}) + "\n",
		);
		const { result } = JSON.parse((await lines.next()).value),
			msg = result.content[0].text;
		console.log(name, msg.slice(0, 165));
		assert.equal(!!result.isError, reject, msg);
		if (!reject) return JSON.parse(msg);
	}
	const target = { target: "iris_session" };
	await call("start", target, true);
	authorize({ tab, url: site + "/other" });
	await call("start", target, true);
	authorize({ tab, url });
	await call("start", target);
	assert.match((await call("iris_read")).text, /9876/);
	await call("iris_click", { ref: 1 }, true);
	await call("stop");
	authorize({ tab, url, allowClick: true });
	await call("start", target);
	await call("iris_click", { ref: 1 }, true);
	await call("iris_read");
	assert.match((await call("iris_click", { ref: 1 })).text, /12345/);
	await call("scroll", { x: 100, y: 150, delta: 300 }, true);
	await call("stop");
	await owner.execute("select_tab", { id: first });
	await call("start", target);
	await call("iris_read");
	const scrolled = await call("scroll", { x: 100, y: 150, delta: 300 });
	assert.ok(parseInt(scrolled.scroll) > 0);
	await owner.execute("navigate", { url });
	await call("iris_read", {}, true);
	await call("stop");
	assert.equal((await owner.execute("tabs")).tabs.length, 2);
} finally {
	server?.stdin.end();
	await owner.stop();
	api.close();
	api.closeAllConnections();
	rmSync(home, { recursive: true, force: true, maxRetries: 3 });
}
