# QUI-680 · Regular sidebar footer

Reviewed 1 January 2027 at Aven `afa2544e`. Behavioral sources are
[UI behavior](../../docs/UI_BEHAVIOR.md), macOS AvenUI
`AvenView.swift`, `SidebarFooter.swift`, `DownloadViews.swift` and Windows WinUI
`SidebarSpaces.h`, `SpacePicker.h`, `DownloadViews.h`. The outer button opens
Library Downloads on Mac. Windows opens the Downloads flyout, which separately
offers Open Downloads Library. The inner plus requests Create New or the
owner-specified direct New Tab action. Docking swaps the ends.

[Shared view](../../platforms/desktop/sidebar-view/src/footer.rs) uses Eidos
`d3d5f3b` selectable rows and content buttons. The owner delivers ordered,
visible, fitting Spaces with full accessible names and a fresh presentation
when routing changes. Both hosts must load `assets/icons/AvenIcons.ttf` and
supply Aven Interface Icons glyphs from
`platforms/desktop/icons/aven_font_icons.h`. It must revalidate all intents,
perform navigation and own menu availability. Clear the mount on access loss.
Automation identifiers are `sidebar.downloads`, `sidebar.create` and
`sidebar.space.<id>`.

[Headless interactions](../../platforms/desktop/sidebar-view/tests/footer.rs)
cover action routing, selection commands, retained identities and retirement.
The view is inactive. Horizontal scrolling, centered reveal, edge fades
and Space press timing remain separate. Do not pass overflowing content as if
it fit. No native parity claim for focus, high contrast, reduced motion,
private lock overlays, emoji, hover preview, transfer animation, menus or
platform geometry. Browser routing and E2E remain unchanged.

## Regular window · QUI-867

