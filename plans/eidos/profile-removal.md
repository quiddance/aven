# Remove Profile confirmation · QUI-762

[ProfileRemoval](../../platforms/desktop/settings-view/src/confirmation.rs)
is an inactive Settings preview for an owner-authorized Remove Profile
request. Mount one prompt with a fresh session per opening. The owner keeps
the target identity, checks permissions when accepting a response and retires
the opening on loss of access. No profile or file changes occur here.

## Presentation

The input is a JSON object up to 64 KiB. All four keys are required.
Unknown fields, arrays and nulls are invalid.

| Key | Value |
| --- | --- |
| `version` | Integer 1 |
| `session` | Matching canonical uppercase UUID |
| `style` | `mac` or `windows` |
| `name` | Empty on Mac. Windows requires a nonblank display name of at most 4,096 UTF-8 bytes without control characters. |

The shared Eidos dialog asks “Remove this profile from Aven?” and explains
which references must be removed first and that site data stays on disk.
The Mac message also explains local script deletion. Windows shows the
profile name above the explanation. The accessible modal and heading use
the same title. The centered dialog requests a width of 408 logical units
and uses Eidos viewport bounds and scrolling. Cancel comes first and
requests initial focus. Remove Profile uses the destructive button style.
Backdrop dismissal is disabled. The dialog blocks controls behind it.

An explicit Remove Profile press requests `1|SESSION|confirm`. Cancel and
native dismissal request `1|SESSION|cancel`. The first decision closes the
dialog and subsequent events are inert. Dropping the handle withdraws the
dialog and cancels pending delivery without emitting a response. The owner
must drop a previous handle before replacing it. No name, path or profile
identifier is included in the reply.

## Verification basis

Reviewed Aven `1b9f27c5` on 2 January 2027, including macOS
`ProfileSettings.swift` and `AvenPrompt.swift`, Windows `WinUI/ProfileSettings.h`
and `WinUI/AvenPrompt.h`, and [UI behavior](../../docs/UI_BEHAVIOR.md).
[Synthetic tests](../../platforms/desktop/settings-view/tests/confirmation.rs)
inspect the modal command and focus request, button styling, platform text,
blocked background actions, malformed frames, dismissal, replay and teardown.

Eidos supplies modal presentation and motion. This preview adds no animation
or keyboard interception. The native Aven prompts make Cancel the default
action. The pinned Eidos dialog supports a focus request but does not expose
a dialog-wide Return default. Native focus and restoration, keyboard behavior,
assistive technology, reduced motion, application artwork and visual parity
remain unverified.
