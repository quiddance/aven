# Regular New Space form · QUI-770 and QUI-771

[DesktopSpaceCreation](../../core/Sources/AvenCoreDesktopBridge/DesktopSpaceCreation.swift)
is an inactive owner for one regular browser window. It proposes a new
Space with an existing or new regular profile. The default uses a fixed symbol.
The [optional preset contract](space-icon-owner.md) permits changing it. It never saves,
changes the active Space, creates a profile, configures a VPN or starts
protection. Private Spaces, emoji editing and creation without any eligible existing profile remain native.

## Authority

Create a fresh scope with the actual window ID, initial profile ID and a
new generation per opening. Keep the symbol on the owner. Check it with
`SpaceSymbols.accepts` and reject whitespace or control characters.
Replace the owner when that opening scope or symbol changes. Choosing
a different profile within the same form keeps the opening scope. The host must resample the scope, admission and availability
on its owner thread before presenting, validating or resolving. Retire
the card and its owner together on dismissal, replacement or access loss.

* On Mac, supply the store identity, current revision and workspace,
  private-window status and set of accessible profile IDs for this window. Advance
  the revision on workspace and access changes, including lock and unlock.
* On Windows, bind a weak `DesktopWorkspace`. Read the primary or live child
  snapshot with its workspace, row, context and access revisions. Reject a
  missing or closed window, a visit in progress or active authentication.

Use the [shared profile list](../../core/Sources/AvenCoreDesktopBridge/DesktopProfilePicker.swift)
in workspace order. Exclude inaccessible profiles and every profile with a
protected Space, even when unlocked. Index protected profile IDs once per
snapshot using [protected Space identities](../../core/Sources/AvenCore/ProtectedSpaceAccess.swift).
On Windows, every listed profile present in the snapshot without a protected
Space is accessible. Mac also requires the window grant for each profile.
Reject duplicate IDs, window or session
ID collisions, and an ineligible initial profile. Before dispatch and retry,
recheck the initial profile, ordered eligible IDs, exact label bytes and host
authority. Any change retires the opening.

## Draft and result

The trusted host chooses the New Space mount. The
[shared name editor](../../core/Sources/AvenCoreDesktopBridge/DesktopNameEditor.swift)
uses the [profile editor protocol](profile-editor-owner.md). A frame contains
version 1, session UUID, positive revision, style, mode `create`, raw name,
failure flag and a required `profiles` object. Only New Space receives
that object. No workspace or profile IDs, symbols or purpose flags cross
the boundary.

* `labels` contains 1–256 nonblank labels without control characters, up to
  4096 UTF-8 bytes each. Duplicate labels are allowed.
* `selected` is a zero-based label index or the label count for New Profile.
* `newName` retains the raw profile draft even when hidden. Both names start
  empty. Each accepts 16,384 UTF-8 bytes without control characters and
  Windows additionally limits each to 4096 UTF-16 code units. These limits
  and the full frame size apply even while the inline field is hidden.
  A hidden blank name is allowed. A hidden control character or oversize
  draft invalidates the last ticket and prevents saving until corrected.

Validate all three inputs together on each committed edit or selection
change. Each current edit invalidates its predecessor. Preflight the encoded
retry including the next revision, both raw drafts and escaped labels against
the 64 KiB frame limit before issuing a ticket. The owner tries
[Workspace.createSpace](../../core/Sources/AvenCore/SpaceCreation.swift) on
a value copy. [Workspace commands](../../core/Sources/AvenCore/WorkspaceCommands.swift)
trim required names and reject empty results. An existing choice ignores the
hidden profile name for creation. An inline proposal includes the normalized
profile name and the native default icon (`person.crop.circle.fill` on Mac,
none on Windows). Discard the temporary identities created on the copy.

A positive ticket authorizes exactly one `1|SESSION|REVISION|save|TICKET`.
The matching `1|SESSION|REVISION|cancel` retires the opening. After submission,
only the exact failed save bytes can reopen the same selection and raw drafts under a new
revision. Retire after success. On lost authority, discard the view even if
validation simply returned no ticket.

Reviewed Aven `9d481cfe` and `a436adb4` on 1 January 2027 UTC using
[UI behavior](../../docs/UI_BEHAVIOR.md), [design](../../DESIGN.md),
[Mac form](../../platforms/macos/Sources/AvenUI/SpaceSettings.swift),
[Windows form](../../platforms/windows/WinUI/SpacesManager.h),
[Mac creation](../../platforms/macos/Sources/AvenKit/SpaceCreation.swift),
[Spaces Manager](../../core/Sources/AvenCoreDesktopBridge/DesktopSpacesManager.swift)
and [Space transactions](../../core/Sources/AvenCoreDesktopBridge/DesktopSpaceTransactions.swift).
[Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopSpaceCreationTests.swift)
exercise both layouts, validation, replay, retry, access changes and window
closure. The [profile cases](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopProfileEditorTests.swift)
cover the same session machinery in Settings. Native presentation, input,
focus and persistence remain outside this preview.
