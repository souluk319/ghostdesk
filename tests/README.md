# Preview verification

The smoke client launches the actual stdio server, negotiates MCP, checks tool discovery, rejects unknown targets, PID overrides and incomplete drags, then optionally exercises one local app. No AI account is needed.

On macOS 26.7.4, Apple Silicon, Node 24.10, the following were observed during development:

- TextEdit selected 17 characters from a generated document using window-local Command-drag. An earlier run with restored documents failed the single-window check. The launcher now requests a fresh document without restoration.
- Calculator showed 78 after two targeted accessibility presses. Set nativeApp to the system Calculator before running the native smoke.
- ProductFilm 0.1.0 opened a 12-second MP4 in a scratch profile, displayed the typed title, scrolled its inspector, moved the title in the preview and displayed the chosen PNG. A startup race initially dropped media on the splash screen. The adapter now checks for the empty preview and verifies a filename appears.
- A separate local observer sampled foreground process, focused window, focused accessibility element and pointer position 3,052 times during a serial run of these three tests. No differences were observed. This was a stationary-pointer experiment, not a simultaneous typing benchmark. A polling observer can miss short changes.

The tests check protocol responses, screenshots, selected lengths and cleanup. Inspect the screenshots to judge visual correctness. A delivered event can have no effect. A separate AppKit prototype opened a native sheet in a known folder, but TextEdit's native Open window appeared on the primary screen. General native file dialogs are therefore excluded.

The two marketplaces package the same plugin folder. When changing version, update both manifests, the MCP initialization response and the Codex cache path together. Reinstall into a fresh client profile for packaging tests.
