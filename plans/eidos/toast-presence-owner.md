# Toast presence owner · QUI-781

[DesktopToastBinding](../../core/Sources/AvenCoreDesktopBridge/DesktopToastBinding.swift)
accepts a presence report on the same window, revision and token as
activation and dismissal. The owner reads ASCII
`1|WINDOW|REVISION|TOKEN|hold|HOVER|FOCUS`. Each flag is exactly 0 or 1.
Hover covers the panel and focus covers either toast button. Passive
toasts can still receive focus on Dismiss.

A report returns no action and keeps the token usable. Wrong envelopes
and malformed flags leave the current timer alone. For a matching report,
resample the live selection and owner evidence even if the flags repeat.
A changed target, generation or access retires the frame. The host
observes `displayedToken` for retirement and `pending` for scheduling.

Any positive flag removes the pending expiry. When both return to zero,
start a fresh [three-second delay](../../core/Sources/AvenCore/Feedback.swift)
only if there is no current timer. Repeated outside reports preserve the
deadline. Retired timer identities cannot dismiss a newer notification.

The inactive shared view mounts a fresh panel per revision. It sends no
initial outside report and the retired panel may never send an exit.
Each successful presentation therefore starts a new timer. Only presence
reported by the new panel can pause it. Native clients can retain presence
when reusing the same panel. Delivery of a new hover event under a stationary
pointer remains a native verification question. No extra clock, focus
request, animation or announcement is introduced by this binding.

Reviewed Aven `95a9430b` on 1 January 2027 UTC using [design](../../DESIGN.md),
[toast behavior](../../docs/UI_BEHAVIOR.md#toast-notifications),
[Mac toast](../../platforms/macos/Sources/AvenUI/ToastView.swift) and
[Windows toast](../../platforms/windows/WinUI/Toast.h).
[Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopToastBindingTests.swift)
exercise overlapping hover and focus, repeated exit, passive and actionable
buttons, replacement during a hold, delayed callbacks and authority loss.
