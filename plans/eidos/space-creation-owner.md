# Regular New Space name form · QUI-770

[DesktopSpaceCreation](../../core/Sources/AvenCoreDesktopBridge/DesktopSpaceCreation.swift)
is an inactive owner for one regular browser window. It proposes a new
Space with an existing regular profile and a fixed symbol. It never saves,
changes the active Space, creates a profile, configures a VPN or starts
protection. Private and inline-profile flows remain in their native clients.

## Authority

Create a fresh scope with the actual window ID, chosen profile ID and a
new generation per opening. Keep the symbol on the owner. Check it with
`SpaceSymbols.accepts` and reject whitespace or control characters.
Replace the owner on a target or symbol change, including a return to an
earlier choice. The host must resample the scope, admission and availability
on its owner thread before presenting, validating or resolving. Retire
the card and its owner together on dismissal, replacement or access loss.

* On Mac, supply the store identity, current revision and workspace,
  private-window status and profile accessibility for this window. Advance
  the revision on workspace and access changes, including lock and unlock.
* On Windows, bind a weak `DesktopWorkspace`. Read the primary or live child
  snapshot with its workspace, row, context and access revisions. Reject a
  missing or closed window, a visit in progress or active authentication.

Both layouts require exactly one accessible profile with the chosen ID and
no protected Space for that profile, even when unlocked. The owner rechecks
this before dispatch and while waiting for a failed save. A changed authority
or profile permanently retires the opening.

## Draft and result

The trusted host chooses the New Space mount. The
[shared name editor](../../core/Sources/AvenCoreDesktopBridge/DesktopNameEditor.swift)
uses the [profile editor protocol](profile-editor-owner.md). A frame contains
only version 1, session UUID, positive revision, style, mode `create`, raw name
and failure flag. Initially the name is empty. No workspace or profile IDs,
symbols or purpose flags cross that boundary.

Validate every committed name on the displayed revision. Each current
edit invalidates its predecessor. The owner tries
[Workspace.createSpace](../../core/Sources/AvenCore/SpaceCreation.swift) on
a value copy and keeps only the resulting name, symbol and profile ID.
[Workspace.addSpace](../../core/Sources/AvenCore/WorkspaceCommands.swift)
trims the name and rejects an empty result. It allows repeated display
names. A positive ticket authorizes exactly one `1|SESSION|REVISION|save|TICKET`.
The matching `1|SESSION|REVISION|cancel` retires the opening. After submission,
only the exact failed save bytes can reopen the same raw draft under a new
revision. Retire after success. On lost authority, discard the view even if
validation simply returned no ticket.

Reviewed Aven `9d481cfe` on 1 January 2027 UTC using
[UI behavior](../../docs/UI_BEHAVIOR.md), [design](../../DESIGN.md),
[Mac creation](../../platforms/macos/Sources/AvenKit/SpaceCreation.swift),
[Spaces Manager](../../core/Sources/AvenCoreDesktopBridge/DesktopSpacesManager.swift)
and [Space transactions](../../core/Sources/AvenCoreDesktopBridge/DesktopSpaceTransactions.swift).
[Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopSpaceCreationTests.swift)
exercise both layouts, validation, replay, retry, access changes and window
closure. The [profile cases](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopProfileEditorTests.swift)
cover the same session machinery in Settings. Native presentation, input,
focus and persistence remain outside this preview.
