# Profile name editor · QUI-758

[ProfileEditor](../../platforms/desktop/settings-view/src/profile_editor.rs) is
one inactive Settings preview for macOS and Windows. Mount once per authorized
opening with a fresh session. The [owner](profile-editor-owner.md) retains the profile identity, existing
or default icon, validation, persistence and dismissal. This preview has no
icon picker or production Settings connection.

## Presentation and actions

Apply a positive, increasing revision with a JSON object of at most 64 KiB.
All fields are required. Extra fields, nulls and positional arrays are invalid.

| Field | Value |
| --- | --- |
| `version` | Integer 1 |
| `session` | Canonical uppercase UUID matching the opening |
| `revision` | Unsigned 64-bit integer matching delivery |
| `style` | `mac` or `windows` |
| `mode` | `create` or `edit` |
| `name` | Raw draft including empty or whitespace, no control characters, at most 16,384 UTF-8 bytes and on Windows at most 4,096 UTF-16 code units |
| `failed` | Boolean indicating a failed save |

New Profile and Edit Profile have a heading, scrollable name form, Cancel
and a prominent Create Profile or Save button. The Mac card includes the
separate sign-ins, history and extensions explanation. Both request initial
focus. The field keeps its identity during edits. A newer frame replaces the
whole draft and requests focus again. Old or duplicate deliveries are ignored.
A missing or invalid newer frame removes the controls. Close by retiring the
opening and dropping the view. Queued events from old controls cannot act on
another revision.

The owner validates the initial name and each committed change synchronously,
including deletion. A missing or zero ticket disables the primary button.
Return in the field and the primary button share one action. The live text
must match the approved draft. Cancel and Escape discard it. A revision
emits at most one UTF-8 action, either `1|SESSION|REV|save|TICKET` or
`1|SESSION|REV|cancel`, with canonical decimal numbers. The action contains
no name. The owner must verify authorization and ticket freshness at save.

Windows shows the native invalid-draft guidance, including its optional
icon reference, and reports saving while awaiting replacement. On failure,
return the original Save action to the owner. Only a matching failure gets
a fresh revision with the latest draft and `failed` set. The card shows
platform-specific failure text and obtains a fresh validation decision.
Windows uses a polite live region. macOS uses error text. There is no added
animation or motion preference dependency.

## Evidence and limits

Reviewed Aven at `bdc34b08` on 2 January 2027, including macOS
`AvenUI/ProfileEditor.swift`, `CreationSheet.swift`, Windows
`WinUI/ProfileSettings.h` and the creation card guidance in
[UI behavior](../../docs/UI_BEHAVIOR.md). The
[synthetic checks](../../platforms/desktop/settings-view/tests/profile_editor.rs)
cover both styles, tickets, changed preedit, retry, cancellation and retirement.

The pinned Eidos input shares its accessible name and placeholder. It uses
Name on Mac and Profile name on Windows. The owner enforces draft bounds
during editing. Native Windows length enforcement, composition reporting,
dialog-wide default action, scrim, parent blocking, focus restoration and
screen-reader behavior remain unverified or outside this preview. Eidos
suppresses field submission during reported composition. Its public API
cannot distinguish an identical marked string from the previous committed
value for a separate button. A host that sends preedit as ordinary changes
also prevents the view from distinguishing those changes. No native parity
or shipping claim follows from the synthetic events.
