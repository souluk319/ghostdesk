# Preview verification

The smoke client launches the actual stdio server, negotiates MCP, checks tool discovery, rejects unknown targets, PID overrides and incomplete drags, then optionally exercises one local app. No AI account is needed.

On macOS 26.7.4, Apple Silicon, Node 24.10, the following were observed during development:

- TextEdit selected 17 characters from a generated document using window-local Command-drag. An earlier run with restored documents failed the single-window check. The launcher now requests a fresh document without restoration.
- Calculator showed 78 after two targeted accessibility presses. Set nativeApp to the system Calculator before running the native smoke.
- ProductFilm 0.1.0 opened a 12-second MP4 in a scratch profile, displayed the typed title, scrolled its inspector, moved the title in the preview and displayed the chosen PNG. A startup race initially dropped media on the splash screen. The adapter now checks for the empty preview and verifies a filename appears.
- A separate local observer sampled foreground process, focused window, focused accessibility element and pointer position 3,052 times during a serial run of these three tests. No differences were observed. This was a stationary-pointer experiment, not a simultaneous typing benchmark. A polling observer can miss short changes.

The tests check protocol responses, screenshots, selected lengths and cleanup. Inspect the screenshots to judge visual correctness. A delivered event can have no effect. A separate AppKit prototype opened a native sheet in a known folder, but TextEdit's native Open window appeared on the primary screen. General native file dialogs are therefore excluded.

The two marketplaces package the same plugin folder. When changing version, update both manifests, the MCP initialization response and the Codex cache path together. Reinstall into a fresh client profile for packaging tests.

## Headless web pages

Run `node tests/browser.mjs iris` or `node tests/browser.mjs chrome` on a Mac with the corresponding application installed. The default test uses a disposable local web server. Add `--public` to navigate to the Python documentation. Set GHOSTDESK_SHOTS to an existing private folder to inspect the viewport before and after each action.

The stdio test opens two pages with the same title and origin. It checks exactly one Korean submission per tab, a third page opened by a link, scrolling, return to the previous tab, rejection of unknown IDs and input without a fresh snapshot after navigation, and clean shutdown. The fixture uses disposable data. No Playwright installation or user account is needed.

On the test Mac, Iris (Chromium 160) and Chrome 159 completed this sequence. A separate foreground observer sampled 800 times with no change to the foreground application or pointer position. This was a stationary test. It does not measure typing concurrently or test browser toolbar and side panel controls.

## Iris 0.2.1 integration

The Iris browser test also switches to a verified SIDE_PANEL context, checks the selected tab, rejects stale coordinates, types Korean into the question field and returns to the page. Inspect the panel screenshots. It does not submit a question to a provider.

Run `node tests/iris-session.mjs` with Iris Lens installed. This creates a separate browser owner and a local HTTP site with a disposable session cookie. A second process reuses the signed-in document through the installed Iris MCP. The test checks absent grants, address mismatch, reference gating, inactive tab handling, click, scroll, same-URL reload rejection and browser survival. No personal account is used.

## Input guard

Run `node tests/guard.mjs` on any OS. It feeds the shipped hook the JSON that Claude Code sends and checks arming by prompt, tool and skill, denial of real-input tools and scripted input, release, isolation between conversations, the off switch and the shipped matcher. No AI account is needed.

`node tests/guard-claude.mjs` drives a signed-in Claude Code CLI in print mode with the plugin folder and a stand-in server named remote-devices. It spends six short Haiku turns. On Linux with Claude Code 2.1.358 and Node 22.24 the following were observed:

- Before GhostDesk was named or used, the stand-in click returned its result.
- After one doctor call in the same conversation, the click was denied by the PreToolUse hook and never reached the stand-in. A Bash command containing cliclick was denied too. In a separate run a subagent's Bash call was denied the same way.
- A prompt naming GhostDesk received the guard notice. The model made no real-input call. The user notice arrived as an informational message reading "UserPromptSubmit says: GhostDesk guard on".
- After `ghostdesk guard off` the click returned its result again.

A model can also decline on the server instructions alone, so the script only requires that no call reaches the stand-in. Claude Code reserves the computer-use server name and does not load that server in print mode. The built-in server was therefore not exercised. The guard matches its tools by the `mcp__computer-use__` prefix. Confirm on a Mac in an interactive session by naming GhostDesk and then asking for a computer use click. Nothing here was run on macOS.

In the same Linux container `node tests/browser.mjs chrome` also completed against Chromium 159, using a platform shim and a stand-in app path kept outside the repository. That machine has no display or pointer.
