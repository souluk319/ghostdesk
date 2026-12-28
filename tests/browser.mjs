// Exercise the shipped stdio interface only. No browser driver or AI account.
import { spawn } from "node:child_process";
import { createInterface } from "node:readline";
import { once } from "node:events";
import { createServer } from "node:http";
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import assert from "node:assert/strict";
const target = process.argv[2];
assert(
	["iris", "chrome"].includes(target),
	"Use node tests/browser.mjs iris|chrome [--public]",
);
const p = spawn(
	process.execPath,
	[process.env.GHOSTDESK_SERVER || "plugins/ghostdesk/server.mjs"],
	{ stdio: ["pipe", "pipe", "inherit"] },
);
p.stdin.write(
	JSON.stringify({
		jsonrpc: "2.0",
		id: 0,
		method: "initialize",
		params: {
			protocolVersion: "2025-06-18",
			clientInfo: { name: "browser-test", version: "1" },
			capabilities: {},
		},
	}) + "\n",
);
const lines = createInterface({ input: p.stdout })[Symbol.asyncIterator]();
let seq = 0;
async function call(name, args = {}, reject = false) {
	p.stdin.write(
		JSON.stringify({
			jsonrpc: "2.0",
			id: ++seq,
			method: "tools/call",
			params: { name, arguments: args },
		}) + "\n",
	);
	const { value } = await lines.next();
	const { result, id } = JSON.parse(value);
	assert.equal(id, seq);
	const msg = result.content[0].text;
	assert.equal(!!result.isError, reject, name + ": " + msg);
	if (reject) {
		console.log("Rejected", name, msg);
		return;
	}
	if (name === "snapshot") {
		const png = Buffer.from(result.content[1].data, "base64");
		assert.equal(png.toString("ascii", 1, 4), "PNG");
		assert.equal(png.readUInt32BE(16), JSON.parse(msg).width);
		assert.equal(png.readUInt32BE(20), JSON.parse(msg).height);
		if (process.env.GHOSTDESK_SHOTS)
			writeFileSync(
				join(process.env.GHOSTDESK_SHOTS, target + "-" + id + ".png"),
				png,
			);
	}
	const info = JSON.parse(msg);
	console.log(id, name, JSON.stringify(info));
	return info;
}
const submissions = [];
const server = createServer((req, res) => {
	const url = new URL(req.url, "http://localhost"),
		page = url.pathname.slice(1);
	if (page === "record") {
		submissions.push([...url.searchParams.values()]);
		res.end("ok");
		return;
	}
	if (!["A", "B", "C"].includes(page)) {
		res.writeHead(404);
		res.end();
		return;
	}
	res.setHeader("Content-Type", "text/html; charset=utf-8");
	res.end(`<!doctype html><meta charset=utf-8><title>Same title</title>
 <style>body{font:24px system-ui;margin:0;background:#f6f9ff;color:#1a344d}main{margin:80px}input,button,a{position:absolute;top:170px;left:80px;height:56px;box-sizing:border-box;width:300px;font:20px system-ui;padding:10px;border:1px solid #137679;border-radius:10px}button{left:400px;width:160px;background:#12746d;color:white}a{top:270px;color:#0b5251;text-decoration:none}p{margin-top:260px}footer{margin-top:760px;height:400px}</style>
 <main><h1>GhostDesk · ${page}</h1><form><input aria-label="검색"><button>확인</button></form><a href="/C" target="_blank">상세 페이지 열기 ↗</a><p>대기 중</p><footer>아래쪽 · ${page}</footer></main>
 <script>document.querySelector("input").addEventListener("compositionupdate",e=>document.title="조합 "+e.data);const label='${page}';document.querySelector('form').onsubmit=async(e)=>{e.preventDefault();const v=document.querySelector('input').value;await fetch('/record?tab='+label+'&q='+encodeURIComponent(v));document.querySelector('p').textContent=label+' · '+v;document.title='확인 '+v;}</script>`);
});
server.listen(0, "127.0.0.1");
await once(server, "listening");
const url = "http://127.0.0.1:" + server.address().port;
const shot = () => call("snapshot");
try {
	assert.equal(
		JSON.parse((await lines.next()).value).result.serverInfo.version,
		JSON.parse(readFileSync("plugins/ghostdesk/.claude-plugin/plugin.json", "utf8")).version,
	);
	const doctor = await call("doctor");
	assert(doctor.browsers[target]);
	const start = await call("start", { target });
	const first = start.tabs[0].id;
	await shot();
	await call("start", { target }, true);
	for (const value of [
		"file:///etc/hosts",
		"javascript:alert(1)",
		"chrome://settings/",
		"https://example:example@example.org/",
	])
		await call("navigate", { url: value }, true);
	await call("navigate", { url: url + "/A" });
	await call("click", { x: 180, y: 195 }, true);
	await shot();
	await call("click", { x: 1280, y: 180 }, true);
	await call("type", { text: "unexpected" }, true);
	const { tabs } = await call("new_tab", { url: url + "/B" });
	assert.equal(tabs.length, 2);
	assert.equal(tabs[0].title, tabs[1].title);
	const second = tabs[1].id;
	await shot();
	await call("select_tab", { id: "unknown" }, true);
	await call("click", { x: 180, y: 195 });
	await shot();
	await call("compose", { text: "두" });
	assert.equal((await shot()).tabs[1].title, "조합 두");
	await call("compose", { text: "" });
	await shot();
	await call("type", { text: "두 번째 탭" });
	await shot();
	await call("click", { x: 475, y: 195 });
	assert.equal((await shot()).tabs[1].title, "확인 두 번째 탭");
	await call("select_tab", { id: first });
	await shot();
	await call("click", { x: 180, y: 195 });
	await shot();
	await call("type", { text: "첫 번째 탭" });
	await shot();
	await call("key", { key: "Enter" });
	assert.equal((await shot()).tabs[0].title, "확인 첫 번째 탭");
	await call("click", { x: 170, y: 300 });
	const state = await call("tabs");
	assert.equal(state.tabs.length, 3);
	assert.equal(state.tabs.find((t) => t.selected).id, first);
	await call("select_tab", { id: state.tabs[2].id });
	await shot();
	await call("scroll", { x: 440, y: 500, delta: 760 });
	await shot();
	await call("select_tab", { id: second });
	assert.equal((await shot()).tabs[1].title, "확인 두 번째 탭");
	assert.deepEqual(submissions, [
		["B", "두 번째 탭"],
		["A", "첫 번째 탭"],
	]);
	await call("navigate", { url: url + "/B" });
	await call("click", { x: 180, y: 195 }, true);
	await shot();
	if (target === "iris") {
		const state = await call("iris_panel", { surface: "panel" });
		assert.equal(state.surface, "panel");
		assert.equal(state.panelMatchesPage, true);
		await call("navigate", { url: url + "/C" }, true);
		await call("type", { text: "no snapshot" }, true);
		await shot();
		const pick = label => ({x:205, y:label === "페이지 읽기와 조작" ? 102 : 181, label});
		await call("select_option", pick("unknown"), true);
		for (const label of ["현재 화면 보고 답하기", "탭의 동영상 장면 비교", "내 Mac의 MP4 분석", "페이지 읽기와 조작"]) {
			const {x,y} = pick(label);
			assert((await call("list_options",{x,y})).labels.includes(label));
			await call("select_option", pick(label));
			await shot();
		}
		await call("click", { x: 90, y: 270 });
		await shot();
		await call("compose", { text: "한" });
		await shot();
		await call("compose", { text: "" });
		await shot();
		await call("click", { x: state.width + 1, y: 10 }, true);
		await call("type", { text: "고스트데스크 검증 734" });
		await shot();
		await call("iris_panel", { surface: "page" });
		await call("click", { x: 100, y: 160 }, true);
		assert.equal((await shot()).tabs.find((t) => t.selected).id, second);
		await call("iris_panel", { surface: "panel" });
		assert.equal((await shot()).panelMatchesPage, true);
		await call("iris_panel", { surface: "page" });
		for (const view of ["home","overview"]) {
			await call("iris_workspace", {view});
			await call("click",{x:20,y:20},true);
			const current = (await shot()).tabs.find(t => t.selected);
			assert.equal(current.origin, "iris-workspace");
			assert.match(current.title, view==="home" ? /새 탭/ : /공간/);
		}
		await call("select_tab", { id: second });
		await shot();
	} else {
		await call("iris_panel", { surface: "panel" }, true);
		await call("iris_workspace", {view:"home"}, true);
	}
	if (process.argv.includes("--public")) {
		await call("navigate", { url: "https://docs.python.org/3/" });
		assert.match((await shot()).tabs.find((t) => t.selected).title, /Python/i);
	}
} finally {
	try {
		const stop = await call("stop");
		assert(stop.stopped && stop.profileRemoved);
		await call("tabs", {}, true);
		await call("snapshot", {}, true);
	} finally {
		p.stdin.end();
		server.close();
		server.closeAllConnections();
	}
}
