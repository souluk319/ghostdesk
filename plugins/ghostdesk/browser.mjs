import { openPanel, irisBase } from "./panel.mjs";
// A fresh headless browser per server session. The debugging pipe is inherited
// by this child alone. Never discover a port or attach to an existing browser.
import { spawn } from "node:child_process";
import { existsSync, mkdtempSync, rmSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { basename, join } from "node:path";
import { setTimeout as sleep } from "node:timers/promises";
import { StringDecoder } from "node:string_decoder";

export function executable(target) {
	if (process.platform !== "darwin") return;
	// A build that is not installed, for checking it before it is.
	const build = target === "iris" && process.env.GHOSTDESK_IRIS_APP;
	if (build) {
		const file = join(build, "Contents/MacOS", basename(build, ".app"));
		return existsSync(file) ? file : undefined;
	}
	// Iris is called Lensbow since December 2026.
	const names =
		target === "iris" ? ["Lensbow", "Iris", "Iris Lens"] : ["Google Chrome"];
	for (const base of [join(homedir(), "Applications"), "/Applications"]) {
		for (const name of names) {
			const file = join(
				base,
				name + ".app",
				"Contents/MacOS",
				name === "Iris Lens" ? "Iris" : name,
			);
			if (existsSync(file)) return file;
		}
	}
}
export const browsers = () => ({
	iris: !!executable("iris"),
	chrome: !!executable("chrome"),
});
function web(url) {
	const u = new URL(url);
	if (!["http:", "https:"].includes(u.protocol) || u.username || u.password)
		throw Error("Use an HTTP(S) URL without credentials");
	return u;
}
function pipe(child) {
	const input = child.stdio[3],
		output = child.stdio[4];
	let id = 0,
		buffer = "",
		closed = false;
	const decoder = new StringDecoder("utf8"),
		pending = new Map();
	function close() {
		closed = true;
		for (const cb of pending.values())
			cb({ error: { message: "Browser disconnected" } });
	}
	for (const stream of [input, output, child]) stream.on("error", close);
	output.on("end", close);
	child.on("exit", close);
	output.on("data", (chunk) => {
		buffer += decoder.write(chunk);
		if (buffer.length > 24 << 20) {
			close();
			child.kill();
			return;
		}
		let i;
		while ((i = buffer.indexOf("\0")) >= 0) {
			const raw = buffer.slice(0, i);
			buffer = buffer.slice(i + 1);
			try {
				const msg = JSON.parse(raw);
				pending.get(msg.id)?.(msg);
			} catch {
				close();
				return;
			}
		}
	});
	return (method, params = {}, sessionId) =>
		new Promise((resolve, reject) => {
			if (closed) return reject(Error("Browser disconnected"));
			const key = ++id;
			const timeout = setTimeout(() => {
				pending.delete(key);
				reject(Error(method + " timed out. Check the tab before retrying."));
			}, 15000);
			pending.set(key, (msg) => {
				clearTimeout(timeout);
				pending.delete(key);
				if (msg.error) reject(Error(method + ": " + msg.error.message));
				else resolve(msg.result);
			});
			input.write(
				JSON.stringify({ id: key, method, params, sessionId }) + "\0",
			);
		});
}

const width = 1280,
	height = 800;
export function browser(target) {
	const file = executable(target);
	if (!file)
		throw Error("Install " + target + " in Applications or ~/Applications");
	const root = mkdtempSync(join(tmpdir(), "ghostdesk-browser-"));
	const child = spawn(
		file,
		[
			"--user-data-dir=" + root,
			"--remote-debugging-pipe",
			"--headless=new",
			"--use-mock-keychain",
			"--no-first-run",
			"--no-default-browser-check",
			"--disable-background-networking",
			"--disable-sync",
			"--mute-audio",
			"--window-size=" + width + "," + height,
			"about:blank",
		],
		{
			cwd: root,
			stdio: ["ignore", "ignore", "ignore", "pipe", "pipe"],
			env: { ...process.env, IRIS_PROFILE_DIR: root },
		},
	);
	const send = pipe(child);
	let selected, version, closing, panel;
	const tabs = new Map();
	function workspace(url) {
		if (target !== "iris" || !url.startsWith("chrome-extension:")) return false;
		const base = irisBase(file);
		return url === base + "overview.html" ||
			(url.split("#")[0] === base + "welcome.html" && (!url.includes("#") || /#home-\d+$/.test(url)));
	}
	async function list() {
		const { targetInfos } = await send("Target.getTargets");
		// Do not adopt launch-time tabs, extension pages or unrelated targets.
		const pages = targetInfos.filter((t) => t.type === "page");
		for (const id of tabs.keys())
			if (!pages.some((t) => t.targetId === id)) tabs.delete(id);
		for (const t of pages)
			if (
				t.type === "page" &&
				!t.url.startsWith("chrome-extension:") &&
				tabs.has(t.openerId) &&
				!tabs.has(t.targetId)
			)
				tabs.set(t.targetId, {});
		for (const t of pages)
			if (workspace(t.url) && !tabs.has(t.targetId)) tabs.set(t.targetId, {});
		for (const t of pages)
			if (tabs.has(t.targetId)) tabs.get(t.targetId).info = t;
		return {
			target,
			version,
			surface: panel ? "panel" : "page",
			...(panel ? { panelMatchesPage: panel.matched } : {}),
			width: panel?.width ?? width,
			height: panel?.height ?? height,
			tabs: Array.from(tabs, ([id, { info }]) => {
				let origin = "about:blank";
				if (info.url !== "about:blank") {
					try {
						origin = workspace(info.url) ? "iris-workspace" : web(info.url).origin;
					} catch {
						origin = "blocked";
					}
				}
				return {
					id,
					selected: id === selected,
					origin,
					title: origin === "blocked" ? "" : info.title.slice(0, 180),
				};
			}),
		};
	}
	async function select(id) {
		await list();
		const tab = tabs.get(id);
		if (!tab) throw Error("Unknown or closed tab. List tabs and select one.");
		await panel?.detach();
		panel = undefined;
		if (!tab.session) {
			const { sessionId } = await send("Target.attachToTarget", {
				targetId: id,
				flatten: true,
			});
			const call = (method, params) => send(method, params, sessionId);
			await call("Page.enable");
			await call("Page.setInterceptFileChooserDialog", { enabled: true });
			await call("Emulation.setDeviceMetricsOverride", {
				width,
				height,
				deviceScaleFactor: 1,
				mobile: false,
			});
			tab.session = call;
		}
		// Activates only a tab in this headless process.
		tab.seen = null;
		await tab.session("Page.bringToFront");
		selected = id;
	}
	async function create() {
		const { targetId } = await send("Target.createTarget", {
			url: "about:blank",
		});
		tabs.set(targetId, {});
		await select(targetId);
	}
	async function start() {
		version = (await send("Browser.getVersion")).product;
		await send("Browser.setDownloadBehavior", { behavior: "deny" });
		await create();
		return list();
	}
	async function execute(op, a) {
		if (op === "status" || op === "tabs") return list();
		if (op === "iris_workspace") {
			if (target !== "iris") throw Error("Start Iris first");
			const url = irisBase(file) + (a.view === "home" ? "welcome.html" : "overview.html");
			await list();
			let id = [...tabs].find(([,t]) => t.info.url === url)?.[0];
			if (!id) {
				id = (await send("Target.createTarget", { url })).targetId;
				tabs.set(id, {});
			}
			await select(id);
			await sleep(400);
			return list();
		}
		if (op === "select_tab") {
			await select(a.id);
			return list();
		}
		if (op === "new_tab") {
			web(a.url);
			await create();
		}
		const state = await list(),
			page = tabs.get(selected);
		if (!page) throw Error("Selected tab closed. Select a tab explicitly.");
		if (op === "iris_panel") {
			if (target !== "iris") throw Error("Start Iris first");
			if (a.surface === "page") {
				await select(selected);
				return list();
			}
			if (page.info.url === "about:blank")
				throw Error("Navigate to a web page first");
			web(page.info.url);
			if (!panel) panel = await openPanel(file, send, page.session, selected);
			Object.assign(panel, await panel.verify());
			panel.seen = null;
			return list();
		}
		if (panel && op === "navigate") throw Error("Return to the page first");
		const tab = panel || page;
		if (panel) {
			const dims = await panel.verify();
			panel.matched = dims.matched;
			state.panelMatchesPage = dims.matched;
			if (!dims.matched && op !== "snapshot")
				throw Error(
					"Panel is not bound to the selected page. Return to page and select the intended tab.",
				);
			if (dims.width !== panel.width || dims.height !== panel.height) {
				Object.assign(panel, dims);
				panel.seen = null;
				throw Error("Panel resized. Take another snapshot.");
			}
		}

		const call = tab.session;
		if (op === "navigate" || op === "new_tab") {
			const url = web(a.url).href;
			tab.seen = null;
			const result = await call("Page.navigate", { url });
			if (result.errorText || result.isDownload)
				throw Error(result.errorText || "Downloads disabled");
			await sleep(350);
			return list();
		}
		// Bind a screenshot to both the exact page and the document generation,
		// including a reload at the same URL. Never fall back to another tab.
		async function documentKey() {
			const {
				frameTree: { frame },
			} = await call("Page.getFrameTree");
			if (panel) {
				if (frame.url !== panel.url) throw Error("Panel navigated away");
				const {
					frameTree: { frame: owner },
				} = await page.session("Page.getFrameTree");
				return JSON.stringify([
					frame.loaderId,
					owner.loaderId,
					owner.url,
					owner.urlFragment,
				]);
			}
			if (frame.url !== "about:blank" && !workspace(frame.url)) web(frame.url);
			if (frame.unreachableUrl) throw Error("Browser could not load this page");
			return JSON.stringify([frame.loaderId, frame.url, frame.urlFragment]);
		}
		const current = await documentKey();
		if (op === "snapshot") {
			const { data } = await call("Page.captureScreenshot", {
				format: "png",
				captureBeyondViewport: false,
			});
			if (current !== (await documentKey()))
				throw Error("Page changed during capture. Take another snapshot.");
			tab.seen = current;
			return { ...state, png: data };
		}
		if (tab.info.url === "about:blank")
			throw Error("Navigate to a web page first");
		if (tab.seen !== current)
			throw Error("Take a snapshot of the selected document before acting.");
		function bounds(x, y) {
			if (x < 0 || y < 0 || x >= state.width || y >= state.height)
				throw Error("Outside browser viewport");
		}
		const { x, y } = a;
		if (a.command) throw Error("Browser does not use Command");
		if (x !== undefined) bounds(x, y);
		if (op === "select_option" || op === "list_options") {
			const { result } = await call("Runtime.evaluate", {
				expression: `(() => {
					const el = document.elementFromPoint(${x}, ${y});
					if (!(el instanceof HTMLSelectElement) || el.multiple ||
						el.matches(":disabled") || !el.checkVisibility({opacityProperty:true})) return false;
					const enabled = [...el.options].filter(o => !o.matches(":disabled") &&
						!o.closest("[hidden]") && getComputedStyle(o).display !== "none");
					if (${op === "list_options"}) return enabled.slice(0, 100).map(o => o.label.slice(0,256));
					const choices = enabled.filter(o => o.label === ${JSON.stringify(a.label)});
					const option = choices[0];
					if (choices.length !== 1) return false;
					if (!option.selected) {
						el.selectedIndex = option.index;
						for (const type of ["input","change"]) el.dispatchEvent(new Event(type,{bubbles:true}));
					}
					return true;
				})()`, returnByValue: true,
			});
			if (op === "list_options" && Array.isArray(result.value)) return { labels: result.value };
			if (result.value !== true) throw Error("Expected one enabled option with this exact label");
		} else if (op === "type" || op === "compose") {
			const { result } = await call("Runtime.evaluate", {
				expression: `(() => {
 let el=document.activeElement;
 while(el?.shadowRoot?.activeElement)el=el.shadowRoot.activeElement;
 return !!el && !el.disabled && !el.readOnly && (el.isContentEditable || el.tagName==='TEXTAREA' || (el.tagName==='INPUT' && ['text','search','url','email','tel'].includes(el.type)));
 })()`,
				returnByValue: true,
			});
			if (result.value !== true)
				throw Error("Click an editable, non-password field first");
			if (op === "compose") await call("Input.imeSetComposition", {
				text: a.text, selectionStart: a.text.length, selectionEnd: a.text.length,
			});
			else await call("Input.insertText", { text: a.text });
		} else if (op === "key") {
			const key = a.key,
				code = {
					Enter: 13,
					Tab: 9,
					Escape: 27,
					Backspace: 8,
					ArrowDown: 40,
					ArrowUp: 38,
				}[key];
			const params = { key, code: key, windowsVirtualKeyCode: code };
			await call("Input.dispatchKeyEvent", {
				type: "keyDown",
				...params,
				...(key === "Enter" ? { text: "\r" } : {}),
			});
			await call("Input.dispatchKeyEvent", { type: "keyUp", ...params });
		} else if (op === "click" || op === "drag") {
			const drag = op === "drag";
			if (drag) bounds(a.toX, a.toY);
			const mouse = (type, x, y, buttons) =>
				call("Input.dispatchMouseEvent", {
					type,
					x,
					y,
					button: "left",
					buttons,
					clickCount: 1,
				});
			await mouse("mousePressed", x, y, 1);
			try {
				if (drag)
					for (let i = 1; i <= 12; i++)
						await mouse(
							"mouseMoved",
							x + ((a.toX - x) * i) / 12,
							y + ((a.toY - y) * i) / 12,
							1,
						);
			} finally {
				await mouse("mouseReleased", drag ? a.toX : x, drag ? a.toY : y, 0);
			}
		} else if (op === "scroll") {
			await call("Input.dispatchMouseEvent", {
				type: "mouseWheel",
				x,
				y,
				deltaX: 0,
				deltaY: a.delta,
			});
		} else throw Error("Unsupported browser action");
		await sleep(280);
		return { delivered: true, ...(await list()) };
	}
	function release() {
		if (child.pid && child.exitCode === null && !child.signalCode) child.kill();
	}
	async function stop() {
		release();
		for (
			let i = 0;
			i < 40 && child.pid && child.exitCode === null && !child.signalCode;
			i++
		)
			await sleep(100);
		if (child.pid && child.exitCode === null && !child.signalCode)
			return { stopped: false, warning: "Scratch browser did not exit" };
		rmSync(root, { recursive: true, force: true, maxRetries: 4 });
		return { stopped: true, profileRemoved: !existsSync(root) };
	}
	return {
		start,
		execute,
		stop: () =>
			(closing ??= stop().finally(() => {
				closing = undefined;
			})),
		release,
	};
}
