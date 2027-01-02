# Edit Pinned Page menu owner · QUI-776

[DesktopPinnedURLMenu](../../core/Sources/AvenCoreDesktopBridge/DesktopPinnedURLMenu.swift)
is an inactive, single-use owner for one ordinary pin. It returns an edit
or replacement proposal for the addressed Space and tab. It never persists
a change, navigates a page or updates a title.

## Eligibility and lifetime

Use a fresh owner and session per opening. The menu and [address editor](pinned-url-owner.md)
use the [same target and authority checks](../../core/Sources/AvenCoreDesktopBridge/DesktopPinnedURLAccess.swift).
The host must supply a fresh sample on the owner thread, retire withdrawn
or dismissed menus and rotate the generation when the source or document
is replaced. An inactive Space remains addressed directly. The same
exclusions as the editor apply to protected Spaces, inaccessible profiles,
Essentials, managed live items and Folios.

An eligible pin offers Edit…. Replace Pinned URL with Current is available
on Mac when the saved URL differs from the current URL. The Mac sidebar
uses [canReplacePinnedURL](../../core/Sources/AvenCore/BrowserPresentation.swift)
without a separate pending-navigation or web-only check. Windows also
requires a nonpending HTTP or HTTPS page without credentials through
[canReplaceDesktopPinnedAddress](../../core/Sources/AvenCoreDesktopBridge/DesktopSpacesManager.swift).
A missing saved URL falls back to current and disables Replace. If pending
state, capability, either address or target authority changes while the menu
is open, reject the event and permanently retire the opening.

## Delivery

Present once. The version 1 JSON frame carries only a fresh session UUID,
revision 1 and `canReplace`. Neither addresses nor target IDs enter the menu
frame or actions. Require exact ASCII `1|SESSION|REV|edit` or
`1|SESSION|REV|replace` and check authority even before ignoring a late
event. Only enabled actions can consume the opening. Edit returns the
original saved address with the current address as fallback. Replace
returns the original current address. The host must recheck the target
and address before applying any replacement proposal. Never log addresses.

After Edit, keep the menu owner until the handoff. Call `takeEditor` once
with a fresh generation in the same window and Space. The returned effect
describes the selection only. Use the transferred editor for this path.
The transfer retains the original tab and window binding, rechecks the
opening against a fresh sample, and gives the editor a new session.
Call `present` with another live sample. The editor rechecks the same
authority, including both URLs and pending state, before displaying any
draft. A failed attempt or explicit retirement discards the handoff.
A changed target, grant or revision cannot be restored by replaying an
earlier sample.

Reviewed Aven `6be3c82b` on 1 January 2027 UTC using
[design](../../DESIGN.md), [UI behavior](../../docs/UI_BEHAVIOR.md),
[Mac sidebar](../../platforms/macos/Sources/AvenUI/TabSidebar.swift),
[Mac store](../../platforms/macos/Sources/AvenKit/AvenStore.swift)
and [Windows Spaces Manager](../../platforms/windows/WinUI/SpacesManager.h).
[Menu tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopPinnedURLMenuTests.swift)
and [shared revocation cases](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopPinnedURLEditorTests.swift)
cover host differences, fallback, stale targets, replay and dismissal.
Native popup behavior and persistence remain separate checks.
