# Traffic Control · QUI-740

The [Links launcher](links-view.md) requests this sheet for one Settings
window. Both layouts share a [Traffic Control view](../../platforms/desktop/settings-view/src/traffic.rs)
and a [Swift presentation](../../core/Sources/AvenCoreDesktopBridge/DesktopTrafficPresentation.swift).
The owner keeps one [TrafficRulesDraft](../../core/Sources/AvenCore/SettingsPresentation.swift)
for the lifetime of the sheet. No OS routing changes occur in the preview.

The list preserves priority order and shows a summary of each rule.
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
Indices are zero-based and scoped to a single revision. The first
matching command consumes the presentation. Check the authoritative
workspace and access before each dispatch. Retire on dismissal.

## Evidence

On 1 January 2027 we used the [Mac sheet](../../platforms/macos/Sources/AvenUI/ProfileSettings.swift),
[Windows dialog](../../platforms/windows/WinUI/TrafficControl.h) and
[desktop bridge](../../core/Sources/AvenCoreDesktopBridge/DesktopTrafficControl.swift)
at Aven `a03d4ad4` with Eidos `b27be025`. The [Swift tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopTrafficPresentationTests.swift)
and [Rust tests](../../platforms/desktop/settings-view/tests/traffic.rs) cover
draft actions, unavailable state and invalid deliveries. The paired
[Settings exercise](../../platforms/desktop/settings-view/examples/search_exchange.rs)
checks moves, blank-rule validation, removal, fallback and proposed Save
through both hosts. Per-rule fields and Test a URL remain outside this
preview. Native focus, keyboard behavior, motion, screenshots, persistence
and external link dispatch still require verification.
