# Website Profiles · QUI-738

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
style, profile labels and rule objects with host and selected profile index.
Display labels may repeat. IDs and the assignment being replaced stay
with the owner. A selection uses `profile|row:index`, removal uses
`remove|row` and Done uses `done|1`, all after the usual revision prefix.
Indices are canonical zero-based decimals valid only for that frame.

Use a fresh frame after every attempted change. After first dispatch the
controls stop accepting actions. Admission, store revision, profile IDs,
access and assignment must still agree. Compare the expected profile again
at write time. Retire on dismissal or navigation, and clear the view on
withdrawal of access. The preview does not change a browser profile.

The encoded frame and each picker have a 1 MiB budget. Across all rows,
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

Host entry and Add remain separate. The pinned Eidos label truncates at
the end. Mac needs middle truncation for long hosts. Native focus restoration,
keyboard dismissal, accessibility, dividers, profile icons, motion and actual
navigation require independent checks before enabling this sheet.
