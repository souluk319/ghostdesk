import { linkedIris } from "./session.mjs";
import { browser, browsers, executable } from "./browser.mjs";
import { execFileSync, spawn } from "node:child_process";
import {
	mkdtempSync,
	readFileSync,
	writeFileSync,
	rmSync,
	existsSync,
	realpathSync,
	statSync,
} from "node:fs";
import { join, basename, dirname } from "node:path";
import { tmpdir, homedir } from "node:os";
import { setTimeout as sleep } from "node:timers/promises";
import { once } from "node:events";
import { randomUUID } from "node:crypto";

function config() {
	const path = join(homedir(), ".config", "ghostdesk", "config.json");
	return existsSync(path) ? JSON.parse(readFileSync(path, "utf8")) : {};
}
const run = (cmd, args) =>
	execFileSync(cmd, args, {
		timeout: 15000,
		maxBuffer: 12 << 20,
		stdio: ["ignore", "pipe", "pipe"],
	});
let dir, helper, session, webSession;
function mac(arg) {
	if (process.platform !== "darwin") throw Error("macOS required");
	if (!helper) {
		dir ??= mkdtempSync(join(tmpdir(), "ghostdesk-"));
		const bin = join(dir, "mac");
		run("/usr/bin/clang", [
			"-fobjc-arc",
			"-framework",
			"Cocoa",
			"-framework",
			"ApplicationServices",
			join(import.meta.dirname, "mac.m"),
			"-o",
			bin,
		]);
		helper = bin;
	}
	return JSON.parse(
		run(helper, [typeof arg === "string" ? arg : JSON.stringify(arg)]),
	);
}
function display() {
	return new Promise((resolve, reject) => {
		const child = spawn(helper, ["display"], {
			stdio: ["pipe", "pipe", "pipe"],
		});
		session.display = child;
		let data = "",
			err = "";
		const timer = setTimeout(() => reject(Error("Display timeout")), 5500);
		child.on("error", reject);
		child.stderr.on("data", (b) => (err += b));
		child.once("exit", () => {
			clearTimeout(timer);
			reject(Error(err || "Display exited"));
		});
		child.stdout.on("data", (b) => {
			data += b;
			if (data.includes("\n")) {
				clearTimeout(timer);
				resolve(JSON.parse(data));
			}
		});
	});
}
function info(op = "status", args = {}) {
	const s = session;
	if (
		!s?.pid ||
		s.display.exitCode !== null ||
		s.display.signalCode ||
		s.proc?.exitCode != null ||
		s.proc?.signalCode
	)
		throw Error("No active session");
	return mac({
		...args,
		op,
		display: s.screen.id,
		pid: s.pid,
		window: s.window,
		document: s.document,
		nativePath: s.nativePath,
		birth: s.birth,
	});
}
async function retry(fn) {
	let last;
	for (let n = 0; n < 32; n++) {
		try {
			return await fn();
		} catch (e) {
			last = e;
			await sleep(220);
		}
	}
	throw last;
}
async function start(target) {
	if (session || webSession) throw Error("Stop the previous session first");
	if (target === "iris" || target === "chrome" || target === "iris_session") {
		webSession =
			target === "iris_session"
				? linkedIris(executable("iris"), config)
				: browser(target);
		try {
			return await webSession.start();
		} catch (e) {
			await stop();
			throw e;
		}
	}
	if (!["native", "textedit", "productfilm"].includes(target))
		throw Error("Unknown target");
	const state = mac("doctor");
	if (target === "textedit" && state.textEditRunning)
		throw Error("TextEdit is already open. Leave existing documents alone.");
	const s = (session = { target, root: mkdtempSync(join(dir, "session-")) });
	try {
		s.screen = await display();
		if (target === "native") {
			const path = config().nativeApp;
			if (!path?.startsWith("/") || !path.endsWith(".app"))
				throw Error("Set nativeApp in your local GhostDesk config");
			s.nativePath = realpathSync(path);
			Object.assign(s, mac({ launch: s.nativePath }));
			s.window = (await retry(() => info("place"))).window;
		} else if (target === "textedit") {
			s.document = "GhostDesk-" + randomUUID();
			const path = join(s.root, s.document + ".txt");
			writeFileSync(path, "ALPHA BRAVO CHARLIE DELTA\nSecond line of test\n");
			run("/usr/bin/open", [
				"-g",
				"-a",
				"/System/Applications/TextEdit.app",
				path,
				"--args",
				"-ApplePersistenceIgnoreState",
				"YES",
				"-NSQuitAlwaysKeepsWindows",
				"NO",
			]);
			const pid = await retry(() => {
				const p = Number(
					run("/usr/bin/pgrep", ["-x", "TextEdit"]).toString().trim(),
				);
				if (!Number.isInteger(p) || p < 2)
					throw Error("Ambiguous TextEdit instance");
				return p;
			});
			s.pid = pid;
			s.window = (await retry(() => info("place"))).window;
		} else {
			const app = "/Applications/ProductFilm.app/Contents/MacOS/ProductFilm";
			if (!existsSync(app))
				throw Error("Install ProductFilm.app in /Applications");
			const { x, y, width, height } = s.screen;
			writeFileSync(
				join(s.root, "editor-window.json"),
				JSON.stringify({
					x: x + 12,
					y: y + 38,
					width: width - 24,
					height: height - 62,
					maximized: false,
				}),
			);
			s.proc = spawn(
				app,
				["--remote-debugging-port=0", "--remote-debugging-address=127.0.0.1"],
				{
					stdio: "ignore",
					env: {
						...process.env,
						PRODUCTFILM_USER_DATA: s.root,
						PRODUCTFILM_TEST_KEYCHAIN: "mock",
						PRODUCTFILM_TEST_BACKGROUND: "1",
					},
				},
			);
			s.proc.on("error", () => {});
			s.pid = s.proc.pid;
			await retry(async () => {
				const port = Number(
					readFileSync(join(s.root, "DevToolsActivePort"), "utf8").split(
						"\n",
					)[0],
				);
				const host = "127.0.0.1:" + port;
				const pages = await (
					await fetch("http://" + host + "/json/list", {
						redirect: "error",
						signal: AbortSignal.timeout(1200),
					})
				).json();
				const page = pages.find(
					(p) =>
						p.type === "page" &&
						p.url.startsWith("file:") &&
						p.url.includes("/index.html") &&
						p.webSocketDebuggerUrl.startsWith(
							"ws://" + host + "/devtools/page/",
						),
				);
				if (!page) throw Error("Missing local editor");
				s.url = page.webSocketDebuggerUrl;
			});
			s.window = (await retry(() => info())).window;
			await retry(() => electron("ready", {}));
			await sleep(650);
		}
		return { target, screen: s.screen, ...info() };
	} catch (e) {
		const ended = await stop();
		if (!ended.stopped)
			throw Error(String(e.stderr || e.message) + "; " + ended.warning);
		throw e;
	}
}
function release() {
	webSession?.release();
	const s = session;
	if (!s) return;
	if (s.proc && s.proc.exitCode === null && !s.proc.signalCode) s.proc.kill();
	if (s.document || s.nativePath) {
		try {
			info("quit");
		} catch {
			/* Never close an unrecognized window. */
		}
	}
	s.display?.stdin.end();
}
export async function stop() {
	if (webSession) {
		const result = await webSession.stop();
		if (result.stopped) webSession = undefined;
		return result;
	}
	if (!session) return { stopped: true };
	const s = session;
	release();
	for (let n = 0; n < 30; n++) {
		if (
			(!s.display || s.display.exitCode !== null || s.display.signalCode) &&
			(!s.proc || s.proc.exitCode !== null || s.proc.signalCode)
		)
			break;
		await sleep(100);
	}
	session = null;
	let alive = false;
	if (s.pid)
		try {
			process.kill(s.pid, 0);
			alive = true;
		} catch {}
	if (alive && !s.proc) {
		for (let i = 0; i < 12; i++) {
			await sleep(100);
			try {
				process.kill(s.pid, 0);
			} catch {
				alive = false;
				break;
			}
		}
	}
	if (!alive) rmSync(s.root, { recursive: true, force: true, maxRetries: 3 });
	else {
		dir = helper = undefined;
	}
	return {
		stopped: !alive,
		displayExited:
			!s.display || s.display.exitCode !== null || !!s.display.signalCode,
		...(alive
			? { warning: "App still running. Check manually.", scratch: s.root }
			: {}),
	};
}
export function cleanup() {
	release();
	if (dir && !session) rmSync(dir, { recursive: true, force: true });
}
export function fixture(name) {
	const root = process.env.GHOSTDESK_FIXTURES || config().fixtures;
	if (
		!root ||
		!root.startsWith("/") ||
		!name ||
		basename(name) !== name ||
		!/\.(png|jpg|jpeg|webp|mp4|mov|webm)$/i.test(name)
	)
		throw Error("Use a test media basename under GHOSTDESK_FIXTURES");
	const base = realpathSync(root),
		file = realpathSync(join(base, name));
	if (dirname(file) !== base || !statSync(file).isFile())
		throw Error("Outside fixture folder");
	return file;
}
async function electron(op, a) {
	const ws = new WebSocket(session.url);
	const controller = AbortSignal.timeout(6000);
	try {
		await once(ws, "open", { signal: controller });
		let id = 0,
			chooser;
		ws.onmessage = (e) => {
			const data = JSON.parse(e.data);
			if (data.method === "Page.fileChooserOpened") chooser = data.params;
		};
		async function send(method, params = {}) {
			ws.send(JSON.stringify({ id: ++id, method, params }));
			for (;;) {
				const [evt] = await once(ws, "message", { signal: controller });
				const r = JSON.parse(evt.data);
				if (r.id === id) {
					if (r.error) throw Error(r.error.message);
					return r.result;
				}
			}
		}
		const { x, y } = a;
		const mouse = (type, X = x, Y = y, buttons = 0) =>
			send("Input.dispatchMouseEvent", {
				type,
				x: X,
				y: Y,
				button: "left",
				buttons,
				clickCount: 1,
			});
		info();
		async function read(expression) {
			const r = await send("Runtime.evaluate", {
				expression,
				returnByValue: true,
			});
			if (r.exceptionDetails) throw Error("Unable to check editor state");
			return r.result.value;
		}
		if (op === "ready") {
			if (
				!(await read(
					"document.readyState===\"complete\" && document.body.innerText.length>100 && !!document.elementFromPoint(480,180)?.closest('[class*=previewEmptyDrop]')",
				))
			)
				throw Error("Editor still loading");
			return;
		}
		if (op === "type") {
			if (
				!(await read(
					'!!document.activeElement?.matches("textarea:not(:disabled),input:not([type=password]):not(:disabled),[contenteditable=true]")',
				))
			)
				throw Error("Select an editable test field first");
			return await send("Input.insertText", { text: a.text });
		}
		if (op === "scroll")
			return await send("Input.dispatchMouseEvent", {
				type: "mouseWheel",
				x,
				y,
				deltaX: 0,
				deltaY: a.delta,
			});
		if (op === "drop") {
			const data = {
				items: [],
				files: [fixture(a.file)],
				dragOperationsMask: 1,
			};
			const count = () =>
				read(
					"document.body.innerText.split(" +
						JSON.stringify(a.file) +
						").length",
				);
			const before = await count();
			for (const type of ["dragEnter", "dragOver", "drop"])
				await send("Input.dispatchDragEvent", { type, x, y, data });
			for (let n = 0; n < 18; n++) {
				await sleep(225);
				if ((await count()) > before) return;
			}
			throw Error(
				"Drop sent but no new filename was visible. Inspect snapshot before retrying.",
			);
		}
		const file = op === "choose" ? fixture(a.file) : null;
		if (file) {
			await send("Page.enable");
			await send("Page.setInterceptFileChooserDialog", { enabled: true });
		}
		await mouse("mouseMoved");
		await mouse("mousePressed", x, y, 1);
		if (op === "drag") {
			for (let i = 1; i <= 18; i++) {
				await mouse(
					"mouseMoved",
					x + ((a.toX - x) * i) / 18,
					y + ((a.toY - y) * i) / 18,
					1,
				);
				await sleep(20);
			}
		}
		await mouse("mouseReleased", a.toX ?? x, a.toY ?? y);
		if (file) {
			await sleep(350);
			if (!chooser?.backendNodeId) throw Error("No HTML file input requested");
			await send("DOM.setFileInputFiles", {
				backendNodeId: chooser.backendNodeId,
				files: [file],
			});
			const check = await send("DOM.resolveNode", {
				backendNodeId: chooser.backendNodeId,
			});
			const picked = await send("Runtime.callFunctionOn", {
				objectId: check.object.objectId,
				functionDeclaration: "function(){return this.files?.[0]?.name}",
				returnByValue: true,
			});
			if (picked.result?.value !== a.file)
				throw Error("Cannot confirm selection");
		}
	} finally {
		ws.close();
	}
}
// Say why a desktop target would refuse, so the client reports it instead of improvising.
export function desktopBlockers(s) {
	const host = " is not granted to the app hosting this client";
	return [
		!s.accessibility && "Accessibility" + host,
		!s.capture && "Screen Recording" + host,
		!s.post && "Input event access" + host,
		!s.displayAPI && "This macOS has no virtual display API",
		!s.windowCoordinates && "This macOS has no targeted window coordinates",
		s.screens !== 1 &&
			"Desktop targets need exactly one active display. Found " + s.screens,
	].filter(Boolean);
}
export async function execute(op, args) {
	if (op === "doctor") {
		const installed = browsers();
		try {
			const state = mac("doctor");
			return {
				...state,
				browsers: installed,
				desktopBlockers: desktopBlockers(state),
			};
		} catch (e) {
			return { browsers: installed, desktopError: e.message.slice(0, 140) };
		}
	}
	if (op === "start") return start(args.target);
	if (op === "stop") return stop();
	if (webSession) return webSession.execute(op, args);
	if (
		[
			"navigate",
			"new_tab",
			"tabs",
			"select_tab",
			"key",
			"iris_read",
			"iris_click",
			"iris_panel", "iris_workspace", "compose", "select_option", "list_options",
		].includes(op)
	)
		throw Error("Start iris or chrome first");
	const state = info();
	if (op === "status") return state;
	if (op === "snapshot") {
		const file = join(session.root, "window.png");
		run("/usr/sbin/screencapture", [
			"-x",
			"-o",
			"-l",
			String(state.window),
			file,
		]);
		info();
		return { png: readFileSync(file).toString("base64"), ...state };
	}
	for (const [x, y] of [
		[args.x, args.y],
		[args.toX, args.toY],
	])
		if (
			x !== undefined &&
			(x < 0 || y < 32 || x >= state.width || y >= state.height)
		)
			throw Error("Outside window content");
	if (session.target === "productfilm") {
		if (op === "press" || args.command)
			throw Error("Use editor coordinates without Command");
		await electron(op, args);
	} else if (op === "drag" || op === "click" || op === "press") info(op, args);
	else throw Error("This action requires ProductFilm");
	await sleep(280);
	return { delivered: true, ...info() };
}
