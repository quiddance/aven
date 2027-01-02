# Passwords and Autofill preferences · QUI-694 and QUI-699

Reviewed 1 January 2027 at Aven `e05c8513` and Eidos `d3d5f3b`. The
[Mac pane](../../platforms/macos/Sources/AvenUI/AutofillSettings.swift)
and [Windows pane](../../platforms/windows/WinUI/AutofillSettings.h)
present password suggestions, saving, automatic sign-in, addresses and
payment methods in that order. The [shared window](settings-panes.md)
uses [one component](../../platforms/desktop/settings-view/src/autofill.rs)
and the existing Settings switch for all five. Keep the host wording
for automatic sign-in and the explanatory captions.

## Delivery

The [Autofill owner](../../core/Sources/AvenCoreDesktopBridge/DesktopAutofillPresentation.swift)
uses the effective [profile preferences](../../core/Sources/AvenCore/ProfilePayments.swift)
and [preference state](../../core/Sources/AvenCore/SettingsPresentation.swift).
It shares [access checks](../../core/Sources/AvenCoreDesktopBridge/DesktopProfileAccess.swift)
with Profiles. The two sections can select different profiles. Keep their
selection generations, sessions and revisions independent. Invalidate on every
change of selection, including a return to the same profile.

Send the scoped version 1 frame with host style, available switches and the
optional `managers` flag.
Each switch contains a checked value and an enabled flag. Unavailable switches
are omitted. Managed or pending switches are disabled. Without an engine the
Mac owner omits automatic sign-in and the Windows owner rejects the frame.
No saved record, site, secret or profile name is needed.

Map each request by name. The Windows preference bits use a different order
from the view. Never derive them from the visible row index.

| Aven field | Windows preference bit |
| --- | ---: |
| `passwordSuggestions` | 4 |
| `offerToSavePasswords` | 0 |
| `automaticSignIn` | 1 |
| `fillAddresses` | 2 |
| `fillPaymentMethods` | 3 |

An edit must invert the enabled switch in the current presentation. Recheck
the snapshot and access before delivery. Return the typed request with the
selection and observed revision. Refresh on acceptance or refusal.

## Manager buttons

On 1 January 2027 we checked both native panes above at Aven `9fea44cb`.
Both place password management after automatic sign-in, address management
after the address switch and payment management last. A manager remains
independent of the corresponding switch, including a managed or missing
switch. Reuse the [Profiles page control](../../platforms/desktop/settings-view/src/preferences.rs).
Mac uses a plain button with an ellipsis. Windows shows the destination label
and an Open button named for that destination.

Omit managers in standalone Mac mode. When an engine is present, supply
the live permission to open pages for this selection. A false flag disables
all three buttons while pending or without permission. A true flag permits
one typed request for passwords, addresses or payments. No other Profiles
destinations are valid here. Recheck the owner and engine snapshot, then
return the existing [page identity](../../core/Sources/AvenCoreDesktopBridge/DesktopProfileSettings.swift)
and target. A stale or repeated request has no effect. The host still owns
opening an actual page.

## Evidence and limits

[Control tests](../../platforms/desktop/settings-view/tests/autofill.rs)
cover every nonempty subset on both styles, disabled and malformed states,
reveal and retirement. [Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopAutofillPresentationTests.swift)
cover effective values, policy, stale state and profile access. Both owner
suites share a [protected fixture](../../core/Tests/AvenCoreDesktopBridgeTests/SettingsProfileFixture.swift).
The synthetic Settings exchange exercised the three manager requests on
both layouts. Two isolated AppKit runs used the [17-step factory](../../tools/eidos-settings-probe/src/links.rs)
to check the managed address switch, a suggestions change, each manager
button, stale clicks and return to General. No page was opened.

This preview does not persist changes. Live policy reloads, profile selection,
live page navigation, vault integration, Windows interaction, accessibility,
motion and visual comparison against main remain open.
