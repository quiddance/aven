# QUI-581 · Inactive site permission owner

[DesktopPermissionPrompt](../../core/Sources/AvenCoreDesktopBridge/DesktopPermissionPrompt.swift)
exercises one synchronous presentation lifetime on the browser owner's
serial executor. No shipping caller, ABI, permission service, persisted
choice or engine callback is introduced. Coordinate future activation
with Lorica QUI-550 and QUI-551. Their integration remains unverified.

## Host contract

- Bind to one window. Reuse DesktopPageNavigation.Identity for the native
  page, tab, profile, document and admission epoch. Rotate the epoch on
  replacement or a transition away and back, including during close.
  Supply a fresh request generation for each new grouped request. Retire
  the binding permanently via `retire()` on teardown, even mid-read or
  mid-close. The binding remembers used generation UUIDs until retirement
  and rejects reuse after replacement, absence or window mismatch.
- Supply a synchronous current-owner read. Return nil for a retired or
  inaccessible target. Report temporary loss of eligibility separately.
  Mac eligibility includes key window and absence of an attached sheet.
  Windows requires the correct foreground owner and panel admission.
  Keep Windows automatic opening limited to eligible unshown nonquiet
  requests. A presentation expresses desired visibility only. Native
  hosts own actual open, prompt-shown notification, capture, focus and
  close handling. Never translate loss of eligibility into dismissal.
- Refresh on changes, including presentation, timing and capability.
  A quiet request requires an explicit open. Only the latest token can
  start an action. Choices need actual visibility and a fresh matching
  read. Supply the native grouped temporary-grant capability and decision
  gate. Windows enforces its 500 ms delay. Explicit dismissal remains
  possible before that delay. Failed attempts require a fresh projection.
- A valid choice consumes the token before closing. The closure must
  finish synchronously and leave the same eligible request readable
  with visibility false and other fields unchanged. Explicit dismissal ignores only the decision timer before and during close. On Windows the
  post-close read reports foreground and target eligibility separately
  from panel visibility. Report the native request's elapsed-time gate
  independently too. A change during close invalidates the attempt. Nested calls are
  refused. After a matching second read the shared state records one
  answer and returns a named decision and opaque scope for immediate
  use only. Never dispatch a delayed target or cast native enum ordinals.
  Asynchronous popover closure, including Windows pointer capture release and Glance, needs separate lifecycle
  qualification before integration. Native final authorization stays in place.

## Evidence

Reviewed Aven draft `20f9fbc4` against main `8c70288d` on 31 December 2026.
[AvenCore](../../core/Sources/AvenCore/PageActions.swift#L95) owns open,
replacement and one-answer state. [Mac presentation](../../platforms/macos/Sources/AvenUI/PermissionBubble.swift#L13)
and [request handling](../../platforms/macos/chromium/embedder/aven_engine.mm#L6917)
supply the visibility and grouped decision behavior. The
[Windows prompt](../../platforms/windows/chromium/site_permission.h#L110)
owns its timer and shown state. [Pinned page actions](../../platforms/windows/chromium/window.cc#L22565)
recheck ownership after closing. These native paths remain unchanged.
[Focused synthetic tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopPermissionPromptTests.swift)
exercise the owner contract without windows, browser data or grants.
