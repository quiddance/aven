# QUI-682 Manage Spaces board

On 30 December 2026 the implementation review used Aven `afa2544e` and Eidos
`d3d5f3b`. Aven's [SwiftUI manager](../../platforms/macos/Sources/AvenUI/SpacesManager.swift)
and [WinUI manager](../../platforms/windows/WinUI/SpacesManager.h) show a row
of 268-unit cards with independent lists, an active outline, an unlock prompt,
move controls and a final creation button. SwiftUI binds the move controls to
column permissions. WinUI also disables them for locked cards. The
[Core visitor](../../core/Sources/AvenCoreDesktopBridge/DesktopSpacesManager.swift)
skips locked rows and distinguishes hidden pane facts from visible choices.
These are source observations. No third-party application was inspected.

The [shared board](../../platforms/desktop/library-view/src/board.rs) accepts
only trusted display projections. Bind a fresh session UUID to each window
opening, project only visible choices, and map each increasing revision to its
own Core snapshot. [Core redaction](../../core/Sources/AvenCore/SpaceProtection.swift)
retains the Space name. Each locked card receives its freshly approved name
for the heading and action labels, without profile, tint or rows. The owner
supplies permissions and must revalidate the emitted session, revision, Space
and target before acting, then refresh or dismiss even after rejection. The
same Eidos tree serves both clients. A revision retires all previous button
targets while preserving card and list containers until removal or relock.

[Component tests](../../platforms/desktop/library-view/tests/board.rs) exercise
Eidos layout, labeled buttons, permission changes, stale events, reorder and
relock. Horizontal scrolling needs upstream support for a viewport around the
row. Overflow can leave cards unreachable. Still pending are native focus,
screen reader and visual checks, live owner integration, complete sidebar
presentation (Essential tiles, split panes, favicons, nesting and drag),
editor and menu presentation. Edit uses text. Template icons use Eidos
semantic fallbacks where host templates are unavailable. No default activation.

Calling `clear()` permanently retires this opening on dismissal or access
loss. Mount with a fresh opening UUID to resume. A malformed newer projection
clears the displayed content but permits recovery with a later valid revision.
