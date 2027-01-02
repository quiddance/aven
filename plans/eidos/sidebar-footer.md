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
