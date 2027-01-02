# Website Profiles · QUI-738 and QUI-739

Select the [Links launcher](links-view.md) to request the sheet. A host
admitting that sheet in the current Settings window supplies an independent
[owner](../../core/Sources/AvenCoreDesktopBridge/DesktopWebsiteRulesPresentation.swift)
and [Eidos view](../../platforms/desktop/settings-view/src/website_rules.rs).
Both layouts share the same scrollable list, empty state, per-host picker,
remove action and Done button. Mac uses the minus-circle button and Windows
the delete icon with a tooltip. The field names include the exact host.

## Identity and lifecycle

The owner reads eligible profiles and sorted exact-host assignments from
the current workspace. The v1 frame has window and session IDs, revision,
style, profile labels, the `draftProfile` index and rule objects with host and selected profile index.
Display labels may repeat. IDs and the assignment being replaced stay
with the owner. A selection uses `profile|row:index`, removal uses
`remove|row` and Done uses `done|1`, all after the usual revision prefix.
Indices are canonical zero-based decimals valid only for that frame.

Use a fresh frame after every attempted change. After first dispatch the
controls stop accepting actions. Admission, store revision, profile IDs,
access and assignment must still agree. Compare the expected profile again
at write time. Retire on dismissal or navigation, and clear the view on
withdrawal of access. The preview does not change a browser profile.

## Host entry

Use the selected Space's profile when first presented. On refresh, pass
the last chosen eligible profile ID to preserve the selection. The host
field, picker and Add button stay mounted across edits. A committed edit
or a changed selection asks the same owner to validate the draft using
[Workspace.canAddWebsiteRule](../../core/Sources/AvenCore/SettingsPresentation.swift).
Each new validation replaces the previous approval. The owner checks the
candidate workspace and next frame before approving. Either Add or Return
sends `add|token` once. Only the current token may yield a typed request.
Compare the prior assignment again before saving. After success refresh
with an empty draft. The paired exercise applies requests only to its
disposable workspace.

The encoded frame and each picker have a 1 MiB budget. Across all rows and the draft picker,
allow 8 MiB counting each label's UTF-8 bytes plus 64 per option.
At most 4096 rules and 4096 profiles are accepted, each label up to 4096
UTF-8 bytes. Exceeding a limit clears the presentation.

## Verification and limits

On 1 January 2027 we used Aven `01cabd80` and Eidos `b27be025`.
Sources are the [Mac sheet](../../platforms/macos/Sources/AvenUI/WebsiteProfileSettings.swift),
[Windows dialog](../../platforms/windows/WinUI/SettingsWindow.h) and
[shared assignment rules](../../core/Sources/AvenCore/WebsiteProfile.swift).
The [Swift](../../tools/eidos-settings-check/main.swift) and
[Rust](../../platforms/desktop/settings-view/examples/search_exchange.rs)
peers open a synthetic sheet from Links, reassign between two same-named
profiles, remove each host, check the empty list, dismiss and reject stale
actions. The [owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopWebsiteRulesPresentationTests.swift)
and [view tests](../../platforms/desktop/settings-view/tests/website_rules.rs)
exercise protected destinations, invalid input, budget limits and replay.

For QUI-739 we checked Aven `d2f4d09e` against the same SDK. The peers also reject the Web Store host, normalize a URL, choose between duplicate profile labels, add a host by click and replace its assignment with Return. The initial build used end truncation and one label for the placeholder and accessible name. It could leave Add enabled during composition with unchanged text.

QUI-784 uses [the shared Eidos #60 input](website-input.md) and keeps
the two platform truncation policies. The paired exchange enters and
cancels composition on approved text, checks that Add is unavailable
until cancellation and reuses the same field to submit the rule.
Native focus restoration,
keyboard dismissal, accessibility, dividers, profile icons, motion and actual
navigation require independent checks before enabling this sheet.
