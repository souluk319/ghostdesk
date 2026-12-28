// Builds two small programs, then drives a native app only through the MCP
// server. The app logs what it received. Uses a temporary HOME, so your own
// GhostDesk config is not read.
import { execFileSync, spawn } from "node:child_process";
import { createInterface } from "node:readline";
import assert from "node:assert/strict";
import {
	mkdirSync,
	mkdtempSync,
	readFileSync,
	realpathSync,
	rmSync,
	writeFileSync,
} from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { setTimeout as sleep } from "node:timers/promises";

const root = realpathSync(mkdtempSync(join(tmpdir(), "ghostdesk-test-")));
const app = join(root, "Input Probe.app");
const build = (source, out) =>
	execFileSync("/usr/bin/clang", [
		"-fobjc-arc", "-framework", "Cocoa",
		join(import.meta.dirname, "fixture", source), "-o", out,
	]);
mkdirSync(join(app, "Contents/MacOS"), { recursive: true });
mkdirSync(join(root, ".config/ghostdesk"), { recursive: true });
build("main.m", join(app, "Contents/MacOS/probe"));
build("observer.m", join(root, "observer"));
writeFileSync(
	join(app, "Contents/Info.plist"),
	`<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>dev.ghostdesk.probe</string><key>CFBundleExecutable</key><string>probe</string><key>CFBundleName</key><string>Input Probe</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>`,
);
writeFileSync(join(root, ".config/ghostdesk/config.json"), JSON.stringify({ nativeApp: app }));

const watch = spawn(join(root, "observer"), ["Input Probe"], { stdio: ["pipe", "pipe", "inherit"] });
let watched = "";
watch.stdout.on("data", (b) => (watched += b));
const p = spawn(process.execPath, [process.env.GHOSTDESK_SERVER || "plugins/ghostdesk/server.mjs"], {
	stdio: ["pipe", "pipe", "inherit"],
	env: { ...process.env, HOME: root },
});
const lines = createInterface({ input: p.stdout })[Symbol.asyncIterator]();
let id = 0;
async function call(name, args = {}, fail = false) {
	p.stdin.write(JSON.stringify({ jsonrpc: "2.0", id: ++id, method: "tools/call", params: { name, arguments: args } }) + "\n");
	const { result } = JSON.parse((await lines.next()).value);
	const msg = result.content[0].text;
	console.log(name, JSON.stringify(args), msg.slice(0, 200));
	if (process.env.GHOSTDESK_SHOTS && result.content[1])
		writeFileSync(join(process.env.GHOSTDESK_SHOTS, `native-${id}.png`), Buffer.from(result.content[1].data, "base64"));
	if (fail !== null) assert.equal(!!result.isError, fail, msg);
	if (name === "snapshot" && !result.isError) {
		// A picture position is a click position only if the picture is in points.
		const png = Buffer.from(result.content[1].data, "base64"), { width, height } = JSON.parse(msg);
		assert.deepEqual([png.readUInt32BE(16), png.readUInt32BE(20)], [width, height]);
	}
	return result.isError ? {} : JSON.parse(msg);
}
const log = () => readFileSync(app + ".log", "utf8");
const failures = [];
async function received(line) {
	for (let n = 0; n < 15 && !log().includes(line + "\n"); n++) await sleep(100);
	const ok = log().includes(line + "\n");
	console.log(ok ? "  ok" : "  MISSING", line);
	if (!ok) failures.push(line), console.log("  log:", log().trim().split("\n").slice(-3).join(" | "));
}
try {
	await call("start", { target: "native" });
	// Content starts 32 points down. The pad fills y 252 to 412 of the window.
	async function inputs(name, height) {
		const pad = { x: 150, y: height - 100 }, field = { x: 150, y: height - 212 };
		await call("snapshot");
		await call("click", { ...pad, count: 2 });
		await received(`${name} down 2`);
		await call("key", { key: "ArrowDown" });
		await received(`${name} key 125`);
		await call("scroll", { ...pad, delta: 40 });
		await received(`${name} scroll -40`);
		await call("drag", { ...pad, toX: 150, toY: pad.y - 50 });
		await received(`${name} up -50`);
		await call("click", field);
		await call("type", { text: "Rhodes 피아노" });
		await received(`${name} text Rhodes 피아노`);
		await call("key", { key: "Enter" });
		await received(`${name} enter Rhodes 피아노`);
		await call("click", { x: 150, y: height - 252 });
		await call("type", { text: "secret" }, true);
	}
	const { windows } = await call("windows");
	const main = windows.find((w) => w.title === "main");
	await inputs("main", main.height);
	const plugin = windows.find((w) => w.title === "plugin");
	await call("select_window", { window: 1 }, true);
	await call("select_window", { window: plugin.window });
	await inputs("plugin", plugin.height);
	await call("menu", { path: "File > Late window" });
	await received("late opened");
	await sleep(700);
	const late = (await call("windows")).windows.find((w) => w.title === "late");
	await call("select_window", { window: late.window });
	await call("snapshot");
	await call("select_window", { window: plugin.window });
	await call("snapshot");
	await call("view", { show: true });
	await call("view", { show: true });
	await sleep(1500);
	if (process.env.GHOSTDESK_SHOTS)
		execFileSync(join(root, "observer"), ["--shot", "Ghost Desk", join(process.env.GHOSTDESK_SHOTS, "viewer.png")]);
	// The user works in the view window. Windows start at (10, 32).
	const act = (...a) => execFileSync(join(root, "observer"), ["--act", ...a.map(String)]);
	const count = (line) => log().split(line + "\n").length - 1;
	let before = count("plugin down 1");
	const pad = 32 + plugin.height - 100;
	act("mouse", 160, pad, pad - 40);
	await sleep(300);
	assert.equal(count("plugin down 1"), before + 1, "click in the view");
	await received("plugin up -90");
	before = count("plugin key 125");
	act("key", 125, 0, 0);
	await sleep(300);
	assert.equal(count("plugin key 125"), before + 1, "key in the view");
	// The agent waits for the user, then has to look again.
	await call("click", { x: 150, y: plugin.height - 100 }, true);
	assert.equal((await call("snapshot")).userActive, true);
	await sleep(3100);
	await call("click", { x: 150, y: plugin.height - 100 }, true);
	assert.equal((await call("snapshot")).userActive, undefined);
	await call("click", { x: 150, y: plugin.height - 100 });
	// A window that is drawn, next to the panel.
	before = count("main down 1");
	act("mouse", 160, 32 + main.height - 40, 32 + main.height - 40);
	await sleep(300);
	assert.equal(count("main down 1"), before + 1, "click in the main window");
	await call("view", { show: false });
	assert.ok((await call("stop")).stopped);
} finally {
	p.stdin.end();
	watch.stdin.end();
	await Promise.all([p, watch].map((c) => c.exitCode ?? new Promise((r) => c.once("exit", r))));
	console.log("watched", watched);
	rmSync(root, { recursive: true, force: true });
}
assert.deepEqual(failures, []);
assert.deepEqual(JSON.parse(watched).seenOnMain, {}, "The app was visible on the main display");
