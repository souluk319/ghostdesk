// Claude Code hook. Once a conversation names or uses GhostDesk, the user's real
// pointer and keyboard stay off limits there until the user releases the guard.
import {
	mkdirSync,
	readFileSync,
	readdirSync,
	rmSync,
	statSync,
	writeFileSync,
} from "node:fs";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";

const ghostdesk = /^mcp__(plugin_ghostdesk_)?ghostdesk__/,
	realInput = /^mcp__(computer-use__|remote-devices__computer)/,
	named = /ghost[\s-]*desk|고스트\s*데스크/i,
	// Only as the first words of a message, so pasted text cannot lift the guard.
	release = /^\s*(ghost[\s-]*desk|고스트\s*데스크)\s*(guard|가드)\s*(off|해제)/i,
	// Best effort. A script file that posts events is not visible here.
	scripted = [
		/\bcliclick\b/,
		/System Events[\s\S]*\b(keystroke|key code|key down|key up|click)\b/i,
		/\b(pyautogui|pynput)\b/,
	];
const lift =
	" The user can lift this by starting a message with: ghostdesk guard off";
const armed =
	"GhostDesk guard is on for this conversation. The user asked for GhostDesk, so their real pointer, keyboard and screen stay untouched. Computer use and scripted global input are blocked. Use GhostDesk tools only. If GhostDesk cannot do the task, stop and say what is unsupported instead of finishing it another way." +
	lift;
const blocked =
	"Blocked by the GhostDesk guard. This conversation uses GhostDesk, so the user's real pointer and keyboard are off limits. Do not retry with computer use, System Events, cliclick or any other global input. Use GhostDesk tools, or stop and tell the user what GhostDesk cannot do." +
	lift;
const released =
	"The user turned the GhostDesk guard off for this conversation. Real pointer and keyboard control is no longer blocked. Naming GhostDesk again turns it back on.";
// Shown to the user, once per change.
const noticeOn =
		"GhostDesk guard on. Real mouse and keyboard control is blocked in this conversation. To lift it, start a message with: ghostdesk guard off",
	noticeOff = "GhostDesk guard off for this conversation.";

function disabled() {
	try {
		const file = join(homedir(), ".config", "ghostdesk", "config.json");
		return JSON.parse(readFileSync(file, "utf8")).guard === false;
	} catch {
		return false;
	}
}
let input;
try {
	input = JSON.parse(readFileSync(0, "utf8"));
} catch {
	process.exit(0);
}
if (disabled()) process.exit(0);
const dir = join(
		process.env.CLAUDE_PLUGIN_DATA || join(tmpdir(), "ghostdesk"),
		"guard",
	),
	file = join(
		dir,
		String(input.session_id || "unknown")
			.replace(/[^\w-]/g, "_")
			.slice(0, 100),
	);
function state() {
	try {
		return readFileSync(file, "utf8");
	} catch {
		return "";
	}
}
function set(value) {
	mkdirSync(dir, { recursive: true });
	writeFileSync(file, value);
	for (const name of readdirSync(dir)) {
		try {
			const old = join(dir, name);
			if (Date.now() - statSync(old).mtimeMs > 30 * 864e5) rmSync(old);
		} catch {
			/* Another session may have removed it. */
		}
	}
}
const reply = (o, systemMessage) =>
	process.stdout.write(
		JSON.stringify({
			...(systemMessage ? { systemMessage } : {}),
			...(o && {
				hookSpecificOutput: { hookEventName: input.hook_event_name, ...o },
			}),
		}),
	);
if (input.hook_event_name === "UserPromptSubmit") {
	const text = String(input.prompt ?? ""),
		was = state();
	if (release.test(text)) {
		set("off");
		reply({ additionalContext: released }, was !== "off" && noticeOff);
	} else if (named.test(text)) {
		set("on");
		reply({ additionalContext: armed }, was !== "on" && noticeOn);
	}
} else if (input.hook_event_name === "PreToolUse") {
	const name = String(input.tool_name ?? "");
	if (
		ghostdesk.test(name) ||
		(name === "Skill" && named.test(String(input.tool_input?.skill ?? "")))
	) {
		// An explicit release stays in force until the user names GhostDesk again.
		if (!state()) {
			set("on");
			reply(null, noticeOn);
		}
	} else if (
		state() === "on" &&
		(realInput.test(name) ||
			(name === "Bash" &&
				scripted.some((r) => r.test(String(input.tool_input?.command ?? "")))))
	)
		reply({ permissionDecision: "deny", permissionDecisionReason: blocked });
}
