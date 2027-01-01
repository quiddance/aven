# Space disclosure · QUI-702, QUI-725 and QUI-726

Reviewed on 1 January 2027. Aven `de545190` supplies the reference
[Mac heading](../../platforms/macos/Sources/AvenUI/SpaceHeader.swift),
[Windows heading](../../platforms/windows/WinUI/SidebarSpaces.h),
[sidebar projection](../../core/Sources/AvenCore/SidebarProjection.swift)
and [scoped commands](../../core/Sources/AvenCoreDesktopBridge/WorkspaceBridge.swift).
The component SDK is Eidos `b27be025`. These changes are confined to the preview.

## Selection and input

Use [HeadingView](../../platforms/desktop/sidebar-view/src/heading.rs) once
for both platforms. Supply a visible Space name and catalog icon. Hover or
keyboard focus reveals a disclosure arrow. The accessible name is the Space
name. Announce Expanded or Collapsed separately. Mac offers Expand or Collapse
Pinned Tabs. Windows offers Show or Hide pinned tabs. Disabled controls emit
nothing. Pass the same selection to the [sidebar](../../platforms/desktop/sidebar-view/src/lib.rs)
and heading via `apply_with_heading`. Clear both if the window, Space,
collapse state or payload disagrees. Clear immediately on loss of permission.

Opt in with `headingActive` when presenting a regular window through the
[existing binding](../../core/Sources/AvenCoreDesktopBridge/DesktopSidebarIntents.swift).
The button sends the **observed** state. The owner checks that state against
the current snapshot. A valid request consumes the presentation. Execute
only with the scoped sidebar action and the expected Space in that window,
then refresh with a fresh token. Ordinary row-only presentations reject the
request. Do not execute the raw workspace toggle against a later selection.

## Checks and open work

The [Swift peer](../../tools/eidos-sidebar-check/main.swift) and
[Rust peer](../../platforms/desktop/sidebar-view/examples/sidebar_exchange.rs)
clear the denied selection before exercising both layouts on a second
disposable workspace. They collapse and expand the pinned section, check the
folder's visibility and reject retained controls after refresh and dismissal.
The original workspace remains unchanged. [UI tests](../../platforms/desktop/sidebar-view/tests/heading.rs)
cover hover, focus, selection mismatch, accessible details and stale events.

The [combined workspace](workspace-navigation.md) checks the request only.
This preview swaps glyphs immediately. The Mac reference uses a 140 ms
crossfade and 180 ms rotation with reduced motion respected. Eidos has a
separate local prototype for symbol transitions. Its publication, integration
and native motion checks are pending. Context menus, editing, final ordering
relative to Essentials, lock overlays, icon fidelity and paired renders
against main remain open.
