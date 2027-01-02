# Website Profiles host input · QUI-784

In the shared [Website Profiles preview](website-rules.md), the empty entry
field shows `example.com`. Its accessible name remains **Website host**.
The example is a placeholder and never reaches host validation.

Mac shortens a long host in the middle so the beginning and ending remain
visible. Windows shortens it at the end and keeps the full host in the
tooltip. Both layouts retain the complete text, including in the accessible
names for profile selection and removal. Truncation has no effect on the
exact host used for assignment.

**Add** and Return share one submission check. Both pause while an input
method is composing, including before the first visible edit and when
marked text matches a previously approved host. Ending composition with
the same text and profile restores the existing approval. A changed
committed value still requires owner validation. Ending composition alone
sends no request. The next explicit submission can consume the current
approval once. The field stays mounted. The change adds no focus requests,
shortcuts or animation.

## Evidence and limits

Reviewed Aven `0296f0a9` on 2 January 2027, including
[WebsiteProfileSettings.swift](../../platforms/macos/Sources/AvenUI/WebsiteProfileSettings.swift),
[SettingsWindow.h](../../platforms/windows/WinUI/SettingsWindow.h) and
[UI behavior](../../docs/UI_BEHAVIOR.md).
The [shared view](../../platforms/desktop/settings-view/src/website_rules.rs)
uses Eidos `c665fe3` input placeholder, composition and text layout APIs.
[Synthetic tests](../../platforms/desktop/settings-view/tests/website_rules.rs)
inspect the placeholder, full label, tooltip, truncation flags and enabled
state. They exercise composition, cancellation and submission on both
layouts. Native input methods, assistive technology and rendered text
remain unverified.
