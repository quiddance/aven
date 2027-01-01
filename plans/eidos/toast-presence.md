# Toast hover and keyboard focus · QUI-781

The inactive [desktop toast](../../platforms/desktop/desktop-view/src/toast.rs)
observes the existing outer row on both Mac and Windows. The pointer can
rest on the message, a button or the padding. Focus on either the action or
**Dismiss notification** counts as focus inside the row. Moving focus between
them keeps the hold. A passive message still has a dismiss button. Observing
the row adds no tab stop, focus request, animation or change to layout.

A dedicated callback for this window carries
`1|WINDOW|REVISION|TOKEN|hold|HOVERED|FOCUSED`. Each flag is exactly `0` or
`1`. The row reports the pair when it changes, including a final `0|0`
when both have left. Apply reports synchronously in order. The owner
must retire and clear the panel if it loses the transport. Only the
separate button callback can reject an event for retry. An idle new panel sends nothing. A hold leaves both
activation and dismissal available. A successful click consumes the panel.
A retired panel cannot send a hold, even if a refresh or dismissal happens
while a callback is queued.

Each replacement creates a new panel. The
[Swift owner](../../core/Sources/AvenCoreDesktopBridge/DesktopToastBinding.swift)
starts its expiry independently of the old panel. A fresh hover or focus
report can pause it. Expiry stays paused while either flag is set and restarts
with the full interval after both clear. The view owns no timer or destination.

## Evidence and limits

Reviewed Aven `95a9430b` on 2 January 2027, including
[ToastView.swift](../../platforms/macos/Sources/AvenUI/ToastView.swift),
[Toast.h](../../platforms/windows/WinUI/Toast.h) and
[UI behavior](../../docs/UI_BEHAVIOR.md). Eidos `11daab9` supplies the
container observers in `crates/eidos/src/focus.rs`.
[Synthetic tests](../../platforms/desktop/desktop-view/tests/toast.rs)
exercise hover events and focus snapshots, overlapping holds, button
transfers, replacement, clear and drop. Native tracking, including pointer
presence over a replacement without movement, keyboard traversal and
assistive technology remain unverified.
