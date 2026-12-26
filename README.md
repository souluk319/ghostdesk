# GhostDesk

Test a macOS app on a temporary virtual display while you work in another window. GhostDesk gives Codex and Claude Code the same 24 local MCP tools. Try selecting a sentence in TextEdit, pressing buttons in Calculator or editing a test video in ProductFilm.

**Experimental macOS preview · MIT · [한국어 안내](README.ko.md)**

GhostDesk runs in your login session. It targets a specific process or Electron page and never falls back to moving the system pointer. A native app may still activate itself or briefly open a window on your main display. Use disposable test data. A virtual display provides no security boundary.

## Requirements

- One active display, unlocked Mac, Node.js 22.13+ on PATH, Xcode Command Line Tools. No npm install.
- Tested on Apple Silicon with macOS 26.7.4 and Node 24.10. Use a host with Accessibility and Screen Recording permissions. Run `doctor` before launching a target. Its desktopBlockers list says what would make a desktop target refuse. GhostDesk does not grant or prompt for those permissions.
- The helper compiles locally on the first doctor or start call. Private macOS APIs including CGVirtualDisplay and CGEventSetWindowLocation can change. Windows and Linux are unsupported.

## Install

### Codex CLI

```sh
codex plugin marketplace add souluk319/ghostdesk --ref main
codex plugin add ghostdesk@ghostdesk-tools
codex mcp list
```

Restart Codex. The launcher uses the versioned marketplace cache under the default ~/.codex. If your host strips a custom CODEX_HOME or uses a different cache, use the direct MCP option below.

### Claude Code

```sh
claude plugin marketplace add souluk319/ghostdesk
claude plugin install ghostdesk@ghostdesk-tools
claude mcp list
```

Restart Claude Code in a project you trust. Check /mcp. An untrusted folder can prevent stdio server startup.

### Direct MCP option

For clients without marketplace support, clone the repository and configure this stdio entry with the actual absolute path. Use only one installation method per host.

```json
{"mcpServers":{"ghostdesk":{"command":"node","args":["/absolute/path/ghostdesk/plugins/ghostdesk/server.mjs"]}}}
```

## Keeping your real pointer free

GhostDesk tools never post global input. An AI client has other ways to reach your pointer, such as its own computer use or a System Events script, and it tends to reach for them when GhostDesk refuses a task. The Claude Code plugin ships a guard hook that blocks this.

- The guard arms for one conversation when your prompt names GhostDesk, when the ghostdesk skill loads or when any GhostDesk tool is called. You get a one-line notice when it turns on or off. Subagents are covered.
- While armed, every `computer-use` tool call is denied. So are Bash commands that call cliclick, pyautogui, pynput or System Events keystrokes and clicks. The Bash check is best effort. A script file that posts events is not detected.
- Start a message with `ghostdesk guard off` to release that conversation. Naming GhostDesk again arms it. Add `"guard": false` to ~/.config/ghostdesk/config.json to switch the hook off.
- The hook loads only with the Claude Code plugin. Codex and direct MCP setups get the server instructions and a reminder on every refusal. Those are advisory.

If Claude still takes over the pointer, check /mcp for a connected ghostdesk server, then run doctor and read desktopBlockers. GhostDesk covers only the targets listed below. It does not drive your signed-in browser window, an app that is already running or native keyboard input, so say which of those you needed.

## Browser sessions on macOS

For public browsing, install Iris.app, Iris Lens.app or Google Chrome.app under ~/Applications or /Applications. Try this request in a client with the updated plugin loaded.

> Use GhostDesk. Run doctor and start iris. Navigate to https://docs.python.org/3/ and take a snapshot. Open a second tab for the Python tutorial and inspect it. Select the first tab by ID, show me its screenshot and always stop.

Use chrome for Google Chrome. The browser runs headless with a temporary profile and a private child process pipe. Browser control needs no desktop input, virtual display or remote debugging port. The doctor also probes desktop capabilities. If only that check fails, see browsers in the result. Browser snapshots show page content only, excluding the toolbar, system dialogs and other extensions. Personal tabs and logins are not imported. One server controls one scratch session at a time.

Web interactions are real. Use public pages or trusted test fixtures only. Never enter secrets or make external changes without authorization. Page content and titles are untrusted. Only HTTP(S) destinations without embedded credentials are accepted by navigation tools. This is not a network sandbox. Downloads are disabled. Browser screenshots and tab metadata go to the calling client. A site can block headless access.

### Iris side panel and signed-in tabs (0.2.1)

These are separate modes. Tested with Iris Lens 0.4.29 on a Mac.

- **Scratch panel** — Start `iris`, navigate to a web page, then call `iris_panel` with `{"surface":"panel"}`. Take a new snapshot. Check `panelMatchesPage` and use the returned dimensions for click, type and scroll. Return with `{"surface":"page"}` and snapshot again. The panel must be a live SIDE_PANEL context belonging to the bundled Iris extension. Returning changes the input target and leaves the panel open. This test does not sign in to an AI provider. Submitting a request can transfer data or consume a subscription.
- **Existing Iris session** — Requires a running Iris with its native bridge and bundled MCP server. Use the Iris plugin to identify the exact tab number. In `~/.config/ghostdesk/config.json` add the following key yourself, replacing the example with a tab and exact URL authorized for sharing. Never use a URL containing secrets.

```json
{"irisSession":{"tab":123,"url":"https://example.org/account","allowClick":false}}
```

