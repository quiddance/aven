# Move to menu · QUI-780 and QUI-800

[MoveMenu](../../platforms/desktop/settings-view/src/move_menu.rs) previews
the **Move to** submenu for an admitted ordinary tab or pin. It lists Spaces
in owner order, checks the current Space and puts **New Space…** after a
separator. Mac allows choosing the current Space. Windows disables it and
asks Core about other destinations. Each row follows the supplied availability,
including the checked row. Duplicate names remain distinct by position.

The owner keeps the addressed window, tab, source Space and ordered destination
IDs. It must withdraw the menu when admission ends and recheck the original
target, ordering and access before acting. The view cannot move a page,
activate a Space or start creation. Existing native flows retain responsibility
for those decisions and for any confirmation.

## Delivery

Mount with a fresh uppercase session UUID. Each JSON object contains only
`version` (1), `session`, `revision` (positive unsigned 64-bit delivery
number), `spaces` (1–254 objects with string `name` and Boolean `enabled`)
and `current` (zero-based index into that list).

The [shared menu projection](../../platforms/desktop/menu-view/src/lib.rs)
also checks the [profile choices](space-profile.md). Names must be nonblank,
at most 256 UTF-8 bytes and free of control characters, U+2028 and U+2029.
Allow at most 128 KiB of JSON and 64 KiB of menu data including the 12-byte
header, 20 bytes per record, all names, the separator record and the final
action with its label. Keep unsupported lists on the native path intact.

An enabled choice emits `1|SESSION|REV|move|INDEX` with a canonical zero-based
decimal index. **New Space…** emits `1|SESSION|REV|new`. Either consumes the
delivery. Older and repeated revisions leave the latest menu alone. A newer
missing or malformed delivery removes the menu. Refresh and drop revoke
outstanding callbacks even during a single UI batch.

## Evidence and limits

Reviewed Aven `95a9430b` on 2 January 2027, including
[TabSidebar.swift](../../platforms/macos/Sources/AvenUI/TabSidebar.swift),
[SpacesManager.h](../../platforms/windows/WinUI/SpacesManager.h) and
[UI behavior](../../docs/UI_BEHAVIOR.md).
[Synthetic tests](../../platforms/desktop/settings-view/tests/move_menu.rs)
cover Eidos menu records, both availability conventions, action identity,
revocation and limits. Native hosts own menu tracking, keyboard handling,
focus and accessibility. No animation is added. Native presentation, live
movement and assistive technology remain unverified.

## Inside the tab menu · QUI-800

The [regular sidebar row](sidebar-view.md) can include Move to after
Duplicate and the optional Show in New Window. The same projector serves
the standalone control and the nested choices. The [tab owner](../../core/Sources/AvenCoreDesktopBridge/DesktopTabMenu.swift)
composes the [Move to owner](../../core/Sources/AvenCoreDesktopBridge/DesktopMoveMenu.swift).
Each has a distinct session. Any valid selection consumes the opening,
even if the Mac store declines a move. On changed access or destination
order, retire both menus. Never forward the nested frame separately.

The 256-record and 64 KiB native limits apply to the whole menu. Including
the top-level labels, the submenu heading, separator and New Space action
leaves room for at most 251 Spaces with Show in New Window or 252
without it when no other actions are present. Deduct each additional
record, including Split, the Website Profile heading and all its choices,
Pin and its Mac divider, Add to Essentials, the folder heading and its choices.
The 128 KiB JSON limit includes the parent and all submenus together.
A flat row menu retains its 4 KiB limit.

At Aven `9362c880` on 2 January 2027 UTC, using main `1e654a7d`,
Eidos `4091166d` and the first-party sources above, the [sidebar peer](../../platforms/desktop/sidebar-view/examples/sidebar_exchange.rs)
and [Swift driver](../../tools/eidos-sidebar-check/main.swift) verified
Duplicate, Show in New Window, moving to the other Space and requesting
a new Space on both layouts without changing the workspace.
[Tab tests](../../platforms/desktop/sidebar-view/tests/tab_menu.rs)
exercise malformed frames, native limits and stale nested actions.
The [Pin review](sidebar-view.md#pin-an-ordinary-tab--qui-806) confirms
that Windows appends the Space choices before Pin.
The native popup and real transfers remain unverified.
