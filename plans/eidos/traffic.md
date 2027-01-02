# Traffic Control · QUI-740

The [Links launcher](links-view.md) requests this sheet for one Settings
window. Both layouts share a [Traffic Control view](../../platforms/desktop/settings-view/src/traffic.rs)
and a [Swift presentation](../../core/Sources/AvenCoreDesktopBridge/DesktopTrafficPresentation.swift).
The owner keeps one [TrafficRulesDraft](../../core/Sources/AvenCore/SettingsPresentation.swift)
for the lifetime of the sheet. No OS routing changes occur in the preview.

The list preserves priority order. Match changes the condition type and
Space changes the destination of one rule. Pattern edits update the current draft in place.
The shared [Enabled checkbox](traffic-enabled.md) updates exactly one rule.
The [owner](traffic-enabled-owner.md) accepts `enabled|row:0` to disable
or `enabled|row:1` to enable it in the current revision.
An empty list explains that the default destination is used. Add Rule
appends a blank rule targeting the current accessible Space. Move Rule
Up and Move Rule Down swap neighboring rules. Remove Rule deletes one
draft row. Windows hides the move controls for a single row. Both layouts
disable moves past either end. The shared Settings picker offers Glance,
Current Space and accessible destinations in workspace order. Its Mac
width follows the 220-point picker. Windows uses the available width after
the 148-unit label and 16-unit gap.

Cancel discards the session. Save is available only for a valid draft
and returns proposed preferences to the caller. No preferences are
persisted. Changes to the saved rules or access to a referenced Space
can withdraw the draft. That state contains only an explanation and
Cancel. If the host denies access to an open sheet, discard the session
before reading any protected data. Reopening creates a fresh session. Never reconstruct a draft
from filtered preferences.

## Delivery

Use the window and sheet session IDs with the current revision. Version
1 delivers spaces and ordered rules without their internal identities.
Commands use `add|1`, `remove|row`, `up|row`, `down|row`,
`fallback|index`, `save|1` or `cancel|1` after that prefix.
Use `match|row:index` and `space|row:index` for the two row pickers.
Match follows the shared TrafficMatch order. The per-row destination menu
contains only eligible Spaces. Unlike the fallback menu it has no Glance
or Current Space entry. Labels may repeat. Indices are zero-based and
scoped to a single revision. The first admitted matching command
consumes the presentation. While a pattern is rejected, only Cancel
can consume it. Check the authoritative
workspace and access before each dispatch. Retire on dismissal. Between edits and the next frame, keep observing
lock changes on freshness checks and replay attempts. Once the draft
loses a referenced Space, unlocking it cannot revive that draft.

## Match and Space pickers · QUI-744

Reviewed at Aven `22157ed3` on 1 January 2027 with the same native sources.
The shared [Settings picker](../../platforms/desktop/settings-view/src/preferences.rs)
also serves Website Profiles. Mac widths are 135 and 145 points. Windows
uses 144 and 148 logical units before narrow-window reflow, which remains
unverified. The owner budgets up to 1 MiB per destination menu and 8 MiB
across those menus including the fallback. The four match options are
fixed. In the paired check, the two Spaces have the same name. After a
move, the peers change the condition of one rule and the destination of
another. Save must propose the correct IDs without writing either edit.

## Test a URL · QUI-745

In Aven `71c0b9f3` the Mac sheet offers a test field and the Windows
bridge computes a preview, but the WinUI dialog omits that field.
Both Eidos layouts now put Test a URL… below the default destination.
The field keeps focus during edits to the draft URL. The preview reads
a temporary copy of the current TrafficRulesDraft, with no browser action,
network request or write. It displays Opens in followed by the first
matching destination or the current fallback. Empty, invalid or oversized
input and unavailable drafts have no result.

The input stays local to the sheet and is bounded to 16,384 UTF-8 bytes
for preview. A fresh revision recomputes the result for retained text.
Closing, losing the available frame or clearing the sheet discards the
draft URL. Input under composition does not request a preview. Refreshing
the result must not consume an edit or alter rule order.

## Pattern edits · QUI-746

On 1 January 2027 we checked the native sources below at Aven `9e3a0e14`
and the same Eidos revision. Each row uses the shared Eidos input.
Committed changes identify the current revision and row. The owner
checks access and the draft against the workspace, applies the text
without replacing the editor and returns Save and Add availability.
The current test URL is evaluated again against the updated rules.

A blank pattern is a draft value. It disables Save until corrected or
removed. A rejected edit must instead leave the field available for
correction. While visible patterns differ from accepted values, suppress
the result and prevent other rule actions. Cancel can still discard
the entire sheet. The pinned SDK cannot distinguish composition that
exactly matches the accepted value from unchanged input.

## Evidence

On 1 January 2027 we used the [Mac sheet](../../platforms/macos/Sources/AvenUI/ProfileSettings.swift),
[Windows dialog](../../platforms/windows/WinUI/TrafficControl.h) and
[desktop bridge](../../core/Sources/AvenCoreDesktopBridge/DesktopTrafficControl.swift)
at Aven `a03d4ad4` with Eidos `b27be025`. The [Swift tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopTrafficPresentationTests.swift)
and [Rust tests](../../platforms/desktop/settings-view/tests/traffic.rs) cover
draft actions, unavailable state and invalid deliveries. The paired
[Settings exercise](../../platforms/desktop/settings-view/examples/search_exchange.rs)
checks moves, blank-rule validation, removal, fallback and proposed Save
through both hosts. On 1 January 2027 the peers also checked a matching
URL, invalid text and a retained unmatched URL while switching from Glance
to Current Space. The pattern exercise clears and replaces a matching
rule and checks Save availability, the resulting destination and editor
identity. On 2 January 2027, QUI-783 extended the exchange to disable
the redirected rule after reordering, check its URL against the default
destination and verify the proposed Save retains that edit. Native focus, keyboard behavior, motion, screenshots, persistence
and external link dispatch still require verification.
