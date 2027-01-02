# Inactive Swift window owner · QUI-575

[DesktopWindowTransfer](../../core/Sources/AvenCoreDesktopBridge/DesktopWindowTransfer.swift) binds a regular workspace window to one root for its lifetime. The caller serializes all interaction on the owner thread. Use a new transfer for a new root. No client route uses it.

Each synchronous send consumes a window revision. A complete [window frame](window-frame.md) embeds the [sidebar](sidebar-intents.md) and [command](command-selection.md) encoders’ bytes unchanged. Refresh with the same live command bar while open. Omit it on dismissal and supply a new bar for a new opening or context. Only successful sends with current workspace and access revisions enable delivery. A rejected send invalidates admission. Stop input, discard queued intents, retire Find and successfully send a higher explicit clear or close the root before reuse.

The host supplies the current document identity and [Find owner](find-intents.md). Retire it before replacement. Seed each new generation with its session query and bind to the transfer’s root only after successful delivery. Commit authoritative replacements with the owner’s replace method after acceptance. Echo the latest ingested edit revision for count updates. Pass the last accepted frame’s Previous, Next and Close availability to the Find adapter. A disabled button intent is ignored before any session change, even if it claims a newer query revision. Typed submit and edit delivery remain independent of these buttons. An enabled Close retires that generation. Drain events in order and recheck eligibility before dispatching deferred navigation.

Version 1 expects the compact, key-sorted Rust event envelope. The Swift reader checks exact re-encoding and live window, Space and revision before passing the payload to its component resolver. Targets and effects still require owner admission before execution. No payload is logged or stored.

## Evidence

