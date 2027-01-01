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
Mac keeps the label and picker together within 260 points. Windows moves
the label above the picker and menu below 480 logical units of pane width.
Native choice and menu controls
own keyboard navigation, focus and presentation. There is no new animation.
This slice omits profile artwork and locked-profile interactions. The Eidos
menu uses one title for display and accessibility, so Windows does not
separately override the capitalization of “Manage profiles”. The menu API
has no destructive role for the Mac removal item. Native tracking, assistive technology and visual parity remain unverified.

Reviewed Aven `a8366c23` on 2 January 2027, including macOS
`AvenUI/ProfileSettings.swift`, Windows `WinUI/ProfileSettings.h` and
[UI behavior](../../docs/UI_BEHAVIOR.md). The
[synthetic tests](../../platforms/desktop/settings-view/tests/profile_picker.rs)
inspect choice and menu commands, send scoped selection and tracking events,
and cover duplicate labels, filtered lists, malformed frames, bounds and
retirement. They do not exercise a native window.

## Responsive header · QUI-766

Reviewed Aven `ed44ee41` and the first synthetic QUI-764 comparisons on
1 January 2027 UTC. The initial shared header lacked the Mac group and
let the Windows picker expand instead of moving the label onto its own
line in a narrow pane. Layout values come from Aven's native sources.

- [ProfileSettings.swift](../../platforms/macos/Sources/AvenUI/ProfileSettings.swift)
  supplies the Mac outer 28-point inset and the 12-point row spacing.
  [SettingsGroup](../../platforms/macos/Sources/AvenUI/SettingsWindow.swift)
  supplies 14 horizontal and 12 vertical points inside the surface, a
  10-point gap to the count, radius 12, and a subtle primary fill and
  outline. The shared card follows the Eidos color scheme. Its 10-point
  secondary text approximates the SwiftUI caption. The picker and menu
  retain their intrinsic Eidos sizes. The pinned backend lacks SwiftUI's
  small control size and the picker's profile icons.
- [SettingsWindow.h](../../platforms/windows/WinUI/SettingsWindow.h)
  fixes the Windows picker at 160 logical units.
  [ProfileSettings.h](../../platforms/windows/WinUI/ProfileSettings.h)
  places the menu at the trailing edge. At 480 and above the label
  precedes the picker by 12. The empty second grid row and the header
  stack each contribute 8 before the count. Below 480 the label,
  controls and count occupy three rows with gaps of 8.
- The Eidos viewport is the logical root size. The standalone collector
  already excludes both window margins. [SettingsPanes](../../platforms/desktop/settings-view/src/panes.rs)
  subtracts its fixed sidebar using the same constant as the sidebar
  layout. A future nested host must account for any additional insets.

[Layout checks](../../platforms/desktop/settings-view/tests/profile_picker.rs)
resize the same presentation across 479 and 480 and the two capture widths,
then exercise selection. The [combined pane check](../../platforms/desktop/settings-view/tests/controls.rs)
also covers a wide window with a narrow content area. These tests supply
synthetic text and control measurements. Repeat the native comparisons
before assessing rendering or menu and picker sizing.
