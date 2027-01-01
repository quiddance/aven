# Mac browser Find binding · QUI-677

On 1 January 2027 the isolated browser adapter followed Aven at
`ebe34b50`. [PageFindBar](../../../platforms/macos/Sources/AvenUI/PageFindBar.swift)
and [AvenStore](../../../platforms/macos/Sources/AvenKit/AvenStore.swift)
supply the UI requirements and the existing search owner. A committed edit
assigns the store query once. Directional controls and Return use store
commands. Dismissal uses the store's normal stop and page focus behavior.
Keyboard shortcuts remain with the browser.

Use a fresh host per mount. Attach after lifecycle startup. The binding
sends its first snapshot immediately. Refresh from observed page and store
inputs, then retire before closing the host. The binding watches dismissal
and external query writes synchronously because SwiftUI may coalesce them.
A new opening, target, document or explicit replacement seeds a newer
generation. An ordinary refresh never writes editor text. Only opening
or a changed focus request asks for selection. The store, live page,
tab and Chromium document must still match at delivery and deferred
navigation. Chromium assigns a new profileDocument at primary navigation
commit in [aven_engine.mm](../../../platforms/macos/chromium/embedder/aven_engine.mm),
including same-URL reloads. An absent token prevents binding.

The [wire](../../../platforms/desktop/find-wire/src/lib.rs) advances its
revision before queued callbacks. A rejected display update gets one
retry after pending edits, provided the binding and revision still match.
An explicit lost edit or navigation ahead of the accepted revision retires
the binding and clears the stale search on the matching document. Other
presentation failures preserve the query. Navigation rejected during
a pending edit is discarded. These guards cannot detect silent loss
without a subsequent revision or retract a command already sent.

Use the [shared labels](../../../platforms/desktop/find-ui/src/lib.rs)
for the supported en-US count pairs. DidReceiveFindReply can update
the total separately from the ordinal. For an intermediate pair such as
0 of 3, preserve PageFindBar's visible and spoken text via the existing
text wire until the next coherent pair. No independent localization
or request tracking runs in the binding.

This opt-in adapter does not qualify live IME, browser shortcut races,
focus, accessibility announcements, Chromium replies or pixel parity.

## Focused guest check

In the disposable browser build include [BrowserFindTests.swift](BrowserFindTests.swift)
in AvenUITests alongside QuickViewTestPage. Use the candidate's EidosHost
module, registered templates and linked presentation factory. Compile on
the Mac host. Run only `BrowserFindTests/testBrowserBinding` in the isolated
Mac guest, with a disposable home and a window session. The test opens a
key window. It binds the host directly to exercise a real field editor,
two commits before callback delivery, count and accessible label updates,
malformed packets, deferred actions, external replacement, document
replacement, reopen and failure retirement. Synthetic packets enter the
host callback. The projected SwiftUI mount needs separate browser checks.
