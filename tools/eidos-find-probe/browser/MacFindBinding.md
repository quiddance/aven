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

## Isolated build and focused guest checks

Use an Apple silicon Mac with Xcode selected and a clean checkout.
The build needs sibling checkouts of merged [Eidos #61](https://github.com/quiddance/eidos/pull/61)
`ce3c7a2b74a62684559bd1bfd017007b98723668` and Custos
`b0ffc57d7b1a659e912b1fc13515b89aa83adf62` with its release archive.
Only this isolated builder selects the new pin. With dependencies cached, run
`python3 tools/eidos-find-probe/browser/mac.py --build-tests`.
The script stages a temporary Swift package, substitutes MacFindPanel
at the AvenView Find call site, and links the combined Rust library.
It writes output and a hash receipt under `.local/find-browser` without
installing or launching anything. Omit the flag for the UI library only.

In the isolated Mac guest with a disposable home and window session,
stage the verified XCTest bundle and AvenKit resource bundle at their
original absolute build paths in an empty disposable location.
Set `AVEN_FIND_GUEST=1` only in that guest. Select only
`AvenUITests.BrowserFindTests/testBrowserBinding` and
`AvenUITests.BrowserFindTests/testBrowserPanel`. Both open key windows.
[The first test](BrowserFindTests.swift) binds the host directly to exercise
a real field editor, two commits before callback delivery, count and
accessible label updates, malformed packets, deferred actions, external
replacement, document replacement, reopen and failure retirement.
Synthetic packets enter the host callback. The second mounts the SwiftUI
panel, edits the projected field, changes the page document at the same URL,
and clicks Next, Previous and Close. A QuickViewTestPage records requests in place
of Chromium. PageFindBar remains the default and the presentation fallback.

## Projected controls · QUI-786

On 2 January 2027 the candidate at Aven `5c9c2aab` was reviewed against
Eidos #61 `backends/apple/ProjectedInput.swift` and the
[Mac capture checks](../visual/macos/FindCapture.swift). The earlier
`1480c279` composition checks do not establish results with the merged SDK.

The isolated [panel](MacFindPanel.swift) reports its mounted projection to the
guest fixture. A fallback appearance fails the test. The test checks the
SDK's alignment and active selection against the key window editor, then
delivers separate total and ordinal notifications through AvenStore.
It requires the mounted count to update in place from “0 of 3” to “2 of 3”,
with the spoken label “Match 2 of 3”, preserved caret and no repeat search.
After Close the projection must detach and all five controls must disappear.

This fixture hosts the panel in a test window. Verification in a running
browser still needs the [Find journey](../../../plans/eidos/find-journey.md)
with a disposable Chromium workspace, real page replies and independent
evidence of the shared projection. Store-only smoke checks cannot prove that
the field was mounted.
