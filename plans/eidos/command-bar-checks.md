# Windows command bar motion reference checks · QUI-508

Reviewed 31 December 2026 for [QUI-516, win.command](windows.md#qui-516). The [original component tests](../../platforms/windows/Tests/command_bar_motion_test.py), compiler helper, CommandBar, CommandScrim, SidebarMotion and appearance sources match between baseline `41899e44` and review `3e7d8cb4`. Both cases passed during Windows component discovery. The complete run recorded **320 tests, 323.794 seconds, four failures** in download hover and tab drag hash checks. Preserve the [full result](baseline-results.md#broad-host-discovery).

The tests extract production methods and use the [compiler helper](../../platforms/windows/Tests/links_settings_test.py#L17-L53) to execute C++20 fixtures with warnings as errors, ASan and UBSan. These are controlled host checks. They do not show a real window, route input or measure rendered frames. The proposed replacement checks still require a candidate.

Follow the [migration gate](../eidos-desktop.md#L72). Keep [browser E2E](../../platforms/windows/Tests/pinned_command_bar_motion.ps1) unchanged. Before adapting a component assertion, obtain explicit review and demonstrate equivalent or stronger checks exercising the active implementation with sanitizer coverage at native boundaries. Pair each deterministic trace below with native evidence of the outcome in the [Windows interruption requirements](../../docs/UI_BEHAVIOR.md#L1460-L1464) and [editor guidance](../../DESIGN.md#L105).

**Shared** means the future portable presentation, session identity and ordered effects, using the [command session owner](rules-shared.md#L12) for command behavior. **Host** means the Windows adapter, including Island focus, control lifetime, capture, rendering and Chromium callbacks. Record both sides of the same transition. The current fixtures exercise WinUI logic with doubles, including simulated reentry.

## Reopen focus

[Fixture lines 12–86 and 153](../../platforms/windows/Tests/command_bar_motion_test.py#L12-L153) exercise [focus request and cancellation](../../platforms/windows/WinUI/CommandBar.h#L943-L1002). For every case, fail on any diagnostic callback (line 35). Log Island claims, editor focus and selection separately. Verify actual keyboard destination and selected address on rapid Escape then Ctrl+L.

| Test lines | Required owner evidence | User-visible outcome |
| --- | --- | --- |
| 88–93 | Host reuses a loaded editor without another Opened event. Exactly one Island claim, one field focus and one select-all, both subscriptions gone immediately. | Typing replaces the address immediately. |
| 95–104 | Host receives Opened before load with zero focus. Deliver Loaded then replay both callbacks. Exactly one focus and one selection total. | Late events cannot reselect over typing. |
| 106–117 | Host receives Loaded while Island rejects focus. Zero field focus. Accept on Opened then replay Loaded. One focus and one selection total. | The editor becomes usable when the Island is ready. |
| 119–127 | Shared cancels and advances presentation, then requests again. Replay old Opened after load. Host records no focus and keeps the new Loaded handler live. | A stale popup cannot steal or cancel the next focus request. |
| 128–131 | Cancel the new request from inside host layout. Recheck eligibility before focusing, with zero focus calls. | A cancelled editor stays unfocused. |
| 133–150 | Run seven independent invalidations before Loaded. Host changes foreground owner, starts capture, replaces popup or loses lifetime. Shared enters quit, starts composition or ends presentation. Replay after resetting foreground and capture only. Each pair gives zero focus and zero selection. | No delayed focus theft, selection loss or IME disruption. |

## End, fade and interruption

[Fixture lines 155–304 and 405–406](../../platforms/windows/Tests/command_bar_motion_test.py#L155-L406) substitute a clock and drive the real [dismissal](../../platforms/windows/WinUI/CommandBar.h#L787-L846), [transition methods and opening render callback](../../platforms/windows/WinUI/CommandBar.h#L2134-L2247), [menu](../../platforms/windows/WinUI/CommandBar.h#L577-L582), [quit](../../platforms/windows/WinUI/CommandBar.h#L465-L499) and [scrim operations](../../platforms/windows/WinUI/CommandScrim.h#L73-L105). Opening is simulated, including supplied root opacity. Alpha is normalized before native conversion. Zero during capture requests minimum hit-testable opacity. Keep [Windows timing](../../platforms/desktop/prototype/appearance.h#L148-L150) distinct from measured frames.

Read event strings as exact sequences. Check the first three rows **inside** every applicable callback. Correlate with [regular](../../platforms/windows/chromium/window.cc#L28263-L28269) and [private](../../platforms/windows/chromium/pinned_private_page.h#L668-L671) host handling. A restore request alone cannot establish actual focus return.

| Test lines | Required owner evidence | User-visible outcome |
| --- | --- | --- |
| 265–271 | E ends the shared session. Already unpresented, frequent results cleared, host root still visible at callback entry. | Preserve the original focus site before removing the editor. |
| 272 | S submits only after host popup closure. | Navigation cannot run under the open popup. |
| 288–291 | F requests focus return and N omits it. Both notify hidden with popup shut, root collapsed and hit testing off. | Keyboard, pointer and accessibility leave the dismissed surface before fade ends. |
| 306–316 | For each interruption at 1, 45 and 89 ms, dismiss twice at zero. Shared emits only EF. Host sets transparent pass-through style and samples strictly between zero and one at interruption. | Only the dimmer fades. New clicks reach the underlying window. |
| 317–324 | Reopen at each sample. Host restores layered-only style, starts at −6 DIP and preserves sampled alpha on first tick. Replay old close at absolute 120 ms. Popup open, root hittable, scrim shown, still EF. | No flash, lost clicks or stale dismissal. |
| 325–331 | Drive root opacity to 0.5. Scrim rises strictly above sample and below 1. Dismiss and replay stale open. Popup closed, partial alpha unchanged, shared sequence EFEF. | Reversing again does not brighten or reopen the editor. |
| 332–338 | Advance 90 ms. Host removes scrim and render subscription. Replay saved tick, still EFEF. | No lingering overlay or repeated focus return. |
| 339–344 | Dismiss during capture. EF, close pending, native target retained, no tick, layered-only style and alpha zero. | The outside press retains its release target without a visible fade. |
| 345–353 | Reopen while held. At half opacity old scrim remains logically invisible at zero. Settle to root opacity 1 with scrim still zero. Release and close old target. Popup open, root hittable, still EF. | Release cannot leak to the page or dismiss the new editor. |
| 354–357 | Host accepts quit key 9 during capture. Close pending at alpha zero. | Quit does not leave a visible dimmer over the prompt. |
| 358–366 | Independently fail host passive-style change and render registration. Each removes scrim immediately and emits exactly EF. | Neither failure leaves a blocking overlay. |
| 367–374 | Finish closing for a menu. Host removes scrim and tick. Reopen and invoke saved close. Scrim remains shown with only EF. | Menu is unobstructed and the new dimmer survives. |
| 375–381 | Disable motion during entry and tick. Host settles at Y zero and full opacity with no subscription. Dismiss and reopen with motion off, Y still zero. | Travel stops immediately and stays off on reentry. |
| 382–388 | Dismiss, accept quit key 7, replay interrupted close and accept cancellation for that key. Host popup and scrim remain closed, only EF. | Cancelling quit cannot resurrect a dismissed editor. |
| 389–391 | Shared accepts matching legacy draft with animation and restore enabled. Return true with ESF. | Private submission uses the intended target before focus returns. |
| 392–394 | Rebind during E with same draft, animation and restore disabled. Return false with EN. | No stale submission or focus return to the wrong target. |
| 395–398 | Reopen during E with matching draft and restore enabled. Return false with E alone. Host retains hit testing and open popup. | New session stays interactive without old navigation or focus return. |
| 399–402 | Retire lifetime during E. Only E survives, with clean sanitizer exit. | No late callback into a destroyed window. |
