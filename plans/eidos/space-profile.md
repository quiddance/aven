# Set Profile · QUI-773

[SpaceProfile](../../platforms/desktop/settings-view/src/space_profile.rs)
previews the contents of the Space’s **Set Profile** submenu using an Eidos
menu button. The owner supplies a fresh session per opening and keeps the
Space and profile identities private. This standalone preview has no browser
entry point and cannot change a profile.

## Menu behavior

The menu lists eligible profile names in owner order and checks the assigned
profile. A separator precedes **New Profile…**. Repeated names retain separate
positions. Choosing the checked row closes that menu without a request.
Reopening permits another choice. Choosing another profile or **New Profile…**
consumes the revision and removes the button pending a fresh presentation.
When assignment is unavailable, the disabled button has no menu entries.

Native menus own tracking, dismissal, keyboard navigation, focus and
accessibility. The preview adds no animation. The Mac menu normally shows
profile artwork. The pinned menu API has no item artwork field and the
dependency has been raised upstream. Native tracking, assistive technology
and visual parity remain unverified.

## Delivery

Mount with a canonical uppercase UUID. Apply an object of at most 128 KiB
with exactly these fields.

| Field | Value |
| --- | --- |
| `version` | Integer 1 |
| `session` | UUID matching the opening |
| `revision` | Positive unsigned 64-bit integer matching delivery |
| `enabled` | Boolean authorizing the complete menu |
| `profiles` | 1–254 names when enabled, otherwise an empty array |
| `selected` | Zero-based assigned position when enabled, otherwise 0 |

Each label must be nonblank, at most 256 UTF-8 bytes and free of controls,
U+2028 and U+2029. The native menu must also fit 64 KiB, including 12 bytes
for revision and count, 20 bytes per record and all label bytes. Count the
separator and **New Profile…** as records. Keep the native route for
unsupported data or partial permissions. Never truncate names.

Older and duplicate deliveries are ignored. A newer missing or invalid
frame withdraws the menu. A new revision or dropping the view invalidates
a tracked menu even if its callback arrives during the same UI batch.
The only requests are `1|SESSION|REV|assign|INDEX` and `1|SESSION|REV|new`.
The owner must recheck current access and identities before acting and
retain the existing page-unload and profile reassignment rules.

## Evidence

Reviewed Aven `8ae9e79a` on 2 January 2027, including
[SpaceSettings.swift](../../platforms/macos/Sources/AvenUI/SpaceSettings.swift),
[SpacesManager.h](../../platforms/windows/WinUI/SpacesManager.h),
[AvenView.h](../../platforms/windows/WinUI/AvenView.h) and
[UI behavior](../../docs/UI_BEHAVIOR.md). Menu bounds and tracking follow
Eidos `b27be025` in `crates/eidos/src/menus.rs`. The
[synthetic tests](../../platforms/desktop/settings-view/tests/space_profile.rs)
inspect checked flags, order, disabled content, stale callbacks, replay and
both payload limits.
