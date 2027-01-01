# QUI-686 Active Folios list

On 1 January 2027, source review of Aven `43f6682e` found the
[SwiftUI list](../../platforms/macos/Sources/AvenUI/FolioPane.swift)
and [WinUI panel](../../platforms/windows/WinUI/FolioPanel.h)
place New Folio above scrolling results, distinguish the selected document
and show “No matching Folios” for an unsuccessful search.

The [shared list](../../platforms/desktop/library-view/src/folios.rs) uses
Eidos `d3d5f3b` selectable rows and Aven plus and document template keys.
An empty unfiltered list leaves New Folio above blank results. Use opaque
UUIDs minted for this opening only. Never supply actual file or document
identifiers as row tokens. The owner supplies approved
titles, order, filtered state and permissions for one opening. It must
revalidate each revision and target and refresh after any action or refusal.
On access loss or dismissal, clear permanently and mount a fresh opening
to resume. No editor or file operations run here.

[Component tests](../../platforms/desktop/library-view/tests/folios.rs)
check selection updates, empty results, actions, malformed frames, stale
events and revocation. Native focus and screen readers remain unverified.
Search, capability gating, status badges, recovery, trash, import and document
management live outside this active-list slice.

## Verification in the [shared drawer](workspace-navigation.md)

On 1 January 2027 the [combined tests](../../tools/eidos-settings-probe/tests/library_sections.rs)
used 32 synthetic entries and fixed text measurements for both layouts.
Initially a tall list expanded the drawer beyond the window. Allowing the
drawer and the section to shrink kept the navigation rail and scroll area
inside the host. Selection refreshes replace buttons and retain the scroll
viewport. A new grant retires the prior drawer even when revocation and
restoration arrive in one update.

A local AppKit harness in the isolated Mac guest passed twice. It filtered,
cleared, scrolled to Sketch 32, selected it and checked that the same scroll
view retained its offset within one point. Revocation removed the controls
and detached buttons could no longer act. This used a programmatic scroll
and button actions. Wheel and touchpad input, keyboard traversal, native
Windows layout, assistive technology and comparisons to main remain open.