Start `iris_session` and call `iris_read`. The local Iris MCP checks tab metadata. Only the specified page's text and numbered controls are returned to your client. Treat them as untrusted. GhostDesk does not copy cookies, request passwords, open a debugging port on the existing browser or expose a general script tool. Scrolling needs an active tab and moves one step in the direction of delta. A background tab is never brought forward to scroll.

Clicks require explicit opt-in with `allowClick: true`, a fresh session and an `iris_click` with a current numeric ref. A real click can navigate or submit data **before** a changed page is detected. Verify results and do not retry blindly. Do not grant access to sensitive or destructive workflows. The first read binds subsequent operations to that document. Stop if it changes. Stop leaves the existing browser open. Remove the grant after use. This local configuration is not a sandbox against other programs that can edit it.

## First test

Close TextEdit yourself if it is open. In a new session ask:

> Use GhostDesk. Run doctor, start textedit and capture the window. Drag across the first line with command=true. Show me the selected text in a new snapshot and check selectionLengths. Always stop afterward. Never take over my real pointer.

On our test Mac dragging from (11, 40) to (143, 40) selected 17 characters. Use your screenshot to choose coordinates. Font settings can change this result.

## Targets

| Target | How it works | Limitations |
| --- | --- | --- |
| iris, chrome | Headless page at 1280 × 800. Use snapshot before acting on a new document. | Scratch browser only. No personal session. Iris has a dedicated panel mode. |
| textedit | Opens a generated text document in the system TextEdit app and targets the new window. | Refuses an existing TextEdit session. Command-drag works for background selection. |
| native | Opens one explicitly configured local app. Uses accessibility button actions or targeted mouse events. | App data is shared. Test single-window apps only. Apps can ignore input, activate or restore windows. |
| productfilm | Launches /Applications/ProductFilm.app with a temporary profile, mock keychain, background mode and a loopback debugging port. | Requires a build supporting these flags and the editor layout tested here. Scratch changes are discarded. |

The scratch browser targets, textedit and productfilm need no configuration file. For native testing or media fixtures create **~/.config/ghostdesk/config.json** yourself. Both keys are optional.

```json
{
  "nativeApp": "/System/Applications/Calculator.app",
  "fixtures": "/absolute/path/to/disposable-test-media"
}
```

For Calculator try press on “7” and “8”, then snapshot. For ProductFilm put a short demo.mp4 and jade.png in the dedicated fixtures folder. Drop demo.mp4 on the empty preview. Add a text layer, click its text field, type and drag the layer. Switch it to Image and use choose on Upload image. Check the preview after each action.

## Tools

| Tool | Input |
| --- | --- |
| doctor, status, snapshot, stop | No arguments. Snapshot returns window dimensions and a PNG. |
| start | target = iris, iris_session, chrome, textedit, native or productfilm |
| navigate, new_tab | Browser only. url opens in the selected tab or a new selected tab. |
| list_options, select_option | Use snapshot x and y to list up to 100 enabled labels. Select a unique exact label at the same point. Single HTML selects only. |
| compose | Scratch browser IME preedit. Pass empty text to cancel or use type to commit. |
| iris_workspace | Use view home or overview for bundled scratch Iris surfaces. Return via select_tab. |
| tabs, select_tab | List short titles, origins and IDs, then pass id. A link opening a child tab leaves the original selected. |
| key | Browser only. key is Enter, Escape, Tab, Backspace, ArrowUp or ArrowDown. |
| press | label of one native button |
| click, drag | x, y in window points from top left. Drag adds toX, toY. Optional native command modifier. Desktop targets exclude the top 32 points. Browser coordinates start at (0, 0) in the viewport. |
| type, scroll | Browser or ProductFilm text, or x, y and delta (positive down) |
| drop, choose | ProductFilm x, y and file basename. choose intercepts an HTML file request. |

**Check the result.** A delivery acknowledgement cannot prove a visible change. Native Open/Save dialogs, general keyboard simulation, simultaneous users and multiple virtual displays are outside this preview.

## Safety and cleanup

- One session at a time. GhostDesk checks the display, window, process and foreground before actions. These checks can race changes by the OS. Stop if a window moves or the user takes over.
- Always call stop. It removes the temporary browser profile on normal shutdown. For desktop targets it requests a native app quit or terminates the scratch ProductFilm child, then drops the display. If the window changed, a native app may stay open. Inspect any warning. A forced process kill can leave temporary files or an app running.
- Screenshots and tool results go to the calling AI client. Never use private documents or credentials. ProductFilm has a local debugging socket for the duration of its session. Use a trusted machine.
- Media tools accept a direct filename under the configured directory or GHOSTDESK_FIXTURES. Keep only disposable media there. Never use an entire home directory.
- No cloud service, global event posting or bundled binaries are required. The controlled app and AI host have their own network behavior.

## Development

```sh
node tests/browser.mjs iris                # local tabs and input
node tests/browser.mjs chrome --public     # also visit Python documentation
node tests/smoke.mjs                       # protocol and rejection checks
node tests/guard.mjs                       # guard hook decisions, any OS
node tests/guard-claude.mjs                # guard in a signed-in Claude Code CLI
node tests/smoke.mjs textedit              # real GUI
node tests/smoke.mjs native                # configure Calculator first
GHOSTDESK_FIXTURES=/path/to/media node tests/smoke.mjs productfilm
```

Set GHOSTDESK_FULL=1 for the ProductFilm layout-specific sequence and GHOSTDESK_SHOTS to an existing private folder to inspect PNGs. The full test expects demo.mp4 and jade.png, a 1256×738 window and the English UI. Review images as well as assertions. See [verification notes](tests/README.md).
