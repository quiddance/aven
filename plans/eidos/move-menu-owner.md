# Move to menu owner · QUI-780

[DesktopMoveMenu](../../core/Sources/AvenCoreDesktopBridge/DesktopMoveMenu.swift)
is an inactive proposal source for one ordinary loose tab or pin in a regular
Space. It never activates a window, unloads a page, changes a selection,
creates a Space or saves anything. Folder children, split panes, Essentials,
managed live items, native Folios and private or protected sources stay with
the existing clients.

## One opening

Create a fresh session and generation for each opening on the owner thread.
Use the addressed window, Space and tab, even when the Space is inactive.
Resample admission and [regular tab access](../../core/Sources/AvenCoreDesktopBridge/DesktopSpaceAccess.swift)
at presentation and dispatch. Replace the generation on any document or
source replacement. On Mac supply current store identity, private status,
workspace, revision and accessible profile IDs. Advance the revision for
workspace or grant changes. Windows reads its current primary or child
window, workspace, row, context and access revisions.

Keep the addressed row and effective profile, ordered Space identities,
exact name bytes, profile bindings, protection and eligibility on the host.
A mismatch retires the menu. Call `retire()` on dismissal. Before any future
application the host must recheck the original document, admission, target
and transfer policy. Opening the New Space form and carrying that authority
through form submission remain separate work.

## Destination policy

Both layouts list Spaces in workspace order and check the addressed Space.
Duplicate names retain distinct positions. Mac keeps its buttons enabled.
Choosing the current Space consumes the opening without an effect, matching
[TabTransfer](../../core/Sources/AvenCore/TabTransfer.swift) with no placement
and [BrowserSession](../../core/Sources/AvenCore/BrowserSession.swift) returning
unchanged. An inaccessible destination also gives no proposal, matching
the store's lock check. Other moves require a ready transfer preview
without a live page. This does not authorize skipping a future unload.

Windows uses the [manager capability](../../core/Sources/AvenCoreDesktopBridge/DesktopSpacesManager.swift)
to omit pending navigation. It disables the current Space and uses
[checkTransfer](../../core/Sources/AvenCoreDesktopBridge/DesktopSpaceTransactions.swift)
for other destinations. The preview checks locks, conflicts and page identity
restrictions without replacing a pending plan or allocating a transfer
token. Neither layout requests authentication.

## Delivery and evidence

Version 1 JSON carries only the session UUID, revision 1, ordered
`spaces` with `name` and `enabled`, and zero-based `current`. Allow 1–254
Spaces. Share the [checked menu](../../core/Sources/AvenCoreDesktopBridge/DesktopProfileMenuDelivery.swift)
limits and decimal index parser. Reject blank names, controls, U+2028,
U+2029 and names exceeding 256 UTF-8 bytes. Bound JSON to 128 KiB and the
native menu to 65,536 bytes including the divider and New Space… command.

Accept exact ASCII `1|SESSION|REV|move|INDEX` or `1|SESSION|REV|new`.
Resolve at most one enabled action to a move or new-Space proposal carrying
the original Space and tab. Malformed and disabled actions have no effect.

Reviewed Aven `95a9430b` on 1 January 2027 UTC using [design](../../DESIGN.md),
[UI behavior](../../docs/UI_BEHAVIOR.md), [Mac sidebar](../../platforms/macos/Sources/AvenUI/TabSidebar.swift),
[AvenStore](../../platforms/macos/Sources/AvenKit/AvenStore.swift),
[WinUI Spaces Manager](../../platforms/windows/WinUI/SpacesManager.h),
[Windows dispatch](../../platforms/windows/chromium/spaces_manager_native.h)
and Eidos `b27be025` menu bounds. [Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopMoveMenuTests.swift)
cover inactive sources, duplicate names, no-op choices, changed authority,
limits and pending plan preservation. Native menus and actual movement
remain outside this check.
