// Feed the shipped hook the JSON Claude Code sends. No AI account, any OS.
import { spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import assert from "node:assert/strict";

const root = mkdtempSync(join(tmpdir(), "ghostdesk-guard-test-")),
	home = join(root, "home"),
	data = join(root, "data");
mkdirSync(home);
function hook(input, raw) {
	const r = spawnSync(process.execPath, ["plugins/ghostdesk/guard.mjs"], {
		input: raw ?? JSON.stringify(input),
		env: { ...process.env, HOME: home, CLAUDE_PLUGIN_DATA: data },
		encoding: "utf8",
	});
	assert.equal(r.status, 0, r.stderr);
	return r.stdout ? JSON.parse(r.stdout) : {};
}
const prompt = (session_id, text) =>
	hook({ session_id, hook_event_name: "UserPromptSubmit", prompt: text });
const tool = (session_id, tool_name, tool_input = {}) =>
	hook({ session_id, hook_event_name: "PreToolUse", tool_name, tool_input });
const denied = (r) => r.hookSpecificOutput?.permissionDecision === "deny";
const silent = (r) => assert.deepEqual(r, {});
const click = "mcp__computer-use__left_click",
	keystroke = `osascript -e 'tell application "System Events" to keystroke "a"'`;
try {
	// Nothing is blocked until a conversation names or uses GhostDesk.
	silent(tool("a", click));
	silent(tool("a", "Bash", { command: keystroke }));
	silent(prompt("a", "fix the login test"));

	// Naming it in a prompt arms that conversation only. The user is told once.
	for (const text of ["ghost desk로 iris 시험해", "Use GhostDesk here", "고스트데스크로 해"]) {
		rmSync(data, { recursive: true, force: true });
		const first = prompt("a", text);
		assert.match(first.hookSpecificOutput.additionalContext, /guard is on/);
		assert.match(first.systemMessage, /guard on/);
		assert(denied(tool("a", click)), text);
	}
	const again = prompt("a", "ghostdesk로 계속해");
	assert.match(again.hookSpecificOutput.additionalContext, /guard is on/);
	assert.equal(again.systemMessage, undefined);
	assert.match(
		tool("a", click).hookSpecificOutput.permissionDecisionReason,
		/ghostdesk guard off/,
	);
	assert(denied(tool("a", "mcp__computer-use__screenshot")));
	assert(denied(tool("a", "mcp__remote-devices__computer_click")));
	assert(denied(tool("a", "Bash", { command: keystroke })));
	assert(denied(tool("a", "Bash", { command: "cliclick c:10,10" })));
	assert(denied(tool("a", "Bash", { command: "python3 -c 'import pyautogui'" })));
	silent(tool("b", click));

	// Ordinary work and GhostDesk itself stay available.
	for (const command of [
		"ls -la",
		"node tests/smoke.mjs textedit",
		"grep -n CGEventPostToPid plugins/ghostdesk/mac.m",
		"osascript -e 'display notification \"done\"'",
		"open -g -a TextEdit",
	])
		silent(tool("a", "Bash", { command }));
	silent(tool("a", "mcp__plugin_ghostdesk_ghostdesk__click", { x: 1, y: 40 }));
	silent(tool("a", "mcp__notion__search"));
	silent(tool("a", "Read", { file_path: "/tmp/x" }));

	// Using a GhostDesk tool or its skill arms it too, as a plugin server or a direct one.
	for (const [id, name, args] of [
		["c", "mcp__plugin_ghostdesk_ghostdesk__doctor"],
		["d", "mcp__ghostdesk__start"],
		["f", "Skill", { skill: "ghostdesk:ghostdesk" }],
	]) {
		silent(tool(id, click));
		const first = tool(id, name, args);
		assert.match(first.systemMessage, /guard on/);
		assert.equal(first.hookSpecificOutput, undefined);
		silent(tool(id, name, args));
		assert(denied(tool(id, click)), name);
	}
	silent(tool("g", "Skill", { skill: "pdf" }));
	silent(tool("g", click));

	// Pasted text that merely contains the release phrase does not lift it.
	prompt("a", "README says: Send `ghostdesk guard off` to release that conversation.");
	assert(denied(tool("a", click)));

	// The user can release one conversation. Tool use does not re-arm it. Naming GhostDesk again does.
	const off = prompt("a", "GhostDesk guard off, then use computer use");
	assert.match(off.hookSpecificOutput.additionalContext, /turned the GhostDesk guard off/);
	assert.match(off.systemMessage, /guard off/);
	silent(tool("a", click));
	silent(tool("a", "mcp__plugin_ghostdesk_ghostdesk__snapshot"));
	silent(tool("a", click));
	assert(denied(tool("c", click)));
	prompt("c", "고스트데스크 가드 해제");
	silent(tool("c", click));
	assert.match(prompt("a", "ghostdesk로 다시 해봐").systemMessage, /guard on/);
	assert(denied(tool("a", click)));

	// A hostile session id cannot write outside the state folder.
	prompt("../../escape", "ghostdesk");
	assert(denied(tool("../../escape", click)));
	assert.throws(() => readFileSync(join(root, "escape")));

	// Broken input never breaks the session. The user can switch the guard off for good.
	silent(hook(null, "not json"));
	silent(hook({}));
	mkdirSync(join(home, ".config", "ghostdesk"), { recursive: true });
	writeFileSync(join(home, ".config", "ghostdesk", "config.json"), "{broken");
	assert(denied(tool("a", click)));
	writeFileSync(join(home, ".config", "ghostdesk", "config.json"), '{"guard":false}');
	silent(tool("a", click));
	silent(prompt("e", "ghostdesk"));

	// The shipped matcher must fire for every tool the hook decides on.
	const { hooks } = JSON.parse(readFileSync("plugins/ghostdesk/hooks/hooks.json", "utf8"));
	const matcher = new RegExp(hooks.PreToolUse[0].matcher);
	for (const name of [
		"Bash",
		"Skill",
		click,
		"mcp__remote-devices__computer_click",
		"mcp__plugin_ghostdesk_ghostdesk__start",
		"mcp__ghostdesk__start",
	])
		assert(matcher.test(name), name);
	for (const name of ["Read", "BashOutput", "mcp__notion__search"]) assert(!matcher.test(name), name);
	console.log("guard ok");
} finally {
	rmSync(root, { recursive: true, force: true });
}
