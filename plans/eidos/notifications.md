# Shared notifications · QUI-730

Aven `1b820c60` and Eidos `b27be025`, checked 1 January 2027.
The references are [AvenToast](../../core/Sources/AvenCore/Feedback.swift),
[Mac controls](../../platforms/macos/Sources/AvenUI/ToastView.swift),
[Mac activation](../../platforms/macos/Sources/AvenKit/AvenStore.swift)
and [WinUI notifications](../../platforms/windows/WinUI/Toast.h).

## Lifecycle

The [shared owner](../../core/Sources/AvenCoreDesktopBridge/DesktopToastBinding.swift)
binds a regular window and a live selection. Present only feedback admitted
for the active unprotected Space. Rotate the generation when ownership or
input eligibility changes. Retire on loss of access. The tab, workspace and
toast identities stay with the owner. Pass the message, one Aven catalog
glyph and action availability to the [same view](../../platforms/desktop/desktop-view/src/toast.rs)
in both layouts. Use a new token and a strictly increasing revision per
presentation. Only the latest notification can act.

A passive message has a dismiss button. A background tab also offers
**Show opened tab** on Mac and **Switch to new tab** on Windows. Both
actions share one delivery. Recheck admission before acting on a returned
target. Never apply a target to a replacement notification. Clear the view
immediately after use or revocation. After a callback with no target, keep
the current view if its token still matches `displayedToken`. If the owner
retired it, clear the retired view even when the callback produced no action.
Reserve the clear revision through
`binding.clear()`. Close the host if revisions are exhausted. A rejected native delivery still
requires a successful explicit clear or closing the host.

Use the timer supplied by the owner. At rest the notification expires after
three seconds. Hover or keyboard focus cancels expiry. Start a fresh three
seconds only when both have left. Each new panel needs its own [presence report](toast-presence.md).
The [owner](toast-presence-owner.md) ignores reports from retired panels.
Check delivery for a stationary pointer over a replacement in the native
hosts before activation. Retire timers when hiding the view.

## Verification boundary

The [Swift fixture](../../tools/eidos-toast-check/main.swift) creates a
disposable workspace and a background tab. The [Rust peer](../../platforms/desktop/desktop-view/examples/toast_exchange.rs)
clicks actual Eidos controls. QUI-781 also dispatches pointer entry, button focus,
pointer exit and blur. Only blur restarts the full timer in this sequence.
Verify passive dismissal, replacement with
identical text, a stale timer, activation, expiry before delivery and reopening after a failed presentation. No
real tab is activated and no clipboard is accessed.

The component checks supply synthetic input. Native placement, presentation
over a live page, pointer and focus reporting, announcements, two-line
truncation, transition timing and reduced motion need separate checks.
Eidos was asked about missing container feedback, announcements, line
limits and animation support. Production notification hosts are unchanged.
