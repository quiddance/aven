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
The build needs sibling checkouts of merged [Eidos #65](https://github.com/quiddance/eidos/pull/65)
`920cb43701b89963f67cf692dbbeda907c3195fc` and Custos
`b0ffc57d7b1a659e912b1fc13515b89aa83adf62` with its release archive.
The shipping build keeps its existing SDK pin. With dependencies cached, run
`python3 tools/eidos-find-probe/browser/mac.py --build-tests`.
The script stages a temporary Swift package, substitutes MacFindPanel
at the AvenView Find call site, and links the combined Rust library.
Check `make build-status` before and after. The session uses
`stage/find-browser`, prints a JSON hash receipt, and retires its outputs
without launching or installing anything. For guest verification, run the
builder and the verified bundle transfer in the same supervised session.
Complete the transfer before the session exits. Omit the flag for the UI library only.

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

The panel test uses a test window. The Chromium mode below verifies part of
the [Find journey](../../../plans/eidos/find-journey.md) independently of
the panel test. Store-only smoke checks cannot prove that the field mounted.

## Chromium guest mode · QUI-786

Use `python3 tools/eidos-find-probe/browser/mac.py --chromium-journey` on the
build host instead of `--build-tests`. Save the printed receipt.
Require `chromium_journey: true` and verify the receipt
against the candidate library before packaging it in a separate signed
guest-only Chromium bundle. Never install this library in a normal browser.

[The driver](ChromiumFindJourney.swift) runs **after Chromium starts**. The
launch wrapper must independently verify the exact executable, guest, empty
profile slot and desktop session **before launch**. Use a disposable VirtualMac
guest with graphics hidden, audio muted, external networking blocked and no
personal data. DNS and background networking flags alone do not isolate the
process. Run only the dedicated candidate, using a fresh mode-0700
`/private/tmp/aven-find-<uppercase UUID>` directory H with one empty mode-0700
`tmp` child. Leave `profiles`, `fixture` and `result.txt` absent. Chromium
creates `profiles` before the UI loads. The driver creates `fixture` exclusively.

Pass these environment values in a clean guest environment. Expand H first.

```text
HOME=$H
CFFIXED_USER_HOME=$H
TMPDIR=$H/tmp/
AVEN_FIND_GUEST=1
AVEN_WORKSPACE_PATH=$H/fixture/workspace.json
AVEN_FIND_RESULT=$H/result.txt
```

The exact argument vector after the executable follows, one argument per
line. Unreviewed additional arguments, even ones added during startup, fail
the gate. Refusals identify a category on stderr without echoing arguments.

```text
--no-first-run
--no-default-browser-check
--no-startup-window
--disable-sync
--disable-background-networking
--use-mock-keychain
--mute-audio
--disable-extensions
--host-resolver-rules=MAP * ~NOTFOUND
--user-data-dir=$H/profiles
--aven-find-journey
about:blank
```

Require normal exit and exactly `PASS: Chromium Find` followed by LF in the
fresh result. Missing output, timeout, fallback or a failure line fails the
run. The temporary [controller](../../../platforms/macos/Sources/AvenUI/AvenWindow.swift)
setup skips external URL handling, preview, update and subscription startup,
Dock restoration, onboarding and smoke execution. It supplies a separate
pasteboard, empty media roots and explicit workspace. No smoke file changes.

On 2 January 2027 the driver followed Aven `be207252`, including
[NavigationInput](../../../core/Sources/AvenCore/NavigationInput.swift),
[Chromium page callbacks](../../../platforms/macos/chromium/embedder/aven_engine.mm)
and the Find store and projection above. It creates two script-free local
files, checks the committed pages and an in-memory compositor response,
opens Find through the store command and edits the projected AppKit field.
It compares positive Chromium replies with the visible and spoken count,
invokes Next and Previous relative to the first ordinal, checks zero and
clear states, closes and reopens, then switches tabs while searching. The
retained query must produce one match on the second page instead of three.
Zero can be an intermediate engine state. This narrower check does not
establish final negative reply timing, shortcut delivery, pointer hit testing,
page draft retention, highlight appearance or the entire Find journey.

## Two isolated browser runs on 2 January 2027

Aven `b765dd0b` and merged Eidos #61 `ce3c7a2b` ran twice in separate
hidden, offline Mac guest sessions. Each used a fresh workspace with audio
and clipboard sharing disabled. Both processes exited zero with the exact
success line. The projected field remained active for edits, the count
tracked navigation across three matches, switching tabs dismissed Find
and the second page returned one match when Find reopened.

An earlier build refused the directory check before testing Find. The
revised check compares the physical path with Darwin realpath and reports
individual guard failures. Both subsequent guest wrappers returned nonzero
during cleanup. Notification services still held files, so the wrappers
left them alone. A separate check after restart verified both guest roots
absent and the VM stopped. The browser assertions passed. The wrappers
still require a separate cleanup check in this situation.

| Artifact | SHA-256 |
| --- | --- |
| Host build receipt | `8d9c494ff0494a6651d04c22ed4c2d0a2817c59d2cd62250ebdbb45a6ba9ac18` |
| Signed browser | `59feb361f7ba4d8e5b05d0c1c03698eb65371e6d533ce679f596c689bf455507` |
| Signed UI | `5360907c8904f1b78e714f405768c73ff1b61ecff1433776e7eef429687e0dce` |
