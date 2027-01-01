# Website Profile menu owner · QUI-777

[DesktopWebsiteProfileMenu](../../core/Sources/AvenCoreDesktopBridge/DesktopWebsiteProfileMenu.swift)
proposes one exact-host rule change for an addressed ordinary tab or pin
in a regular Space. This inactive preview never persists a rule, unloads a
page or assigns a browsing profile.

## Authority and selection

Create a fresh menu session and generation for each opening. Supply the
window, Space, tab and current admission on the owner thread. Replace
the generation on document or source replacement. Retire the owner on
dismissal. Use the same [window and row checks](../../core/Sources/AvenCoreDesktopBridge/DesktopSpaceAccess.swift)
as the pinned page editor. On Mac resample the store, private status,
workspace revision and accessible profile IDs. Advance the revision for
workspace and grant changes. Windows checks the live primary or child
window, workspace, row, context and access revisions and tab conflicts.

Require an ordinary tab or pin, a regular Space and access to both the
Space and effective browsing profiles. Use the current page even when a
pin has a different saved URL. Apply [Aven's host rules](../../core/Sources/AvenCore/WebsiteProfile.swift),
including the Web Store exclusion. Mac shows an eligible managed live item
disabled, without labels. Windows uses the [manager capability](../../core/Sources/AvenCoreDesktopBridge/DesktopSpacesManager.swift)
and omits managed, pending, source-preserving and non-web or credentialed
targets. Mac uses the sidebar's assignable host check. Protected Spaces,
Essentials and native Folios are outside this preview.

The checkmark follows the saved rule. Index zero means No Website Rule.
Indices 1 through N follow eligible profiles in workspace order, including
duplicate labels. Refuse a rule pointing at an inaccessible or missing
profile. At dispatch, compare the original page, pin state, effective and
explicit profiles, ordered eligible IDs and exact label bytes, rule and
access evidence. Changed authority permanently retires the opening.

## Delivery

[Profile menu delivery](../../core/Sources/AvenCoreDesktopBridge/DesktopProfileMenuDelivery.swift)
shares Set Profile's encoding, size checks and single-use dispatch. Version
1 JSON includes the session UUID, revision 1, enabled flag, profile labels
and selected index. Disabled menus carry an empty list and index zero.
Keep page addresses, hosts and target IDs off this wire. JSON is bounded
to 128 KiB. Reserve one native record for No Website Rule, leaving 1–255
profile labels of at most 256 UTF-8 bytes each. Reject blanks, controls,
U+2028 and U+2029. The complete native menu including the envelope, count,
20 bytes per record and all labels must fit 65,536 bytes.

Accept only exact ASCII `1|SESSION|REV|choose|INDEX` with canonical decimal
indices. Choosing the checked row consumes the menu silently. For a change,
try the native host or URL input with `Workspace.setWebsiteProfile` on a
copy. Return the addressed Space and tab, normalized host, expected old
rule and requested profile, with nil for removal. Any future application
must recheck the document, target, expected rule and access before acting.

Reviewed Aven `d3aa75c8` on 1 January 2027 UTC using
[design](../../DESIGN.md), [UI behavior](../../docs/UI_BEHAVIOR.md),
[Mac sidebar](../../platforms/macos/Sources/AvenUI/TabSidebar.swift),
[Mac assignment](../../platforms/macos/Sources/AvenKit/AvenStore.swift),
[Windows Spaces Manager](../../platforms/windows/WinUI/SpacesManager.h)
and Eidos `b27be025` menu limits in `crates/eidos/src/menus.rs`.
[Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopWebsiteProfileMenuTests.swift)
cover rule and effective-profile differences, access loss, replay, bounds
and disabled rows. Native popup behavior and persistence remain separate.
