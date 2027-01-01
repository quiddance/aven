# Move to menu · QUI-780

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

The [shared menu helper](../../platforms/desktop/settings-view/src/session_menu.rs)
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
