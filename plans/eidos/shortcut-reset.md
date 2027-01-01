# Reset All Shortcuts confirmation · QUI-765

The inactive [Shortcuts pane](shortcut-controls.md) requests confirmation
when someone chooses **Reset All Shortcuts…** with custom bindings present.
The owner opens one [ShortcutReset](../../platforms/desktop/settings-view/src/confirmation.rs)
dialog under a fresh session. The scope is the entire platform catalog even
when the pane shows filtered results. The view has no access to bindings or
storage. The owner must recheck authority and current overrides before acting.

Use the [shared confirmation envelope](profile-removal.md) with a maximum
size of 64 KiB. The JSON object requires version 1, a matching canonical
uppercase UUID in `session`, `style` equal to `mac` or `windows` and `name`
equal to the empty string. Reject extra fields. The trusted mount API selects
the operation. Bind each reply to the specific pending session.

Both layouts ask **Reset all shortcuts?** and explain that custom keyboard
bindings will be replaced with Aven’s defaults. Cancel receives the initial
focus request. Only **Reset Shortcuts** sends `1|SESSION|confirm`. Cancel and
native dismissal send `1|SESSION|cancel`. The dialog ignores backdrop clicks
and replies at most once. Drop its handle to withdraw it silently on teardown
or loss of access. Layout, scrolling and motion follow the shared Eidos dialog.

Reviewed Aven `1976b449` on 1 January 2027 UTC using
[Mac ShortcutSettings](../../platforms/macos/Sources/AvenUI/ShortcutSettings.swift),
[Windows ShortcutSettings](../../platforms/windows/WinUI/ShortcutSettings.h)
and [UI behavior](../../docs/UI_BEHAVIOR.md).
[Synthetic tests](../../platforms/desktop/settings-view/tests/confirmation.rs)
cover both styles, wording, focus request, dismissal, replay, withdrawal and
invalid frames. Native keyboard activation, focus restoration, screen readers,
motion and visual parity remain unverified.