The [window owner](window-owner.md#regular-window-footer--qui-867) now mounts
this same component on request. On an idle Mac the outer button reads
View Library and proposes opening Downloads in Library. On Windows it reads
Downloads and proposes opening the flyout. Selecting a Space uses its ID
even when two names match. The other end proposes Create New. These checks
stop at the proposal. The window has no live browser connection.

## Native targets and actions · QUI-868

Reviewed 2 January 2027 UTC against Aven main `40c5a02f`.
[AvenView](../../platforms/macos/Sources/AvenUI/AvenView.swift)
and [SidebarFooter](../../platforms/macos/Sources/AvenUI/SidebarFooter.swift)
size each target at 28. Windows [SidebarStyle](../../platforms/windows/WinUI/SidebarStyle.h)
uses the same [header button size](../../platforms/desktop/prototype/appearance.h).
The shared footer now sets explicit minimum dimensions as well as width
and height. This prevents the default 32-unit content minimum in Eidos
`20a9906b` from expanding buttons. Five Mac choices fit at 292, six Windows
choices at 288. The 320 sidebar still leaves 240 for Find at width 560.

The [common fixture](../../tools/eidos-settings-probe/src/footer.rs) on
`e6cc219c` passed twice in each isolated [Mac](../../tools/eidos-settings-probe/native/WorkspaceHost.swift)
and [Windows](../../tools/eidos-settings-probe/native/windows/WorkspaceHost.cpp)
guest. Both use the regular toolbar mount. They check idle labels, selected
Space, size, order, platform gaps, reversed ends, exact action bytes and
stale input after clear. The first attempt reused toolbar tokens and both
guests refused the second frame. New frames use independent toolbar
presentations. A [fixture check](../../tools/eidos-settings-probe/tests/host.rs)
now exercises the sequence before guest runs.

These checks omit live browsing, bottom anchoring beside the real page,
physical input, assistive technology, animation and image comparison.

## Long tab lists · QUI-869

The [regular window](../../platforms/desktop/desktop-view/src/lib.rs) now
keeps a single Eidos scroll region around [pins and tabs](../../platforms/desktop/sidebar-view/src/lib.rs).
The Space heading, Essentials and footer remain outside it. Consume or
withdraw the footer without replacing the rows or removing their height
constraint. The older standalone sidebar uses its original mount.

Checked on 2 January 2027 UTC against main `40c5a02f`, the sidebar sources
above and the QUI-868 controls. [Layout and identity tests](../../platforms/desktop/desktop-view/tests/support/sidebar_scroll.rs)
exercise both toolbar and page roots. A 64-row list initially reached a
height of 2,388 in a 700-unit window without the footer. The corrected
layout constrains the list before, during and after a grant. The tests
also check short lists, resize, Find identity and stale controls.

The [Mac](../../tools/eidos-settings-probe/native/WorkspaceHost.swift) and
[Windows](../../tools/eidos-settings-probe/native/windows/WorkspaceHost.cpp)
guests each passed twice at `9173ab58`. Grow from one to 64 tabs, check
that the last tab begins offscreen, reveal it through the native scroller
and confirm the footer stays still without dispatching another action.
These checks use synthetic toolbar hosts. Real wheel and trackpad gestures,
Space-specific offset restoration, overflows in other sections and pixel
and motion parity still require separate checks.

## Paired footer captures · QUI-871

Checked on 2 January 2027 UTC. The [common sample](../../tools/eidos-settings-probe/src/footer.rs)
mounts the same FooterView with Work and Home. Compare both selections, both
dock positions, light and dark, idle at 1×. Both guests ran main and the
candidate twice. All repeats were byte-identical. Compare every pixel in
each full viewport with [the paired runner](../../tools/desktop_snapshots.py).
The dashboard baseline remains main `40c5a02f` with Eidos `20a9906b` in
the candidate. No accepted snapshots were replaced.

| Host | Candidate | Viewport | Exact states | Changed pixels |
| --- | --- | --- | --- | --- |
| [Mac](../../tools/eidos-settings-probe/visual/macos/README.md) | `42cd5d37` | 320 × 44 | 0 of 8 | 9,422 of 112,640 |
| [Windows](../../tools/eidos-settings-probe/visual/windows/README.md) | `2ce0ee08` | 320 × 52 | 0 of 8 | 9,008 of 133,120 |

Mac uses the original sidebar body and idle buttons. The host initially
expected the previous two-case count. The successful run required eight
cases and nine files per rendering. On Windows, a bare 44-unit reference
produced a 46-unit bitmap and failed the dimension check. The comparison
now includes the native 52-unit reserved area from AvenView and appearance.h.
The Windows-only collector correction leaves both renderers and the Mac
collector unchanged. No images were cropped or scaled.

The Mac candidate has a blue selection against main's neutral fill.
The Windows candidate announces selection but lacks the native fill.
The idle glyphs also differ. QUI-872 tracks corrections. These captures
exclude private status, active transfers, hover, input, overflow and motion.

Paired report SHA-256 values are
`931823b8d6b268982710ebedf94e16e96da59a8130ddaf12abe9e50c7c0100e5`
on Mac and
`d5ca10874bdd47b9912675ba24f3ebaa51a68b23c16e87728a973b0ae7a34d6e`
on Windows. The Windows transfer receipt identifying both runs is
`91f2dea95d801e52f23f790ae241dc12fbad3cb2f1ea365e3508009436779b26`.

## Pointer feedback · QUI-873

Checked 2 January 2027 UTC against Aven main `40c5a02f` and Eidos
`20a9906b`. The [shared footer](../../platforms/desktop/sidebar-view/src/footer.rs)
binds Eidos `button_feedback` to both outer buttons and the existing
selectable Space buttons. The owner still controls the resting selection
and receives clicks through the same scoped callbacks.

- [AvenView](../../platforms/macos/Sources/AvenUI/AvenView.swift) uses a
  10% primary fill for the selected Space.
  [SidebarHover](../../platforms/macos/Sources/AvenUI/SidebarStyle.swift)
  adds 8% on hover or 14% on press behind the label. AppKit replaces the
  resting fill during feedback, so the selected button requests the combined
  17.2% or 22.6% opacity. Eidos resolves label color and applies the 140 ms
  ease-out hover transition when Reduce Motion permits it. The shared control
  keeps its single 7-point radius. SwiftUI draws the hover layer with radius 8.
- [SidebarSpaces](../../platforms/windows/WinUI/SidebarSpaces.h) and
  [DownloadViews](../../platforms/windows/WinUI/DownloadViews.h) use
  [header buttons](../../platforms/windows/WinUI/SidebarStyle.h).
  Their hover brush uses 12% primary and the
  [pressed opacity](../../platforms/desktop/prototype/appearance.h)
  is 14%. High contrast changes the foreground and resting selection,
  keeping these feedback opacities. Eidos updates both regular and
  `SubtleButtonStyle` brushes in place.

Implementation references in the pinned Eidos checkout are
`crates/eidos/src/button.rs`, `backends/apple/EidosHost.swift` and
`backends/windows/appearance.h`. The [headless test](../../platforms/desktop/sidebar-view/tests/footer.rs)
checks the emitted feedback commands, selection changes, palette changes,
control identity and click delivery. Physical tracking, press cancellation,
reduced-motion playback and hover pixels still need native verification.

## Idle selection · QUI-872

On 2 January 2027 UTC, the shared footer at `2a626767` reused the
[tab row palette](../../platforms/desktop/sidebar-view/src/tab_icon.rs)
and native selection policy from Aven main `40c5a02f` (AvenView,
SidebarStyle and SidebarSpaces). The Windows collector checks the
candidate selection as well as the reference. The guest captures use
Eidos `20a9906b`. Unchanged main images and both repetitions were
byte-identical for all eight states on each platform.

| Platform | Changed pixels before | After | All pixels | Matching frames |
| --- | ---: | ---: | ---: | ---: |
| macOS | 9,422 | 9,122 | 112,640 | 0/8 |
| Windows | 9,008 | 1,216 | 133,120 | 0/8 |

The Windows differences cover only Downloads, 152 pixels per state.
Mac still differs on the selection and glyphs. QUI-874 tracks both.
The interactive workspace checks passed twice in each isolated guest.
Those checks cover delivery and retention, separate from raster comparisons.
The matrix test now inspects its owned UI before Eidos transfers it to
the host. It still checks all eight states, exported root construction,
invalid arguments, selection updates and cleanup.

Paired report SHA-256 values are
`3e44b0d19c473dae7a679f74d990f9192637d7d5327c72b0b3ef57ee2c904d06`
on Mac and
`d47f4211e84423b296552116e84a2cd16623718ad71859c8740a0f0b460b8b01`
on Windows. Windows transfer receipt SHA-256 is
`3c99ca0100b2d5a31f023d12e37b57cbd7bf8f610a039368e51aeb6efacdfe9b`.

## Native footer artwork · QUI-874

On 2 January 2027 UTC the [shared footer](../../platforms/desktop/sidebar-view/src/footer.rs)
at `dd334e64` used [Eidos #65](https://github.com/quiddance/eidos/pull/65)
(`920cb437`). Aven main `271a93bc` supplied both native references.
Both main and candidate repeated byte for byte in the isolated guests.
The comparison covers two appearances, two dock sides and two selected
Spaces at 100% scale. It includes every pixel, with no masks or tolerance.

| Platform | QUI-872 differences | QUI-874 differences | Exact frames |
| --- | ---: | ---: | ---: |
| macOS | 9,122 | 2,340 / 112,640 | 0/8 |
| Windows ARM64 | 1,216 | 0 / 133,120 | 8/8 |

Windows uses the regular Aven Books glyph in a decorative WinUI FontIcon,
matching [DownloadViews](../../platforms/windows/WinUI/DownloadViews.h).
The [collector](../../tools/eidos-settings-probe/visual/windows/Capture.cpp)
requires the correct font and size and checks focus and pointer exclusion.
The Downloads button keeps its action and accessible name.

On Mac the [collector](../../tools/eidos-settings-probe/visual/macos/ProfileCapture.swift)
registers the original Space, Books and plus artwork. Each button has one
decorative template image. The host supplies label colors at mount time.
Using templates alone at `7bb61a7c` left 8,076 differing pixels.
Following [AvenView](../../platforms/macos/Sources/AvenUI/AvenView.swift),
selection uses 10% of the primary label's own opacity. The [component test](../../platforms/desktop/sidebar-view/tests/footer.rs)
checks tint changes and selection on retained controls. All eight reference
frames matched the earlier Mac trial. Glyph rendering and selection edges
still differ. The template mount is opt-in for the collector. The regular
Mac workspace keeps the existing glyph path. Live theme changes, active
transfers, hover, motion, keyboard navigation and assistive technology are
outside the comparison. QUI-874 remains open. Neither browser route changed.

The paired report SHA-256 values are
`4b22ef8bf2fcc16247bfb8f94d5fd45465bd6037fa0688f691e5ea73303eab5f`
on Mac and
`c72c6812de3ada8ea005891fc22916b2a4b1bd29384aace49d488f8e91134580`
on Windows. Windows transfer receipt SHA-256 is
`8fe523da56fa3f0e24fb63c311e49c1a01a8447e5f34c03ebbe835b08b5fde2d`.
