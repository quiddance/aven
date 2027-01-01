# Passwords and Autofill preferences · QUI-694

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

Send only the scoped version 1 frame with host style and available switches.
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

## Evidence and limits

[Control tests](../../platforms/desktop/settings-view/tests/autofill.rs)
cover every nonempty subset on both styles, disabled and malformed states,
reveal and retirement. [Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopAutofillPresentationTests.swift)
cover effective values, policy, stale state and profile access. Both owner
suites share a [protected fixture](../../core/Tests/AvenCoreDesktopBridgeTests/SettingsProfileFixture.swift).
The synthetic Settings exchange and two isolated AppKit runs exercised the
managed address switch, a suggestions change and return to General.

This preview does not persist changes. Live policy reloads, profile selection,
management destinations, vault integration, Windows interaction, accessibility,
motion and visual comparison against main remain open.
