# Set Profile menu owner · QUI-773

[DesktopSpaceProfileMenu](../../core/Sources/AvenCoreDesktopBridge/DesktopSpaceProfileMenu.swift)
is an inactive proposal source for one addressed Space in a regular window.
A checked item identifies the assigned profile even when another Space
is active. Choosing a different row proposes assignment to the addressed
Space. New Profile… proposes opening its assigned-profile editor. The
owner never creates a profile, asks a page to unload, changes routing,
reopens tabs or writes a workspace.

## Opening and access

Create a new owner and generation for each menu opening. Pass the window
ID and target Space ID from the invocation. A host must resample admission,
scope and [window access](../../core/Sources/AvenCoreDesktopBridge/DesktopSpaceAccess.swift)
on the owner thread before each operation. New Space uses the same window
checks. On Mac, bind a store identity and supply a non-private workspace,
its current revision and accessible profile IDs. Advance the revision on
workspace and access changes, including a lock followed by an unlock.
On Windows, supply the live desktop workspace. The owner checks the primary
or child window and workspace, row, context and access revisions.

A protected Space has a disabled menu with no labels or actions, even
when unlocked. A regular Space uses the existing
[profile menu rows](../../core/Sources/AvenCore/BrowserPresentation.swift)
in workspace order, filtered by Mac grants. Duplicate names are allowed.
Ambiguous identities, a missing checked row or invalid labels prevent
presentation. A changed opening, authority, ordered profile IDs, label
bytes or selection permanently invalidates the menu. Dismissal must call
`retire()` even when no menu event arrives.

## Delivery

Present once. The version 1 JSON frame carries a fresh session UUID,
revision 1, `enabled`, `profiles` and the zero-based `selected` index.
Disabled frames use an empty list and index zero. Space and profile
identities remain on the owner. JSON is bounded to 128 KiB including escapes.

Reserve one separator and one New Profile… action. At most 254 nonblank
profile labels of up to 256 UTF-8 bytes each may appear. Controls and
U+2028/U+2029 are rejected. The encoded menu including its count, 20 bytes
per record, all labels and eight envelope bytes must fit 65,536 bytes.

Accept only `1|SESSION|REV|assign|INDEX` with canonical zero-based decimal
or `1|SESSION|REV|new`. Recheck access even for stale events. A valid choice
consumes the menu, including the checked row which yields no effect.

## Basis

Reviewed Aven `8ae9e79a` on 1 January 2027 UTC using [UI behavior](../../docs/UI_BEHAVIOR.md),
[design](../../DESIGN.md), [Mac Space actions](../../platforms/macos/Sources/AvenUI/SpaceSettings.swift),
[Windows Spaces Manager](../../platforms/windows/WinUI/SpacesManager.h),
[Space eligibility](../../core/Sources/AvenCore/SpaceProtection.swift)
and Eidos `b27be025` menu encoding in `crates/eidos/src/menus.rs`.
[Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopSpaceProfileMenuTests.swift)
cover inactive and current targets, duplicate names, access changes,
limits, retirement and replay. Guest menu rendering and native assignment
effects remain separate checks.
