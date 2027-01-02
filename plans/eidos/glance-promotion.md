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

## Shared header · QUI-796

At Aven `ebcc6f9d` on 2 January 2027 UTC, using the same first-party
inputs above, the [header](../../platforms/desktop/settings-view/src/glance/header.rs)
combines a passive profile label, the existing address control and the
destination buttons. The [owner](../../core/Sources/AvenCoreDesktopBridge/DesktopGlanceHeader.swift)
supplies the display label without transmitting the page path. A click
consumes the opening across all three actions. Editing requires current
authorization. A permission prompt invalidates the opening.

Forward the owner's entire frame unchanged. The nested address belongs
to its window and token. Never combine it with another opening. Swift
retirement does not increment the revision. On navigation, prompt, lock
or teardown, retire the owner and drop the view or supply an empty frame
at a strictly newer revision. An equal revision leaves labels visible.
Remount for a new Swift session.

The [owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopGlanceHeaderTests.swift),
[view tests](../../platforms/desktop/settings-view/tests/glance/header.rs)
and paired layouts check editing and promotion, stale actions and
revocation. This covers committed standalone pages only, with Windows
limited to the primary window. The address lacks the native security
glyphs. A blank warning hint cannot distinguish secure from unknown on
Mac. The Windows profile announcement still lacks its prefix and Edit
Address lacks its configured shortcut. Editor presentation, placement,
focus, spacing and transitions remain native and unverified here.

## Hidden guest checks · QUI-797

On 2 January 2027 UTC the [synthetic fixture](../../tools/eidos-settings-probe/src/glance.rs)
used Eidos `85be1059`. [WinUI](../../tools/eidos-settings-probe/native/windows/GlanceHost.cpp)
at Aven `031995b5` passed twice. The [AppKit driver](../../tools/eidos-settings-probe/native/GlanceHost.swift)
on `ece1abc5` with the menu diagnostic completed the same edit and
promotion sequence at widths 860 and 620. It verified disabled controls,
old clicks and clearing, then **failed** the accessible name on all three
populated frames. At the first step the title was “Choose Space” but
AppKit reported “go down”. The strict check stays in place. With the same driver at Aven `e0650720`
and the unpublished Eidos candidate `a5d94919`, both Mac runs passed all
three accessible names and the interaction sequence. Two more Mac runs used the controls-only
[Eidos #63](https://github.com/quiddance/eidos/pull/63) revision `cf2ad929`
with the same Aven driver. Both passed the strict name and interaction
checks without the separate picker artwork changes.
Both drivers operated in isolated guests, without opening a menu, activating
a browser or using a real profile. This is not a pixel comparison.
