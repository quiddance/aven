# Find in Page reference checks · QUI-508

Source map for Aven `298ad260`, reviewed 30 December 2026 against `03c75f16`. No execution result is implied. Join [Mac cases](macos.md#qui-513) and [Windows cases](windows.md#qui-513) to QUI-513. Follow [the migration gates](../eidos-desktop.md#how-to-prove-parity) and [native design guidance](../../DESIGN.md#L117).

Keep browser E2E unchanged. Before adapting any component test, run its original, prove equivalent or stronger assertions on the active replacement, and obtain explicit review. Shared means portable state and ordered effects. UI means the shared Eidos component with platform parameters. Host means native input, rendering, accessibility, focus and Chromium integration.

## Browser E2E to preserve

| Original path | Assertion sequence and boundary |
| --- | --- |
| [Mac default smoke](../../tools/smoke.py#L1018) · [page commands](../../platforms/macos/Sources/AvenUI/EngineSmoke.swift#L1898) | Load the shortcuts page. Issue Find through the store and set `needle`. Require three matches and initial ordinal `i` in 1…3. Next yields `(i % 3) + 1`. Previous returns to `i`. Dismiss resets the page count to zero. Preserve the selection-dependent start. This path does not type into the field. |
| [Mac remapped dismissal](../../platforms/macos/Sources/AvenUI/EngineSmoke.swift#L2030) | Default Escape dismisses the command bar. After remapping, Escape leaves it open and Control-X closes it. Open Find and send Control-X. Require Find hidden. This later default-suite check is separate from `find-in-page`. |
| [Mac error page](../../platforms/macos/Sources/AvenUI/EngineSmoke.swift#L4412) | `--error-page-only` opens DNS details by keyboard. A direct page search for `_` must yield a positive count and the details capture must succeed. Stop matching. This covers the engine API only. |
| [Windows prototype](../../platforms/windows/Tests/prototype_e2e.ps1#L5804) · `-FindOnly` | Ctrl+F must focus the named UI Automation Edit. Set `Juniper`. Require 1 of 3 and capture. Enter → 2, Shift+Enter → 1, Previous → 3, Next → 1. Preserve both keyboard and button routes. |
| [Windows exit](../../platforms/windows/Tests/prototype_e2e.ps1#L5823) | Refocus, set `absent zyx` → 0 of 0. Clear → Next disabled. Escape → Edit absent. Find the page Draft and require `draft before switching` unchanged. Alt+F4 → exit. This does not assert Previous disabled, exact keyboard focus or the pinned Chromium path. |

## macOS implementation-bound checks

[PageFindBarTests.testFindCountContrastAndPlacementOverLightAndDarkPages](../../platforms/macos/Tests/AvenUITests/PageFindBarTests.swift#L10) renders [SwiftUI Find](../../platforms/macos/Sources/AvenUI/PageFindBar.swift#L19) directly. Preserve all four combinations of 300 and 640 pt width, 100 pt height, 2× scale, light over black and dark over white.

| Existing assertion | Equivalent active UI or host check |
| --- | --- |
| Selected tab unwraps. Attach its test page with query `product`, active 1, total 5. | Bind the selected document’s snapshot to the active component. Verify displayed 1 of 5 and accessible Match 1 of 5. |
| Rendering produces an image. Every sampled pixel converts to sRGB. | Require the actual top-trailing overlay and readable samples in every combination. Use the original linearized red-channel calculation. |
| Surface at (160,40) differs from (160,16) by more than 0.5. | Check the upper gap independently using the original pixel offsets from the right and top. |
| Surface differs from (16,64) by more than 0.5. | Check the trailing gap independently. Do not infer full-window collision coverage from the offscreen overlay. |
| Maximum contrast across x = 250…311 and y = 50…77 exceeds 4.5. | Preserve the measured count-region threshold in both appearances. Verify actual digits, since a bright or dark sample alone cannot establish text identity. |

[AvenStoreTests.testFindCommandsFollowTheSelectedPageAndDismissWhenLeavingIt](../../platforms/macos/Tests/AvenKitTests/AvenStoreTests.swift#L615) uses test pages. Replay each step through shared commands and verify the host receives the corresponding effect.

1. Create A and B, select A, open Find and enter `needle`. Require presentation and A’s latest request text.
2. After Next the last request has continuation set to true. After Previous the last request has forward set to false. The test reads only the latest flags. Also check that each command appends a new request in the candidate.
3. Select B. Require hidden Find and a cumulative stop count above zero on A. Verify the stop occurs on departure separately. Reopen on B and require its latest request uses `needle`.
4. Open Location. Require Find hidden and command bar visible. New Tab closes the bar and leaves two tabs.
5. Reopen Find and close B. Require Find hidden and B absent.

[Dismissal](../../platforms/macos/Tests/AvenKitTests/ShortcutTests.swift#L75) must consume one layer per action. Command bar closes with Downloads retained, then Library closes with Find retained, then Find closes. The next dismissal returns false and selection stays unchanged. Preserve [⌘F, ⌘G and ⇧⌘G](../../platforms/macos/Tests/AvenKitTests/ShortcutTests.swift#L180) and [localized physical F](../../platforms/macos/Tests/AvenUITests/ShortcutLayoutTests.swift#L69) in host mapping and shared resolution.

## Windows implementation-bound checks

[SplitVisualTests.test_batch_commands_only_allow_the_current_find_popup](../../platforms/windows/Tests/split_visual_test.py#L337) compiles [WinUI ownership](../../platforms/windows/WinUI/PageFindBar.h#L144) and [surface admission](../../platforms/windows/WinUI/AvenView.h#L4740) against peers. Supply actual popup identity, visibility and composition from the host. Replay each independent admission decision in shared policy.

| Popup state | Required decision |
| --- | --- |
| Empty popup list | Allow batch. |
| Current open Find panel only | Reject ordinary browsing in the tested mode. Allow batch. |
| Same panel but Find flag false | Reject batch. |
| Find flag restored but popup closed | Reject batch. |
| Popup restored but composing | Reject batch. |
| Composition ended but competing surface active | Reject batch. |
| Competition cleared, tooltip added to Find | Allow batch. |
| Form popup added to Find and tooltip | Reject batch. |
| Form popup alone | Reject batch even with the fixture’s recognized form owner. |

Related checks constrain the shared decisions and host integration.

- [Capture](../../platforms/windows/Tests/developer_capture_ui_test.py#L42) starts eligible. Open Find or composition blocks capture. Active capture refuses Find and a second capture. Ending capture restores eligibility.
- [Regular paint](../../platforms/windows/Tests/local_form_test.py#L321) permits owned Find alone or with Recent Tabs but blocks history. A stale Find popup blocks paint. Removing it restores chooser-only paint without history. An extra popup blocks paint. This link uses the later fixture revision.
- [Private shortcuts](../../platforms/windows/Tests/sidebar_reload_test.py#L134) allow Reader with Find open until composition. Reload requires Find closed and no composition. [Private page actions](../../platforms/windows/Tests/library_focus_test.py#L372) require explicit Find allowance and reject an extra popup.
- [Dismissal](../../platforms/windows/Tests/download_recent_test.py#L151) routes to capture and Essential before Find. Ordinary Find dismissal leaves the hover open without native focus or with focus elsewhere. Find also dismisses before Reader. Focused private hover can dismiss first. Preserve separate owner counts and fallback Escape handling.
- [Shortcut dispatch](../../platforms/windows/Tests/shortcut_dispatch_test.py#L752) leaves inspector Ctrl+F unhandled. [Remapping](../../platforms/windows/Tests/shortcut_dispatch_test.py#L792) routes Ctrl+K to Find in scope and Ctrl+F to Add Split. [Bridge settings](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopShortcutSettingsTests.swift#L592) reject conflicting reassignment or reset until released. [Legacy mapping](../../core/Tests/AvenCoreTests/ShortcutControllerTests.swift#L6) preserves Russian Find priority and conflict reporting.

## Shared contract and remaining host evidence

[Desktop ABI checks](../../platforms/desktop/prototype/Tests/workspace_test.cc#L1148) exercise [FindAction](../../core/Sources/AvenCore/BrowserCommands.swift#L262) via [the bridge](../../core/Sources/AvenCoreDesktopBridge/DesktopFindAction.swift). Empty, null and invalid UTF-8 stop. The [C++ wrapper](../../platforms/desktop/prototype/workspace.h#L20) rejects embedded NUL before the C call. A space starts forward, café starts backward, and `word` continues in either requested direction. Preserve each input at the correct boundary.

- [Mac](../../docs/UI_BEHAVIOR.md#L1525) needs regular and private placement at the upper trailing edge, clearance for Reader, developer, split, load and VPN controls, adaptive contrast and repeated focus. Verify Return and Shift-Return, both arrows, Close and tab changes without refocusing a stale page.
- [Windows](../../docs/UI_BEHAVIOR.md#L1517) needs the 144–360 DIP responsive editor, explicit selection on Ctrl+F, native caret and high contrast focus, Ctrl+G and Ctrl+Shift+G, IME suppression and Recent Tabs input and accessibility blocking. Verify private query isolation, late reply rejection and disposal at close. Historical private results do not certify this revision.
- On both hosts exercise resize, dismissal, reopen, document replacement, accessibility announcements, web selection and reduced motion. Require 0 of 0 for an absent term. Clearing hides the count, disables both arrows and clears highlights. Check [batch close and move](../../docs/UI_BEHAVIOR.md#L5504) against veto and unaffected tabs. Record reference and candidate results separately, including which component received the input.

## Eidos dependencies for comparing the two implementations

The Eidos embedding consultation on 30 December 2026 confirmed that the [Folio pin](../../tools/folio-eidos/pins.json) at `20887b41` and published [Eidos host guide revision](https://github.com/quiddance/eidos/blob/69ffa54d3f9bbf6ef5d10251212123c74746ee19/docs/native-integration.md) have the same Git tree, `98b30e8d`. They support external hosting. The Find journey still needs the following [upstream work](https://linear.app/quiddance/issue/QUI-543) before acceptance.

- A control's automation identifier must survive reactive updates and remounts, independently of its spoken name. Verify this in AppKit accessibility and WinUI UI Automation.
- The host must distinguish committed edits from marked text. Exercise composition, candidate confirmation and cancellation with Japanese and Chinese input while results arrive. Selection and composition must survive updates.
- Return and Shift-Return must submit once in the intended direction. Verify that Escape first cancels active composition and respects the existing dismissal command afterward.

Aven owns requests, rejects results for stale tabs and windows, and restores focus to the originating page only while it is valid. Verify independent teardown in two windows with pending results. Record the actual upstream revision and both native outcomes before accepting these rows. The consultation alone provides no runtime evidence.

[Draft Eidos PR #4](https://github.com/quiddance/eidos/pull/4) at `aa890416` implements upstream input and identity changes. Both embedded desktop fixtures linked. Aven’s shipping pin is unchanged.

On 31 December 2026 the isolated [keyboard checks](../../tools/eidos-find-probe/README.md)
at migration head `ade3a38d` used [Eidos #12](https://github.com/quiddance/eidos/pull/12).
AppKit delivered one scoped submit per queued key press across a remount
and preserved marked text during a result update. Hidden WinUI delivered
programmatic Unicode edits to the correct roots. These results do not
establish browser shortcuts or physical IME behavior. Compare held Return
and Shift+Return on Windows as well as individual presses. Confirm whether
the reference repeats and how it treats a press that confirms composition.

The [layout results](../../tools/eidos-find-probe/geometry/README.md)
also require a live check at 144 DIP with a count. Both measured Close
buttons extended beyond the panel. Verify visible bounds, hit testing and
keyboard access before deciding whether this is a product gap.

### Paired rendering evidence

On 31 December 2026 [#317](https://github.com/quiddance/aven/pull/317)
compared the main controls at `a3cfd503` with the non-shipping Eidos #13
probe. The initial Windows ARM64 matrix matched 11 of 12 pairs. The light
360 DIP short-count pair differed by one pixel on the upper input curve.
All 20 Mac ARM64 pairs differed, even with the same SwiftUI backing.
See the [measurement details](../../tools/eidos-find-probe/geometry/README.md)
for conditions and limitations. Compare each platform against its own
main build. These are settled control captures. The real page, input
methods, motion, popup ownership and focus restoration still need the
browser journeys above.

### Capture sequence and resize

The isolated Windows #317 probe also ran a short query through 360 → 240
→ 360 DIP at 1×. In each group, A denotes main and B the candidate.
For light and dark together, ABBA at the first two widths then BAAB on
return produced 10 of 12 identical adjacent pairs. A cold BAAB followed
by ABBA at each width gave 13 of 16. Reversing the first capture removed
the light 360 discrepancy before resizing. A dark capture also showed a
single alpha-level change at (358, 36) on the outer edge.

A third diagnostic put both loaded controls at the same origin with
identical input bounds. Each theme started in a fresh hidden process.
Two immediate captures per control yielded 9 of 12 exact pairs. After
two compositor commits each followed by 100 ms, three more captures
per control yielded 15 of 18 exact pairs. The settled frames for each
individual control matched each other at every checkpoint. Main itself
changed at (199, 11) between initial and restored light 360 widths.
The candidate stayed stable. Preserve every mismatch, including this
reference variation. The evidence does not isolate a candidate defect.

With [Eidos #14](https://github.com/quiddance/eidos/pull/14), QUI-547
tested original Mac vector artwork and native label colors. All 20
mounted reference hashes matched the previous controls. The number of
unequal pixels fell from 35,802 to 12,176 across the 20 pairs. All 20
still differ. The four selected-query states contain all channel deltas
above two levels. The mounted check passed template and accessibility
assertions, but the separate plain AppKit host exposed the decorative
magnifier's cell in its accessibility tree. Referred to Eidos. Keep
these host configurations distinct in the evidence.

[Slice #318](https://github.com/quiddance/aven/pull/318) verified
that Eidos #15 excluded the magnifier view and its cell in both hosts
without changing the captured pixels. [Slice #319](https://github.com/quiddance/aven/pull/319)
used Eidos #16 to inherit the foreground when text is selected. The
editor restored the normal selection foreground when reused in another
field and inherited it again on return. The largest absolute channel
difference dropped from 53 to 2. All 20 mounted pairs still differ.
