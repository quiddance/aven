# Enabled Traffic Control rules · QUI-783

The inactive [Traffic Control sheet](traffic.md) already presents each rule’s
enabled state. [DesktopTrafficPresentation](../../core/Sources/AvenCoreDesktopBridge/DesktopTrafficPresentation.swift)
accepts an explicit new state on the same single-use delivery as Match and
Space. Send `1|WINDOW|SESSION|REVISION|enabled|ROW:STATE`. The row is the
canonical zero-based decimal position in this revision. State is exactly
`0` for disabled or `1` for enabled. Rule and Space identifiers stay in Swift.

The owner checks admission, source, routing state, access and ordered
rule identities before applying the request. Reordering consumes the old
revision, so a delayed edit cannot affect the row now at that index.
Malformed actions and requests for the current state produce no effect
and consume the matching delivery. While a pattern needs correction,
only Cancel may consume it. A change updates just the enabled flag in a
draft copy, checks that the next frame fits, and returns `.edited`.
Present a fresh revision before requesting another preview or edit.

[TrafficRulesDraft](../../core/Sources/AvenCore/SettingsPresentation.swift)
continues to validate every pattern and destination, even for disabled
rules. [TrafficRule.matches](../../core/Sources/AvenCore/Preferences.swift)
skips disabled rules. Test a URL follows the first enabled match in draft
order or the fallback. Cancel discards the draft. Save returns proposed
preferences without writing them. A lock affecting a draft or saved
destination still withdraws the rules.

Reviewed Aven `ee5d760d` on 1 January 2027 UTC using [design](../../DESIGN.md),
[UI behavior](../../docs/UI_BEHAVIOR.md#links-website-profiles-and-traffic-control),
the [Mac checkbox](../../platforms/macos/Sources/AvenUI/ProfileSettings.swift),
[Windows dialog](../../platforms/windows/WinUI/TrafficControl.h) and
[Windows draft adapter](../../core/Sources/AvenCoreDesktopBridge/DesktopTrafficControl.swift).
[Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopTrafficPresentationTests.swift)
cover replay, order changes, malformed and duplicate state, rejected and
blank patterns, preview, Save, Cancel and changed access. Native pointer,
keyboard and accessibility behavior require separate verification.
