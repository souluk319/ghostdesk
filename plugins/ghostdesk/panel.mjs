// Only the extension bundled with this exact scratch Iris executable is eligible.
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { setTimeout as sleep } from "node:timers/promises";

async function evaluate(call, expression, userGesture = false) {
	const r = await call("Runtime.evaluate", {
		expression,
		awaitPromise: true,
		returnByValue: true,
		userGesture,
	});
	if (r.exceptionDetails)
		throw Error("Iris extension refused the panel request");
	return r.result.value;
}
export function irisBase(file) {
	const id = readFileSync(
		join(dirname(file), "../Resources/extension-id"),
		"utf8",
	).trim();
	if (!/^[a-p]{32}$/.test(id)) throw Error("Invalid bundled extension ID");
	return "chrome-extension://" + id + "/";
}
export async function openPanel(file, send, page, selected) {
	const base = irisBase(file),
		url = base + "panel.html";
	const targets = async () => (await send("Target.getTargets")).targetInfos;
	const panels = async () => (await targets()).filter((t) => t.url === url);
	async function attach(targetId) {
		const { sessionId } = await send("Target.attachToTarget", {
			targetId,
			flatten: true,
		});
		return Object.assign((m, p) => send(m, p, sessionId), {
			detach: () =>
				send("Target.detachFromTarget", { sessionId }).catch(() => {}),
		});
	}
	if (!(await panels()).length) {
		const welcome = base + "welcome.html";
		const { targetId } = await send("Target.createTarget", { url: welcome });
		try {
			const call = await attach(targetId);
			let ready = false;
			for (let n = 0; n < 35; n++) {
				await sleep(100);
				if (
					(await targets()).some(
						(t) => t.targetId === targetId && t.url === welcome,
					) &&
					(await evaluate(
						call,
						`location.href===${JSON.stringify(welcome)} && document.readyState==="complete" && !!chrome.sidePanel`,
					))
				) {
					ready = true;
					break;
				}
			}
			if (!ready) throw Error("Iris welcome page unavailable");
			const win = await evaluate(
				call,
				"chrome.windows.getCurrent().then(w=>w.id)",
			);
			if (!Number.isInteger(win)) throw Error("No Iris window");
			await evaluate(
				call,
				`chrome.sidePanel.open({windowId:${win}}).then(()=>true)`,
				true,
			);
			for (let n = 0; n < 35 && !(await panels()).length; n++) await sleep(100);
		} finally {
			await send("Target.closeTarget", { targetId });
			await page("Page.bringToFront");
		}
	}
	const candidates = await panels();
	if (candidates.length !== 1) throw Error("Expected one live Iris side panel");
	const targetId = candidates[0].targetId;
	const call = await attach(targetId);
	await call("Page.enable");
	async function verify() {
		const rows = await panels();
		if (rows.length !== 1 || rows[0].targetId !== targetId)
			throw Error("Panel changed. Return to the page.");
		const result = await evaluate(
			call,
			`(async()=>{
 if(location.href!==${JSON.stringify(url)})return null;
 const contexts=await chrome.runtime.getContexts({contextTypes:['SIDE_PANEL'],documentUrls:[location.href]});
 if(contexts.length!==1||contexts[0].incognito)return null;
 const source=(await chrome.debugger.getTargets()).find(t=>t.id===${JSON.stringify(selected)});
 const matched=!!source?.tabId && Number(document.querySelector("#tab")?.value)===source.tabId;
 return {matched,width:innerWidth,height:innerHeight,context:contexts[0].documentId,ready:!!document.querySelector('#question')};
 })()`,
		);
		if (!result?.ready || !result.width || !result.height)
			throw Error("Iris SIDE_PANEL context unavailable");
		return result;
	}
	await sleep(600);
	const identity = await verify().catch(async (e) => {
		await call.detach();
		throw e;
	});
	return {
		session: call,
		detach: call.detach,
		url,
		info: { url },
		async verify() {
			const current = await verify();
			if (current.context !== identity.context)
				throw Error("Panel reloaded. Reopen it.");
			return current;
		},
	};
}
