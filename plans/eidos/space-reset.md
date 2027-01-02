# QUI-599 · Reset pins in the invoked Space

[DesktopSpaceReset](../../core/Sources/AvenCoreDesktopBridge/DesktopSpaceReset.swift)
is an inactive Spaces Manager binding for QUI-197. It adds no product route,
window, service or exported ABI.

## Ownership and decisions

Retain one owner per regular window on the workspace executor. Use the
invoked column's Space ID, workspace and row revisions. The native host
must supply fresh context before each presentation and answer. Rotate the
opening ID on dismissal, replacement or loss of authority, including away
and back. Require the regular foreground owner, prompt capability and no
Glance, private or detached mode, sealing or competing native operation.
Keep the native busy guard across consent and unload. Include the ordered
live pages for each pin and Essential across windows, including previews.
Use unique page IDs and document identities that change even on same-URL
replacement. Supply an empty list only for a verified sleeping row.

Call `begin` once, then use `request` to read the current prompt. Display
each request once and return that same object to `answer`. The first
decision names the addressed Space and must warn about unsaved changes.
Cancellation includes Escape and presentation failure. After consent,
`ClosePreflight` sequences the live documents. An old answer cannot
advance or cancel a newer prompt. Reentrant bridge visitor reads and
answers do nothing. Resume after the visitor returns. Call `dismiss`
when withdrawing the current opening and discard any outstanding prompts.

The binding validates the reset batch before and during consent. It reserves
no workspace plan during native calls. After final approval it prepares and
finishes the existing reset synchronously. A competing source plan blocks
the action and remains untouched. Only a committed result authorizes native
retirement of the corresponding pages. Leave sleeping rows asleep. Release
native guards on every exit. No step activates the addressed Space. The
existing transaction may deselect retired documents in other windows.

## Basis and verification

Reviewed 31 December 2026 at Aven `f1cde62f` against [UI behavior](../../docs/UI_BEHAVIOR.md),
[design](../../DESIGN.md) and these Aven sources.

- [Windows manager](../../platforms/windows/chromium/spaces_manager_native.h)
  uses the invoked column for a manager request. Its shortcut requires
  the current column. It prepares before showing the destructive prompt.
- [Mac commands](../../core/Sources/AvenCore/BrowserCommands.swift) take pins
  from the current Space. [AvenStore](../../platforms/macos/Sources/AvenKit/AvenStore.swift)
  confirms live pages and previews through [ClosePreflight](../../core/Sources/AvenCore/BrowserClose.swift).
  This binding leaves that route unchanged.
- [Manager revisions](../../core/Sources/AvenCoreDesktopBridge/DesktopSpacesManager.swift),
  [batch validation](../../core/Sources/AvenCoreDesktopBridge/DesktopSidebarSelection.swift)
  and [Space transactions](../../core/Sources/AvenCoreDesktopBridge/DesktopSpaceTransactions.swift)
  supply shared availability, conflict detection and atomic reset behavior.

With Swift 6.3.3 and local Custos `b0ffc57d`,
`swift test --scratch-path .local/swift-build --disable-automatic-resolution -j 4 -Xswiftc -gnone --filter DesktopSpaceResetTests`
passed seven [synthetic tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopSpaceResetTests.swift).
These use disposable workspace files. Neither client is connected. Live
document enumeration, prompt delivery, focus recovery, cross-window guards,
native page retirement and UI parity remain unverified.
