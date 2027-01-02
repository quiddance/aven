# Find session transitions · QUI-553

[FindSession](../../core/Sources/AvenCore/FindSession.swift) is an inactive,
window-local policy for the desktop migration. Neither browser routes
commands through it yet. It reuses [FindAction](../../core/Sources/AvenCore/BrowserCommands.swift#L262-L268)
and accepts the direction, repeat and focus choices of a resolved Find
command. The adapter owns presentation, renderer IDs and focus delivery.

## Adapter contract

1. Create one session per window. Never share it between regular and private
   owners or persist the query. Use an opaque page ID that changes when a
   document is replaced, including reloads at the same URL. Reconcile selection
   with `pageChanged` before delivering commands and replies. Pass nil when
   the document goes away. The returned stop targets the retired document.
   Skip engine calls to destroyed pages.
2. Gate commands on the native page, input and composition state. Call
   `present` only after successful presentation. Bind field callbacks to
   the returned state’s `presentation` identity. Supply the current committed
   query on `submit`. An initial search resets counts. Continuation requires
   an active request and identical UTF-16 units. Clearing stops the search
   and leaves the editor open. Dismissal keeps the window's last query.
3. Apply effects in order. Associate each returned request token with the
   renderer request that accepted it. Never look up the latest token to
   label an older reply. Report failed dispatch through `rejected` before
   another command. Pass the current page and originating token to `receive`.
   A wrong token or page leaves state untouched. A pending count has an
   unknown total. Zero is a reported value. Preserve a provisional or final
   flag when delivered and pass nil where unavailable.
4. Dismiss with the same field identity. Supply the selected document only
   when page focus should return. Otherwise pass nil, including on failed
   presentation of an existing field. A stale dismissal has no effects.
   Recheck ownership, visibility and the current focus target before applying
   deferred native focus. Cancel queued focus on replacement or reopening.

## Source observations and open differences

Reviewed Aven `93ddcefc` on 31 December 2026 using Aven-owned sources.

- [Mac command resolution](../../core/Sources/AvenCore/BrowserCommands.swift#L121-L123)
  and [AvenStore](../../platforms/macos/Sources/AvenKit/AvenStore.swift#L873-L880)
  restart on explicit Find, including refocus. The
  [Mac embedder](../../platforms/macos/chromium/embedder/aven_engine.mm#L2894-L2922)
  compares UTF-16 and checks for a prior request. Its
  [reply handler](../../platforms/macos/chromium/embedder/aven_engine.mm#L1011-L1026)
  applies any nonnegative ordinal after clearing an explicit zero total.
- [Windows regular](../../platforms/desktop/chromium/desktop.cc#L23109-L23124)
  and [private](../../platforms/windows/chromium/pinned_private_page.h#L2340-L2394)
  preserve an open search on refocus. Both stop on embedded NUL. The
  [regular host](../../platforms/desktop/chromium/desktop.cc#L13265-L13312)
  also checks UTF-16 conversion before reaching the bridge. Reject malformed
  input in the adapter before conversion to Swift String.
- [Regular replies](../../platforms/desktop/chromium/desktop.cc#L10484-L10554)
  and [private replies](../../platforms/windows/chromium/pinned_private_page.h#L2318-L2338)
  retain nonnegative components and force the ordinal to zero when the
  stored total is zero. The regular path forwards the final flag. The private
  and Mac handlers omit it. Confirm the intended behavior for ordinal-first
  and inconsistent zero replies under QUI-539 before unifying these policies.

[Focused tests](../../core/Tests/AvenCoreTests/FindSessionTests.swift) use
synthetic page IDs and both host policies. Run `swift test --filter FindSessionTests`
with the pinned Custos dependency. These tests cover transitions only.
The [activation gates](../eidos-desktop.md#implementation-and-activation)
still require actual renderer request binding, native composition, page
lifecycle, focus, accessibility, visual evidence and unchanged browser E2Es.
No adapter, UI, engine or E2E route changes in this slice.
