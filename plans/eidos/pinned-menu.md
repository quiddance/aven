# Edit Pinned Page menu · QUI-776

[PinnedURLMenu](../../platforms/desktop/settings-view/src/pinned_url_menu.rs)
previews the **Edit Pinned Page** submenu using a single Eidos menu button.
The owner admits an editable pin and keeps its identity and both addresses
private. Withdraw the presentation for a managed live item, private window,
removed row or lost access.

1. **Replace Pinned URL with Current** follows the owner’s `canReplace`
   decision. Both clients disable it at the saved address. Windows also
   requires a web page with no pending navigation.
2. **Edit…** stays enabled whenever the menu is available. It requests the
   [saved address editor](pinned-url.md) through a one-time handoff.
   The editor must verify the original target and authority before display.

The owner must recheck access, target and current navigation before acting.
Replacement uses the current address and page title, preserving custom
names. Editing changes the saved address and leaves the current page in
place. This preview only sends requests. It performs no writes or navigation.

## Delivery and menu lifetime

Mount once per opening with a fresh canonical uppercase UUID. Apply a JSON
object of at most 4,096 bytes with exactly `version` equal to 1, `session`
matching the opening, `revision` matching a positive unsigned 64-bit delivery
number and a Boolean `canReplace`.

The [shared menu helper](../../platforms/desktop/settings-view/src/session_menu.rs)
also serves [Set Profile](space-profile.md). Older or duplicate deliveries
leave the current menu intact. A newer invalid or missing frame removes it.
Replacement and drop revoke tracked callbacks immediately, including during
a batch. The first enabled request consumes the frame and removes the button.
The request is `1|SESSION|REV|replace` or `1|SESSION|REV|edit`.

## Evidence and limits

Reviewed Aven `6be3c82b` on 2 January 2027, including
[TabSidebar.swift](../../platforms/macos/Sources/AvenUI/TabSidebar.swift),
[SpacesManager.h](../../platforms/windows/WinUI/SpacesManager.h)
and [UI behavior](../../docs/UI_BEHAVIOR.md). The
[synthetic tests](../../platforms/desktop/settings-view/tests/pinned_url_menu.rs)
inspect Eidos `b27be025` menu records, order, enabled states, both actions,
retirement, replay and invalid frames. Native menus handle tracking, keyboard
navigation, focus, dismissal and accessibility. This component adds no
animation. Live context menu integration, native tracking, assistive technology
and visual parity remain unverified.
