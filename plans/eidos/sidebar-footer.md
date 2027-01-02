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
The view is inactive. Eidos horizontal scrolling, centered reveal, edge fades
and press timing remain upstream gaps. Do not pass overflowing content as if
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
