# Traffic Control rule checkboxes · QUI-783

Each row of the inactive [Traffic Control sheet](traffic.md) starts with
a standalone checkbox named **Enabled**. Both desktop layouts use the
same control. The mark comes from the rule’s `enabled` value. Initial
display and replacement send no edit. The checkbox has a spoken name and
no visible caption. No additional keyboard shortcut, focus request or
animation is introduced.

Activation requests the next Boolean value for one draft row. For example,
clearing the first checkbox emits `1|WINDOW|SESSION|REV|enabled|0:0`.
Checking the second emits `1|WINDOW|SESSION|REV|enabled|1:1`. Positions
are zero-based and valid only in the displayed revision. A request
consumes the same delivery as the other rule controls. The owner resolves
the current rule, rechecks access and publishes the updated draft.
The view cannot persist preferences or route a URL.

A disabled Save button alone does not block rule editing. If a rule pattern
is rejected or the input method is composing text in any pattern field,
rule actions pause. This includes composition before the first character
changes. A checkbox activation queued during that pause restores its prior
mark and sends nothing. Correcting a rejected pattern or ending composition
restores the controls once all fields are ready. Cancel remains available.
A withdrawn draft removes all rule controls.

## Evidence and limits

Reviewed Aven `ee5d760d` on 2 January 2027, including
[ProfileSettings.swift](../../platforms/macos/Sources/AvenUI/ProfileSettings.swift),
[TrafficControl.h](../../platforms/windows/WinUI/TrafficControl.h)
and [UI behavior](../../docs/UI_BEHAVIOR.md).
The [shared view](../../platforms/desktop/settings-view/src/traffic.rs)
uses Eidos `c665fe3` from `crates/eidos/src/forms.rs` and
`crates/eidos/src/composition.rs`.
[Synthetic tests](../../platforms/desktop/settings-view/tests/traffic.rs)
cover both layouts, initial and changed marks, repeated activation,
rejected and composing patterns, stale callbacks and withdrawal. Native
keyboard traversal, accessibility announcements, input methods and visual
parity remain unverified.
