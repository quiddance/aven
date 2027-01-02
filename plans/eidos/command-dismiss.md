# QUI-652 · Command backdrop dismissal

The inactive [window owner](../../core/Sources/AvenCoreDesktopBridge/DesktopWindowTransfer.swift)
accepts a backdrop dismissal only through
`consumeDismissal(_:state:bar:)`. The sorted [root envelope](window-frame.md)
uses kind `dismiss`. The exact ASCII payload is
`1|SESSION|OPENING|REVISION`. SESSION is the uppercase UUID for this command
opening. OPENING is its first desktop revision. REVISION is the current
command transfer revision. Both integers use unsigned decimal digits with
no padding. The outer revision remains the current desktop revision.

The caller serializes delivery on the owner thread. Dismissal requires
current access, window, Space, bar identity and command projection. The
[transfer](../../core/Sources/AvenCoreDesktopBridge/DesktopCommandTransfer.swift)
rechecks the displayed lookup and selection using the same validation as row
submission. Nested delivery during refresh or submission is rejected.
Success retires the opening once without executing a command. The host
then closes its presentation and sends a fresh frame with the bar absent.
A later reopening requires a new session, including when reusing the bar.
Generic event resolution never consumes a dismissal.

Reviewed on 31 December 2026 UTC against Aven `3498607d`, QUI-652,
[the command transfer](command-transfer.md) and [window owner](window-owner.md).
[Swift tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopCommandSubmissionTests.swift)
cover replay, reopening, wrong bar, malformed and stale events, changed
query and selection, access loss and reentrancy. Scoped lint and formatting
passed. The shared verification build passed all 308 Swift tests.
The [paired owner](../../tools/eidos-desktop-check/main.swift) and
[Rust peer](../../platforms/desktop/desktop-view/examples/find_exchange.rs)
exercised two openings with a refresh in each for both host layouts.
The peer forwarded exact dismissal bytes once per opening and the owner
refused duplicate and stale events. See [the shield](command-shield.md)
for native qualification limits. Production routes remain unchanged.