Reviewed 31 December 2026 using Aven `b64a0881`, the contracts above, the [Rust host](../../platforms/desktop/desktop-view/src/host.rs) and [Eidos #26 embedding limits](https://github.com/quiddance/eidos/blob/511fc14368bb1be5459189e08f09a102ff529f39/crates/eidos/src/embedding.rs). [Focused Swift tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopRootFrameTests.swift) compare two synthetic presentations and a clear with [shared frames](../../platforms/desktop/desktop-view/tests/fixtures/window-v1.jsonl), substituting runtime window, sidebar token and session identities and normalizing JSON key order. They resolve [returned events](../../platforms/desktop/desktop-view/tests/fixtures/window-events-v1.jsonl) and exercise failed delivery, access changes, stale actions, edit and close. These checks do not establish native routing, focus or browser behavior.

On 31 December 2026 the QUI-575 review of Aven `89d73d10` found that the window owner retained button availability without checking it on delivery. The [Find adapter](../../core/Sources/AvenCoreDesktopBridge/DesktopFindIntents.swift) now checks the decoded action before changing the session. The root frame test verifies that rejected button actions preserve the editor, query revision and binding, that a live veto still blocks deferred navigation and that Close works after an accepted refresh enables it.

## Optional regular toolbar · QUI-649

Pass a synchronous `toolbarSelection` reader at construction to bind the
[toolbar owner](toolbar-owner.md) to the same workspace and regular window.
Without the reader the existing frames stay unchanged. With it, every
successful nonempty frame includes the original version 1 toolbar object
under `content.toolbar`. A nil read denies the entire send. Return nil
on lost access, and rotate selection identities on replacement as in the
toolbar contract. Use weak captures if the reader's owner retains the root.

The toolbar supplies its own page and revision numbers. Root clears and
failed presentations can advance the outer revision independently. The
sidebar stamp must still match after the initial selection read and again
after delivery and the final selection read. A failed send retires all
bindings even if the bytes reached the view. Follow the clear or close
procedure above before accepting input again.

A `toolbar` event carries the original toolbar action string in the
window envelope. The root checks the window, Space and revision before
reading the selection, blocks nested sends and resolution during the
read, then checks the sidebar stamp again. Resolving one current toolbar
target consumes both toolbar tokens. Other components keep their own
action lifetimes. No action is executed by the transfer.

Reviewed 31 December 2026 UTC against Aven `1b751c71`,
[regular selection checks](../../core/Sources/AvenCoreDesktopBridge/DesktopPageScope.swift)
and [toolbar binding](../../core/Sources/AvenCoreDesktopBridge/DesktopToolbarBinding.swift).
[Focused tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopWindowToolbarTests.swift)
use disposable workspaces and synthetic envelopes. They cover address
and navigation actions, peer isolation, failed sends, stale and replayed
tokens, denial, clearing and access changes during reentrant reads.
They do not exercise native toolbar placement or browser dispatch.

### Find lifetime on toolbar-equipped roots

Review of Aven `f1970dcb` found that the numeric Find document alone
could survive a native document replacement at the same URL. A Find
presentation now requires a real toolbar page. Continuing an existing
generation also requires the same [toolbar lifetime](../../core/Sources/AvenCoreDesktopBridge/DesktopToolbarBinding.swift)
before sending. Supply a new generation and initial query on replacement.
Address-only empty or Folio states remain available without Find.

Before ingesting Find events, reread the displayed selection and check
the root again. A failed selection check retires the root bindings.
Consuming toolbar tokens alone preserves this observation. The focused
window toolbar tests cover unchanged refreshes, same-URL replacement,
recovery, empty selection and edits after toolbar token consumption.

### Background tab menu in the regular window

QUI-801 reuses the [sidebar menu](sidebar-view.md) and [Move to](move-menu.md)
in both layouts. Supply the optional `content.tab_menu` object with the
Space heading and toolbar. Leave out the command bar, page focus handoff
and empty search. Find may remain open. Each `tabMenu` event carries
the existing menu payload for the current window revision. A sibling
action retires the opening. No command runs in this preview.

Pass a live expression for host availability to `resolveTabMenu`. The
[window owner](../../core/Sources/AvenCoreDesktopBridge/DesktopWindowTransfer.swift)
samples it after reading the displayed selection. Call `retireTabMenu()`
synchronously on dismissal or a change that withdraws permission, including
during delivery. The opening and sidebar token must still match. A selected
Folio is distinct from an empty window.

Reviewed 2 January 2027 UTC against Aven main `1e654a7d` (`TabSidebar.swift`
and `SidebarSpaces.h`), draft `fd0c9b98` and Eidos `4091166d`.
[Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopWindowTabMenuTests.swift)
and [host tests](../../platforms/desktop/desktop-view/tests/host.rs) exercise
revocation and replay. The [paired check](../../tools/eidos-desktop-check/main.swift)
uses two identically named Spaces. Duplicate, Show in New Window, move to the
other Space and New Space target a background tab while preserving selection,
address and Find field identities and the query `東京 / café`. Browser
dispatch, native popup positioning, keyboard tracking, focus and transitions
remain unverified.

### Rename while Find stays open

QUI-813 continues the consumed Rename action with the existing
[inline editor](sidebar-view.md#inline-tab-title--qui-812). The next window
revision keeps the heading and rows, the Find document and its live query.
It renews the toolbar actions for the same page and navigation mode.
Address-only toolbars also retain page identity. A new page or a sibling
action cannot inherit an earlier editing session.

The host supplies current access and selection for presentation, edits,
completion and Windows retry. Call `retireTabMenu()` on success, dismissal
or withdrawal. Clear the root after rejected delivery. A failed Windows
save can resume only on the submitted window revision. The synthetic
exchange exercises a background row, Return, duplicate rejection and
Windows retry. It checks the original tab selection, address and Find
controls, query and workspace revision without writing the new title.

Sources checked 2 January 2027 UTC were Aven main `23767030`, TabSidebar.swift,
TabDrag.swift and SidebarSpaces.h, and the QUI-812 shared editor. See
[window tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopWindowTabMenuTests.swift)
and [host regressions](../../platforms/desktop/desktop-view/tests/support/rename.rs).
These checks do not establish native keyboard delivery, focus restoration,
persistence, accessibility, motion or pixel parity.

### Change Icon while Find stays open

QUI-819 mounts the [existing tab icon form](sidebar-view.md#change-icon--qui-814)
in the regular window. Only the consumed Change Icon choice can open it.
The handoff carries its menu and tab IDs alongside the existing form.
A mismatched source, reused opening or sibling action retires the editor.
The window cancels pending page focus even when Find is closed. Windows
requests focus on the Emoji field as it mounts. The controls for the
page, address and Find stay mounted. Validation runs against the original
target and returns a ticket, keeping the draft out of the save action.

On 2 January 2027 UTC we checked Aven main `23767030`, the existing
QUI-814 editor and the QUI-813 window owner. The [paired exchange](../../platforms/desktop/desktop-view/examples/find_exchange.rs)
with the [Swift owner](../../tools/eidos-desktop-check/main.swift) exercised
a background tab on both layouts, a Mac emoji, a Windows preset, retry
and cancellation. [Host tests](../../platforms/desktop/desktop-view/tests/support/tab_icon.rs)
and [owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopWindowTabMenuTests.swift)
include stale saves and focus requests. This is an opt-in composition.
Native modality, focus delivery, dimensions, keyboard and screen reader
behavior, motion, persistence and visual comparisons remain open.

## Essential badges and New Tab help · QUI-843

The inactive regular window reuses the [Essential badge](sidebar-view.md#essential-counts--qui-825)
and [New Tab control](sidebar-view.md#new-tab-row--qui-830). The
[window owner](../../core/Sources/AvenCoreDesktopBridge/DesktopWindowTransfer.swift)
can send cached counts, current shortcut help, both or neither. It samples
admission after the toolbar read. A Mac host supplies the display of its
current binding. The Windows owner supplies the shortcut and accelerator.
This delivery never reads a service or creates a new keyboard command.

The [shared host](../../platforms/desktop/desktop-view/src/host.rs)
checks the current window revision, platform and sidebar presentation.
Omissions clear previous decorations, including during the handoff to
Rename or Change Icon. Stale frames leave newer state alone. A malformed
current frame revokes the display. The tab, page and Find controls retain
their identities through ordinary updates.

Reviewed 2 January 2027 UTC against Aven main `40c5a02f` and the existing
QUI-825 and QUI-830 bindings. The [Swift](../../tools/eidos-desktop-check/main.swift)
and [Rust](../../platforms/desktop/desktop-view/examples/find_exchange.rs)
peers exercise a synthetic cached inbox and New Tab help on both layouts,
withdraw them and restore them before invoking New Tab. Tests cover
[window admission](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopWindowTabMenuTests.swift),
[scope and replacement](../../platforms/desktop/desktop-view/tests/support/decorations.rs),
[Rename](../../platforms/desktop/desktop-view/tests/support/rename.rs) and
[Change Icon](../../platforms/desktop/desktop-view/tests/support/tab_icon.rs).
Native tooltips, badge geometry, assistive technology, keyboard routing and
animated transitions still require comparison in a full browser.

## Ordinary folder menu in the window · QUI-844

The [regular window](../../platforms/desktop/desktop-view/src/host.rs)
attaches the [existing folder commands](sidebar-view.md#ordinary-folder-commands--qui-842)
to one visible header. The heading, toolbar and folder must describe the same
presentation. A tab menu, tab editor, command bar, empty search or pending
page focus cannot accompany the opening. The page, Find query and admitted
Essential badges remain mounted across a menu refresh.

The originating menu selects the route. Rename and Change Icon on a
folder cannot open an editor for a tab. A competing action, dismissal or
replacement retires the opening. The [owner](../../core/Sources/AvenCoreDesktopBridge/DesktopWindowTransfer.swift)
checks sidebar admission after reading the header, then confirms the
header is still current. It checks the toolbar selection before and after
sampling the header for a command. Hosts must synchronously retire the
menu when the header loses ownership, including during callbacks.

Reviewed 2 January 2027 UTC against Aven main `40c5a02f`, the shared
sidebar menu and the retained window. [Rust host tests](../../platforms/desktop/desktop-view/tests/support/folder_menu.rs)
and [Swift owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopWindowTabMenuTests.swift)
cover overlapping presentations, ticket changes, competing actions,
identical destination labels and replay. The [paired exchange](../../platforms/desktop/desktop-view/examples/find_exchange.rs)
uses the [desktop owner](../../tools/eidos-desktop-check/main.swift).
This inactive path stops at a proposal. Native menu placement and
dismissal, keyboard and assistive technology behavior, motion, and
mutation of a real workspace are unverified.

## Sidebar artwork in the window · QUI-845

The [window owner](../../core/Sources/AvenCoreDesktopBridge/DesktopWindowTransfer.swift)
can authorize the existing [Essential](sidebar-view.md#shared-tab-artwork--qui-826-and-qui-827)
and [pin and tab](sidebar-view.md#pinned-and-regular-artwork--qui-829)
icons in a regular window. The toolbar, heading, active Space, profile
access and visible role must agree. The frame names the host style.
Subsequent deliveries use a [weak handle](../../platforms/desktop/desktop-view/src/host/artwork.rs)
with separate metadata and image buffers. Images stay out of the window
snapshot. The Mac adapter can prepare a legacy image asynchronously.
It must check the same scope again after preparation.

Each delivery addresses one presentation, tab and revision. A fresh
window frame removes the preceding artwork. Hosts can repopulate
eligible rows after a new grant. A non-Find interaction or explicit
revocation withdraws artwork. Losing authority while a frame is being
installed requires withdrawal after that installation returns.
Stale replies cannot clear newer images. The ordinary row allowance
is separate from Essentials. Exceeding it leaves new rows text-only.
A newer revision for an existing slot can use the globe if the image
exceeds the byte budget, including a retry after an initial miss.

Reviewed 2 January 2027 UTC against Aven main `40c5a02f`, the retained
window, and the QUI-826 and QUI-829 owners. The
[Swift](../../tools/eidos-desktop-check/main.swift) and
[Rust](../../platforms/desktop/desktop-view/examples/find_exchange.rs)
peers deliver a synthetic Mail image and two globe fallbacks on both
layouts. [Host tests](../../platforms/desktop/desktop-view/tests/support/artwork.rs)
and [owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopWindowTabMenuTests.swift)
cover stale replies, limits, denied access, cancellation and replacement.
No browser or service is connected. Native redraw between successive
deliveries, motion, hit testing and full-window visual parity remain open.

## Regular window footer · QUI-867

The [owner](../../core/Sources/AvenCoreDesktopBridge/DesktopWindowTransfer.swift)
can now supply the existing [footer](sidebar-footer.md) together with a
regular toolbar and Space heading. Find can remain open. The owner supplies
an integer width from 256 to 480, all visible Space IDs in order and the
catalog glyph for each symbol. The selected glyph must match the heading.
Decline hidden, private, protected, partial or overflowing lists. Revoke
on loss of fit, focus or authorization. Refresh the window after a request.

The [slot](../../platforms/desktop/desktop-view/src/host/footer.rs) reserves
at least 240 layout units beside the footer. A narrower viewport withdraws
the controls. Right docking exchanges the two ends only. The window still
draws the sidebar on the left. Only short, vertically fitting sidebars and
idle download names are qualified here. No menus, command overlay, direct
New Tab, empty page action or focus request accompanies this grant.

The owner rechecks window, Space, sidebar presentation and current selection
before returning a single proposal. A new frame or a non-Find interaction
withdraws the previous grant. The paired [Swift](../../tools/eidos-desktop-check/main.swift)
and [Rust](../../platforms/desktop/desktop-view/examples/find_exchange.rs)
exercise checks the two outer actions and switching Spaces while preserving
Find, the toolbar and the page. [Owner checks](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopWindowToolbarTests.swift)
and [view checks](../../platforms/desktop/desktop-view/tests/support/footer.rs)
also cover refusal, replay, resizing and batch retirement.

Reviewed 2 January 2027 UTC against Aven main `40c5a02f`, the sidebar and
Downloads sources in [the footer notes](sidebar-footer.md) and the shared
window at `c3cbc06b`. Browser actions, active counts, real focus, native
motion, reduced motion and visual parity remain open.

## Archived Tabs beside the page · QUI-870

The [regular page host](../../platforms/desktop/desktop-view/src/host/library.rs)
can replace the sidebar with the existing [Library drawer](library-rail.md),
Archived Tabs header and search results. Only Archived Tabs and Back are
available in this opt-in path. Require a live ordinary page, an eligible
Space, a width from 360 to 480 and at least 240 units remaining for the page.
Decline a simultaneous sidebar footer, menu, command overlay, rename, empty
page, artwork delivery or page focus request. Opening interrupts any pending
page focus request, including when Find is absent.

The [Swift opening](../../core/Sources/AvenCoreDesktopBridge/DesktopWindowArchive.swift)
uses [archive scope](library-scope.md) across eligible regular profiles.
Match the original page, window, Space, owner context and editor. Read
current focus, composition and restoration status before committing an
edit synchronously. Keep the query out of queued window events. Stale search
results cannot replace a newer generation. Verify a restore against the
current record and revision before returning a proposal.

Back closes the drawer. A host must retire its Swift opening on loss of
fit or access, and publish a normal sidebar frame before reopening.
Discard stale input from both the hidden sidebar and the retired drawer.
A fresh opening gets a new identity. Dropping the transfer retires the
retained editor. The toolbar, page and Find keep their identities.

Reviewed 2 January 2027 UTC against Aven main `40c5a02f`, the existing
[Library owner](library-archive.md), native Library views referenced in
[the rail notes](library-rail.md) and Aven `e957c018`.
[Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopWindowToolbarTests.swift)
and [component tests](../../platforms/desktop/desktop-view/tests/support/archive.rs)
exercise rejection, coalesced updates, focus cancellation and teardown.
The [paired exchange](../../platforms/desktop/desktop-view/examples/find_exchange.rs)
exercises both layouts with a synthetic query, Clear, restore and Back.
The tests do not mutate a real archive. Native gestures, opening and closing
motion, assistive technology and exact visual parity remain unverified.

## Downloads beside the page · QUI-875

The opt-in [Downloads mount](../../platforms/desktop/desktop-view/src/host/library.rs)
uses the same regular-page opening, width, sidebar exclusion, focus and Back
rules as Archived Tabs. The host chooses one section at mount. The Mac
footer requests Library Downloads. Windows still requests the compact
flyout and can enter this section separately through Library. Neither
request opens a section until the owner sends an authorized frame.

The [shared opening](../../core/Sources/AvenCoreDesktopBridge/DesktopWindowDrawer.swift)
validates the active page, window, Space and owner context for either section.
The [Downloads owner](../../core/Sources/AvenCoreDesktopBridge/DesktopWindowDownloads.swift)
uses one request ticket per accepted response. A replacement invalidates prior
row actions even under the same query. A queued Back action remains valid
for the same displayed editor and generation while progress changes. After an
edit, a stale Back cannot dismiss the new results. This preview scopes all results to the
selected regular profile, including All Profiles. The
[owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopWindowToolbarTests.swift)
exercise repeated queries, request replay, loss of access and reentrant changes.

A Downloads grant carries the opening, style, width, search generation,
searching flag, revision, selection lifetime and a filtered
[Downloads frame](../../platforms/desktop/download-view/src/lib.rs).
Revision and lifetime start at one. Each refresh advances revision with a
fresh token. Lifetime cannot decrease and must advance after a query change.
The same editor, header, toolbar, page and Find survive progress refreshes.
Results scroll beneath the header. An accepted edit withdraws prior rows
and filters immediately. An empty result requires the owner's empty reason.
The section accepts one current row, menu, filter, reselect or Back proposal
per grant. Only the owner can authorize a subsequent refresh.

This inactive host keeps at most 65,536 opening IDs and Downloads tokens
combined per window. It refuses further grants at capacity instead of evicting
replay protection. Back requires an ordinary sidebar frame and a fresh
opening to return. The host must reserve the existing Downloads menu budget
and supply the current narrow layout signal and validated glyph availability.

Reviewed 2 January 2027 UTC against Aven main `40c5a02f` LibraryView.swift,
WinUI/LibraryView.h, Aven `2a626767` and Eidos `20a9906b`.
[Component tests](../../platforms/desktop/desktop-view/tests/support/downloads.rs)
cover both layouts, queued events, malformed and retired frames, independent
scrolling and footer routing. The [paired exercise](../../platforms/desktop/desktop-view/examples/find_exchange.rs)
uses synthetic data to request Filter reset and Pause from the Downloads
menus. It never touches a file, starts a transfer or changes browser state.
Native hover delivery, focus, motion and visual parity remain unverified.
