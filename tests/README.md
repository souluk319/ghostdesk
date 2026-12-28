# Preview verification

The smoke client launches the actual stdio server, negotiates MCP, checks tool discovery, rejects unknown targets, PID overrides and incomplete drags, then optionally exercises one local app. No AI account is needed.

On macOS 26.7.4, Apple Silicon, Node 24.10, the following were observed during development:

- TextEdit selected 17 characters from a generated document using window-local Command-drag. An earlier run with restored documents failed the single-window check. The launcher now requests a fresh document without restoration.
- Calculator showed 78 after two targeted accessibility presses. Set nativeApp to the system Calculator before running the native smoke.
- ProductFilm 0.1.0 opened a 12-second MP4 in a scratch profile, displayed the typed title, scrolled its inspector, moved the title in the preview and displayed the chosen PNG. A startup race initially dropped media on the splash screen. The adapter now checks for the empty preview and verifies a filename appears.
- A separate local observer sampled foreground process, focused window, focused accessibility element and pointer position 3,052 times during a serial run of these three tests. No differences were observed. This was a stationary-pointer experiment, not a simultaneous typing benchmark. A polling observer can miss short changes.

The tests check protocol responses, screenshots, selected lengths and cleanup. Inspect the screenshots to judge visual correctness. A delivered event can have no effect. A separate AppKit prototype opened a native sheet in a known folder, but TextEdit's native Open window appeared on the primary screen. General native file dialogs are therefore excluded.

The two marketplaces package the same plugin folder. When changing version, update both manifests, the MCP initialization response and the Codex cache path together. Reinstall into a fresh client profile for packaging tests.

## Multi-window native app

On macOS 26.7.4, Cubase 16.0.5 was started, given a disposable project copy, and driven only through the stdio server. Startup took 20 to 23 seconds. It followed the Hub, two alerts, the project window, an export dialog and the save panel. menu and save_as exported a selected track to a new 231,897-byte Track Archive. Calls without a save panel, with a missing folder, a relative path, an existing file or an unknown menu item were refused. Mute in the mixer changed on screen. Dragging a mixer fader had no effect. stop kept the display while Cubase asked about unsaved changes, then closed after the answer. A foreground observer saw no change during the 85-second export run. Key presses did not open the save panel's folder field, so save_as uses accessibility only. Only one app, one Mac and column view were tested.

In 0.3.0 native_running borrowed a Cubase that was already open while a full-screen app stayed in front on the same display. Two exports in a row left the project window frame unchanged. A Cubase that had never been in front kept its export command disabled until the margin below its title bar was clicked. After the last dialog closed it reported no window at all from another Space. The fallback lookup for that case was tested by forcing it, not in a complete export behind a full-screen app. Run `node tests/smoke.mjs native_running` with Calculator configured and already open in the background.

## Native input

`node tests/native.mjs` builds a small app that logs the input it receives, plus an observer, and drives the app only through the stdio server. It needs no config. For the main window and a floating panel it checks a double-click, a key, a 40-pixel scroll, a relative 50-point drag, mixed Latin and Korean text, Enter and refusal of a password field. It then opens another window from the menu. The observer fails the run if any window of the app appears on the main display.

On macOS 26.7.4 it passed twice in a row on the final code, with about 2,300 samples each, no window on the main display and no foreground change. A sample can miss a frame. On 28 December 2026 Cubase 16.0.10 ran in a native session with a disposable project copy, driven only through the stdio server: it opened the project with open_file, answered the Missing Ports dialog, scrolled, moved a fader, opened Omnisphere, searched for a patch, loaded it with a double-click, played, and closed without saving. In earlier runs that day the project window was on the main display for about a second while Cubase was busy loading. Exposure was not measured in the last run. The view window was then tried on Cubase with posted events standing in for the user: it opened and closed Omnisphere, opened a track's context menu and listed Cubase's menus. Cubase ends a drag when no real mouse button is down, so an agent drag is now one quick move: 12 of 12 fader drags ended within a pixel. A real drag by hand, menu commands chosen by hand and Korean composition in the view were not tested, because that needs the real pointer or the window in front. Cubase stops drawing plug-in windows in the background, so the test panel does the same. In native_running, windows that open later are not moved until snapshot. The view leaves out the menu bar of the virtual display and the windows of other regular apps, since macOS showed another app's name and window there. In later runs that day a window opened late by the test app was seen on the main display in one sample of about 3,500, in three of four runs, on both 0.5.0 and 0.5.1. That is not fixed. The TextEdit smoke failed with "Expected one new window" on this Mac on both 0.3.0 and 0.4.0 while a remote desktop app was in front. The cause is not known.

## Retina display

Since 0.5.3 the virtual display is Retina, and snapshot scales its picture to the window's size in points. The native and smoke tests compare the two sizes. On 28 December 2026 a separate script found the edges of the test app's pad in the picture and clicked by them: five clicks inside arrived, four clicks 3 points outside did not.

## Headless web pages

Run `node tests/browser.mjs iris` or `node tests/browser.mjs chrome` on a Mac with the corresponding application installed. To check a Lensbow or Iris build that is not installed, set GHOSTDESK_IRIS_APP to the full path of its .app. The default test uses a disposable local web server. Add `--public` to navigate to the Python documentation. Set GHOSTDESK_SHOTS to an existing private folder to inspect the viewport before and after each action.

The stdio test opens two pages with the same title and origin. It checks exactly one Korean submission per tab, a third page opened by a link, scrolling, return to the previous tab, rejection of unknown IDs and input without a fresh snapshot after navigation, and clean shutdown. The fixture uses disposable data. No Playwright installation or user account is needed.

On the test Mac, Iris (Chromium 160) and Chrome 159 completed this sequence. A separate foreground observer sampled 800 times with no change to the foreground application or pointer position. This was a stationary test. It does not measure typing concurrently or test browser toolbar and side panel controls.

## Iris 0.2.1 integration

The Iris browser test also switches to a verified SIDE_PANEL context, checks the selected tab, rejects stale coordinates, types Korean into the question field and returns to the page. Inspect the panel screenshots. It does not submit a question to a provider.

Run `node tests/iris-session.mjs` with Iris Lens installed. This creates a separate browser owner and a local HTTP site with a disposable session cookie. A second process reuses the signed-in document through the installed Iris MCP. The test checks absent grants, address mismatch, reference gating, inactive tab handling, click, scroll, same-URL reload rejection and browser survival. No personal account is used.
