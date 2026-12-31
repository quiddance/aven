# QUI-618 · One-shot Settings heading delivery

Keep the original heading from the transient search effect. Use
[canReveal](../../core/Sources/AvenCoreDesktopBridge/DesktopSettingsDemand.swift)
for preflight. Apply the existing pane focus and top-scroll effects first.
After layout, call `completeLayout` once with that heading, the actual
mounted pane, a fresh context and the ordered static titles of the pane’s
laid-out anchors. Include headings below the fold. Exclude hidden, detached
or off-pane controls, editor contents, dynamic names and nested surfaces.
Do not log those inputs.

Require the current Settings focus, admission, destination scope, window,
capabilities and exactly one byte-identical title. The owner consumes the
matching request before delivering the anchor index. Use that index on
the same immutable anchor list immediately, with native scroll clamping.
Do not enqueue it. Missing or ambiguous targets leave the scroll position
alone. A callback for an earlier heading cannot consume a replacement.
Invalidate on context or focus loss even if the prior state later returns.
The one-way [Privacy departure](settings-demand.md) reconciliation still
applies. A successful reveal preserves the independent Back destination.

Reviewed 31 December 2026 against Aven 78e3a914, QUI-618, the
[Mac static catalog](settings-catalog.md), DesktopSettingsNavigation,
DesktopSettingsSearch and DesktopSettingsDemand. Run the synthetic
[owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopSettingsDemandTests.swift)
with `swift test --filter DesktopSettingsDemandTests` in isolated scratch.
The host must supply trustworthy layout and focus facts. No native pane
enumeration, scrolling, accessibility, motion or production route changes
are exercised by these tests.
