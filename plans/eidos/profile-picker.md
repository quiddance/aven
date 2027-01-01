# Profiles Settings header · QUI-759

[ProfilePicker](../../platforms/desktop/settings-view/src/profile_picker.rs)
presents the authorized profile choices above the scrolling Settings pane.
This inactive preview does not read the workspace, edit profiles, reassign
Spaces or open dialogs. The owner supplies the invoking Space’s initial
selection, filters inaccessible records, counts Spaces and admits actions.

## Owner contract

Mount once per window and Settings session. Apply a JSON object up to 64 KiB
with the following required fields. Extra keys and explicit nulls are invalid.

| Field | Value |
| --- | --- |
| `version` | Integer 1 |
| `window`, `session` | Matching canonical uppercase UUIDs |
| `revision` | Positive, increasing unsigned 64-bit integer matching delivery |
| `style` | `mac` or `windows` |
| `profiles` | 1 through 256 display strings in owner order, each nonblank and at most 4,096 UTF-8 bytes without control characters |
| `selected` | Zero-based position in that list |
| `spaces` | Selected profile’s Space count as an unsigned 32-bit integer |
| `canRemove` | Owner permission, independent of the number of displayed choices |

The shared Settings group checks the envelope and requires an object. The
single Eidos choice validates its encoded budget separately. Repeated labels
remain distinct by position. The host must map each position against that
exact revision. Never supply private profile IDs, hidden names or counts for
other profiles.

Changing Browsing profile requests `1|WINDOW|SESSION|REV|select|INDEX`.
Reselecting the current entry has no effect. Manage Profiles contains New
Profile…, Edit Profile…, a separator and Remove Profile…. They request
`1|WINDOW|SESSION|REV|manage|new`, `…|manage|edit` or `…|manage|remove`.
Only removal depends on `canRemove`. Menu tracking cannot carry over to a
new selection. The first accepted action consumes the revision. After any
decision the owner supplies a fresh presentation or clears the group.
Replacement, invalid delivery, replay, clear and drop revoke old controls.

The framework choice label limit is 4,096 UTF-8 bytes. The name editor
can admit longer drafts. An overlong stored display name currently prevents
presentation of this group. Keep the native route available until this gap
is resolved. Do not truncate identifiers or use names as keys.

## Presentation and verification

Both layouts show the selected profile and a secondary Space count below.
Mac keeps the label and picker together within 260 points. Windows lets
the label wrap above the picker and menu. Native choice and menu controls
own keyboard navigation, focus and presentation. There is no new animation.
This slice omits profile artwork and locked-profile interactions. The Eidos
menu uses one title for display and accessibility, so Windows does not
separately override the capitalization of “Manage profiles”. The menu API
has no destructive role for the Mac removal item. Exact Windows wrapping at
480 pixels, native tracking, assistive technology and visual parity remain
unverified.

Reviewed Aven `a8366c23` on 2 January 2027, including macOS
`AvenUI/ProfileSettings.swift`, Windows `WinUI/ProfileSettings.h` and
[UI behavior](../../docs/UI_BEHAVIOR.md). The
[synthetic tests](../../platforms/desktop/settings-view/tests/profile_picker.rs)
inspect choice and menu commands, send scoped selection and tracking events,
and cover duplicate labels, filtered lists, malformed frames, bounds and
retirement. They do not exercise a native window.
