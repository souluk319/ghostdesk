---
name: ghostdesk
description: Use GhostDesk to test a local macOS app in the background on a temporary virtual display while the user keeps working.
---

Use only when the user asks to test an app. Call doctor, then start with the requested target. Tell the user that native windows can appear briefly on their main display. Use snapshot to locate controls in points and verify each action with a fresh snapshot. A delivered event alone proves nothing. For TextEdit use command=true for drag selection. Use only test data. The display shares the login session. Never enter credentials, interact with unrelated windows, approve permissions, or fall back to global input. Stop if the user takes over. Call stop in a finally step even after failures. Report what visibly changed and anything unverified.

- textedit creates a disposable text document. Check selectionLengths in status after dragging.
- native opens only the user's preconfigured app. It shares its normal data. Use press on an unambiguous button label. Don't set up or edit the user's allowlist yourself.
- productfilm uses a disposable profile. Drop an approved fixture into the empty preview. Use type after clicking an editable field. Use choose only for the HTML image upload. Native file dialogs are unsupported.
- Do not use these tools for user accounts, sensitive files or irreversible changes. A screenshot can be sent to the model. Never persist user screenshots to the repository.
