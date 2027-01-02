# Glance destinations · QUI-795

The inactive standalone header reuses the [existing menu](../../platforms/desktop/settings-view/src/session_menu.rs)
and the same Space destination rows as Move to. The
[Glance view](../../platforms/desktop/settings-view/src/glance.rs)
places the primary action and Choose Space together. On Mac the primary
action includes the ⌘O hint. Both actions are disabled when the opening
is unavailable. If only the current destination is disabled, the user can
still pick an eligible Space from the menu. Closing the menu leaves the
page alone. A new opening retires both controls. No new animation runs.

## Ownership and limits

The [shared owner](../../core/Sources/AvenCoreDesktopBridge/DesktopGlancePromotion.swift)
accepts an admitted, committed web page in a standalone Glance. Windows
requires a live independent session in the primary window. The Mac host
must supply fresh store and access evidence, the current selected Space,
and a unique lifetime token for the page instance. The native page
identifier also identifies the Glance, so it cannot double as this token.
Invalidate on closure, replacement and same-address navigation.

Only shell labels, availability, position, platform style and the session
and revision needed for delivery cross to the component. The current
destination is a zero-based index. The primary action and menu share one
delivery. A choice uses its position even if labels repeat. On receipt,
the owner checks the current access, navigation, labels and destinations
again. It proposes either adopting a page or reloading it. Neither action
runs in the preview. Consent, locks, vetoes, page transfer, window focus
and source closure remain with the native path.

The preview disables unavailable Mac targets that would ignore a native
click. Choose Space has a visible title while the native controls show
a chevron. The Windows tooltip lacks the configured shortcut. Eidos was
asked about independent action availability with custom primary content
and an icon-only menu. Native keyboard handling, accessibility, Quick View,
window transitions, reduced motion and visual comparisons remain open.

## Verification

On 2 January 2027 UTC, first-party inputs were Aven main `1e654a7d`,
[Mac Glance](../../platforms/macos/Sources/AvenUI/Glance.swift),
[WinUI Glance](../../platforms/windows/WinUI/GlanceWindow.h),
[session ownership](../../core/Sources/AvenCoreDesktopBridge/DesktopGlance.swift)
and Eidos `85be1059`. At Aven `56e86496`, the
[owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopGlancePromotionTests.swift)
and [view tests](../../platforms/desktop/settings-view/tests/glance.rs)
cover access changes, protected Spaces, legacy sessions, malformed frames,
command replay, simultaneous clicks and the native menu budget. Both
[paired layouts](../../platforms/desktop/settings-view/examples/search_exchange.rs)
sent the primary action and the second of two equally named Spaces
to the [Swift fixture](../../tools/eidos-settings-check/main.swift).
The fixture checked the expected Space identities, rejected replay and
verified the workspace stayed unchanged. No browser, page transfer or
user profile was involved.
