# Shared sidebar controls · QUI-559

[SidebarView](../../platforms/desktop/sidebar-view/src/lib.rs) mounts inside a parent Eidos tree. It leaves transport, access control and command execution to its owner. No browser routes change. The [presentation model](sidebar-transfer.md) remains independently testable without Eidos.

## Ownership and input

Keep the returned view for the lifetime of the mount. On the UI thread call `apply` with the destination window and Space IDs and the current [presentation token and transfer](sidebar-intents.md). Forward missing data as `None`. The view discards previous controls on rejection, lock or scope change. A fresh grant starts a new set of controls even if revocation and restoration happen in one batch. Drop the view when retiring the mount.

AvenCore supplies order, disclosure, depth, active state and temporary selection. Each group uses its typed model key within a scope lifetime. Each pane has a separate tab target within its split. Title changes update both text and spoken labels without changing IDs. Buttons emit window and Space IDs with one action to activate a tab, activate a split pane, toggle a folder or request New Tab. The parent must revalidate every request against current access, scope and membership. Never queue or replay snapshots or log private display text.

## Presentation and evidence

Source review on 31 December 2026 used the QUI-559 request, Aven `16901056`, [sidebar behavior](../../docs/UI_BEHAVIOR.md#essentials-pinned-sections-and-tab-rows), [nested folder behavior](../../docs/UI_BEHAVIOR.md#nested-pinned-folders), [Mac controls](../../platforms/macos/Sources/AvenUI/TabSidebar.swift), [Windows tab status](../../platforms/windows/WinUI/SidebarSpaces.h) and [Eidos at 75139a99](https://github.com/quiddance/eidos/tree/75139a99879b82c9dc2425cd019a1764b37e2025/crates/eidos). The component uses Eidos keyed collections, selectable list item content and reactive accessible labels.

Folder labels use the full path and disclosure. Essential and split pane labels include their role. The active tab drives the selected trait. The text distinguishes active state from membership in a temporary selection. English labels, blank-title fallback, indentation, divider spacing and vertical pane arrangement are provisional. The current transfer omits shared Essential status and hidden selection counts. The view mounts every visible row. Native sizing, scrolling, localization, platform colors, focus, assistive technology, performance and motion require [separate qualification](../eidos-desktop.md#implementation-and-activation).

[Headless checks](../../platforms/desktop/sidebar-view/tests/controls.rs) inspect a synthetic Eidos tree and dispatch input using the [shared fixture](../../platforms/desktop/sidebar-ui/tests/fixtures/sidebar-v1.json). With the reviewed Eidos checkout beside Aven, run these from the view crate.

```sh
cargo fmt --all -- --check
cargo test --offline --locked
cargo clippy --offline --locked --all-targets -- -D warnings
cargo check --offline --locked --target aarch64-pc-windows-msvc
```

The cross-check compiles Rust for Windows ARM64. Browser input delivery, actual accessibility announcements and unchanged E2E suites remain unverified.

## Ordinary tab context actions · QUI-799

The [sidebar binding](../../platforms/desktop/sidebar-view/src/tab_menu.rs)
attaches an Eidos context menu to the existing list item. An opted-in
host delivers a fresh sidebar presentation and a separate menu session
for one regular, unpinned, unsplit web tab. Duplicate precedes Show in
New Window. The second item is omitted without a window capability.
Windows can disable either entry when a current ticket is unavailable.
A secondary click never selects the background tab. Retiring the menu
detaches it from that button. Other buttons keep their identities.

The [shared owner](../../core/Sources/AvenCoreDesktopBridge/DesktopTabMenu.swift)
checks the original row, window, Space, current selection, access and
availability again before returning a proposal. Resample admission,
including the exact sidebar token, before resolving. Each opening needs
fresh identifiers. Dismissal must retire the owner and withdraw the
attachment. The native host retains Windows tickets and responsibility
for cancellation or dispatch. No native browser actions run here.

On 2 January 2027 UTC the first-party references were Aven main
`1e654a7d`, [TabSidebar.swift](../../platforms/macos/Sources/AvenUI/TabSidebar.swift)
and [SidebarSpaces.h](../../platforms/windows/WinUI/SidebarSpaces.h).
At `89ed8d9a`, [Swift tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopTabMenuTests.swift)
and [Rust tests](../../platforms/desktop/sidebar-view/tests/tab_menu.rs)
cover changed rights, same-state refresh, disabled actions and both
queued click orders. The [Swift](../../tools/eidos-sidebar-check/main.swift)
and [Rust](../../platforms/desktop/sidebar-view/examples/sidebar_exchange.rs)
peers delivered both proposals from a background row on each layout with
the original workspace unchanged. Real popup placement, keyboard entry,
accessibility, focus restoration and visual parity remain open.

## Profile and split actions · QUI-804 and QUI-805

On 2 January 2027 UTC we checked Aven main `4c7d4e1c`, TabSidebar.swift,
AvenStore.openInSplit, SidebarSpaces.h, SpacesManager.h, SplitBoard.h and
window.cc. Open in Split View comes first on Mac and after Duplicate
and Show in New Window on Windows. Eligible rows can then include
[Website Profile](website-profile-menu.md) followed by [Move to](move-menu.md).
Each submenu uses its own session under one parent. A choice consumes
the whole menu, including a checked profile that needs no change.

The owner rechecks selected tab, pane order, profile access and the host
capability. Mac can show the action at four panes. Choosing it consumes
the opening without proposing a fifth pane. Windows requires nonzero
host evidence and a successful `splitRegularWindow(commit: false)`
preview in the correct primary or child window. The native
`QueryPinnedSplit` returns a Boolean. Only `PreparePinnedSplit`
issues a commit ticket. The preview does not call it.

At `bb8ed36d` with Eidos `cf2ad929`, the
[Swift driver](../../tools/eidos-desktop-check/main.swift) and
[Rust peer](../../platforms/desktop/desktop-view/examples/find_exchange.rs)
exercised seven proposals on each layout, including two identically
named profiles. The background row kept its selection state and Find
kept its query. Unit tests also cover expired evidence, scope aliases
and invalid menu sizes. Native tracking, execution, keyboard interaction,
focus, appearance and motion remain unverified.

## Pin an ordinary tab · QUI-806

At `a80d2fe3`, the same Eidos menu offers Pin after Move to on both
layouts. Only Mac inserts a divider. The owner counts that extra record
and rechecks the clicked row, selection, host availability and placement
without changing the workspace. On Mac, a row in a multi-selection uses a
different menu. On Windows the standalone entry requires a current
prepared ticket for a selected or metadata-backed row. Omit it when
preparation fails or the richer placement menu owns the action.

First-party references on 2 January 2027 UTC were Aven main `4c7d4e1c`,
TabSidebar.swift, SidebarSpaces.h and SpacesManager.h. On Windows,
SpacesManager appends Website Profile and Move to before Pin.
SidebarSpaces.AddMoveMenu supplies Move Up and Move Down separately.
The same paired peers now exercise eight proposals on each layout,
checking one-shot dispatch, background targeting, unchanged workspace
revision and Find continuity. This preview does not pin a real browser
tab or exercise native popup presentation.

## Folder placement · QUI-807

The [shared placement owner](../../core/Sources/AvenCoreDesktopBridge/DesktopTabPlacement.swift)
uses AvenCore folder paths and existing tab placement decisions. It
keeps identities and host tickets out of the view. The row menu sends a
choice index scoped to its opening. Resolution rechecks the path, label,
row, destination and current permissions. The folder heading and every
choice share the enclosing record and byte limits.

Mac lists eligible non-live folders before Move to. Windows appends
prepared placement actions after Move to, in order of Pin, Add to
Essentials and Move to Folder. It cannot offer standalone Pin alongside
the placement route. The preview omits an empty submenu. When every
folder is live, Mac declares the submenu before filtering and its empty
appearance needs a native check. New Folder With remains separate.

First-party references on 2 January 2027 UTC were Aven main `4c7d4e1c`,
TabSidebar.swift, SpacesManager.h, SidebarSpaces.h, DesktopRegularWindow.swift
and FolderTree. At `409da051` the paired check covers parent and nested
folders with identical leaf names on each layout and Add to Essentials on
Windows. It checks the proposal, replay, query and background selection.
Actual placement, focus and native popup appearance remain open.

## Copy Link · QUI-810

The same row menu offers Copy Clean Link and Copy Exact URL at the
start on Mac. These share the Core `BrowserCommand.pageLink` formatting
and confirmations used by the store. Windows offers Copy Link after
the split command and before Website Profile. It retains the complete
address including the query and fragment. Neither layout selects the
background tab or puts an address in the menu payload or event.

Pass host evidence only for the addressed tab and its current document.
Mac checks the unlocked page and window ownership. Windows requires
`CanUseManagerPage`. Recheck on dismissal. Advance the generation on
every navigation or replacement, even at the same URL. The owner also
compares the tab ID, original address bytes, access and profile. The
proposal holds the private text for the caller and redacts it from
diagnostics. It never writes the clipboard.

First-party sources on 2 January 2027 UTC were Aven main `4c7d4e1c`,
TabSidebar.swift, AvenStore.copyLink, BrowserCommands.swift,
SpacesManager.h and spaces_manager_native.h. At `f48dc7f0`, unit tests
include two tabs with the same URL and generation, stale navigation,
changed access, invalid tags and replay. The paired check uses a
synthetic address with a tracking parameter, retained query and
fragment. Clipboard integration, confirmation display, shortcuts and
native popup interaction remain unverified.

## Editing commands · QUI-811

On 2 January 2027 UTC we traced ordinary tab editing through Aven main
`72b07eaf`, TabSidebar.swift, AvenStore.swift, WorkspaceCommands.swift,
SidebarSpaces.h, SpacesManager.h and spaces_manager_native.h.
Mac groups Change Icon, Rename and Mute or Unmute after the link group
and before a divider and the split actions. Windows offers Change Icon
and Mute or Unmute together when the Space manager permits them.
A separately eligible Rename follows standalone Pin but precedes Pin
in the richer placement route. No action is rendered twice.

The owner checks the same row, host evidence and current mute state.
AvenCore computes the desired mute value on a copy. No audio changes
or editor launches occur. At `7c7f8878`, paired fixtures exercise
fifteen proposals per host on a background tab. Tests include stale
openings, missing or changed Windows tickets, both mute labels, both
Pin orders, mixed styles and aggregate size limits. Native execution,
focus, status feedback and exact visual placement remain unverified.

## Inline tab title · QUI-812

On 2 January 2027 UTC we checked the ordinary row against Aven main
`72b07eaf`. TabSidebar.swift and InlineTitle in TabDrag.swift submit on
Return, focus loss and disappearance while still editing. SidebarSpaces.h
handles Enter, Escape, composition, focus changes and a failed Windows
save. WorkspaceCommands.renameTab validates the name in AvenCore.

DesktopTabMenu hands its validated target to DesktopTabRename once.
The shared sidebar-view/src/rename.rs field starts with the displayed
title. Committed edits update a scoped draft. Only the current session
and revision can propose a save. Validation runs on a copy of the
workspace. The Windows failure frame keeps the raw draft and field,
and asks the user to press Enter to retry. An earlier loss of focus
cannot resubmit a failed save. A fresh opening gets a distinct field
even if the same session string returns within a batch.

DesktopTabRenameTests.swift and tests/support/rename.rs exercise stale
callbacks, composition, cancellation, focus guards, invalid drafts and
retry. The sidebar exchange at `10a9ab57` opens Rename from the row,
submits a padded Unicode title and exercises the Windows failure and
retry with the same neighboring control. These are synthetic checks.
Cancel and blur use explicit guarded calls pending Eidos event support.
Native focus and selection, Mac disappearance, keyboard and IME routing,
assistive feedback, persistence, motion and rendered comparisons remain
open. The shipping sidebar still uses its original editor.

## Change Icon · QUI-814

The ordinary tab menu grants one form for the addressed tab. The existing
[form](../../platforms/desktop/settings-view/src/profile_editor.rs) shares
its Emoji field, validation, submission and retry handling with the other
editors. Windows uses the existing named preset grid. Mac uses the eighteen
emoji buttons from the tab dialog. Its saved value can also be a named
symbol. Do not shorten that value on opening.

- Mac saves the chosen emoji on Save. Use Website Icon proposes an
  immediate reset. Empty input cannot be saved.
- Windows stages Use Website Icon until Save. Invalid text receives
  feedback on an attempted submission. A committed edit dismisses the
  old error. After a failed save, only the exact submitted choice can
  return for retry.
- Both guard against submissions during text composition. A changed
  grant invalidates the preview. The Windows browser can refresh a row
  ticket after unrelated changes. The preview closes more conservatively.

[DesktopTabIcon](../../core/Sources/AvenCoreDesktopBridge/DesktopTabIcon.swift)
validates proposals on a workspace copy. It shares editor actions and
the existing Windows validator. The source for this behavior on
2 January 2027 UTC was Aven main `23767030`, TabSidebar.swift,
SpacesManager.h, IconPicker, WorkspaceCommands.swift and DesktopSpacesManager.swift.
See DesktopTabIconTests.swift, [view tests](../../platforms/desktop/settings-view/tests/profile_editor/tab_icon.rs)
and [paired exercise](../../tools/eidos-settings-check/main.swift).
The standalone menu and form stop before persistence. Attaching the
dialog to the combined window, native emoji chooser, real text input,
focus, motion and visual verification are separate work.

## Clear on the divider · QUI-815

An opt-in presentation mounts a single Clear button beside the horizontal
separator before New Tab. Both layouts use the same keyed divider. Its
tooltip is Archive Tabs, and its accessible name includes the Space.
The Mac arrow and Windows trash symbol use Aven's existing catalog.

The host supplies explicit media availability and page identity for every
unpinned row in an ordinary unprotected Space. The Swift owner rechecks
the presentation, host access, tab membership, profile and close conflicts
and uses AvenCore's `canClear` for media exclusions. A streaming Mac page
is excluded. Windows also skips Folios, pending web navigations and
unavailable media observations. An empty eligible set disables the button.
A sibling action invalidates Clear. Clear consumes the presentation and
returns an ordered proposal. No tab is closed or archived here.

Sources checked 2 January 2027 UTC against Aven main `23767030` were
TabSidebar.swift, SidebarControls.swift, AvenStore.swift, SidebarSpaces.h,
desktop.cc and BrowserClose.swift. See
[owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopSidebarClearTests.swift),
[view tests](../../platforms/desktop/sidebar-view/tests/support/clear.rs)
and the [paired check](../../tools/eidos-sidebar-check/main.swift).
The fixture includes audible, meeting and picture-in-picture states.
Only the revealed state is mounted. Eidos was consulted about retaining
keyboard and assistive access while suppressing hidden pointer input.
Reveal, reduced motion, actual focus, native rendering, large workspace
performance and unload approvals remain unverified.

## Folder preview · QUI-816

The [shared folder view](../../platforms/desktop/library-view/src/folder.rs)
reuses the Library search field and shares row validation with History. The
[owner](../../core/Sources/AvenCoreDesktopBridge/DesktopFolderPreview.swift)
uses SidebarRows to project a visible collapsed or partially disclosed
ordinary folder. It filters titles and addresses in order. Mac also
searches the folder path. Windows includes the nested path in the title
and accepts visited labels for display only. The original address is
not sent as a separate field.

On 2 January 2027 UTC the references were Aven main `23767030`,
TabSidebar.swift, FolderPreview.h and WorkspaceBridge.visitFolder.
The [paired check](../../tools/eidos-library-check/main.swift) clicks
the second of two matching labels, then starts a new opening and filters
through no matches to one URL match before Return. The owner's file
and revision stay unchanged. DesktopFolderPreviewTests and the
[interaction tests](../../platforms/desktop/library-view/tests/folder.rs)
cover current access, replacement, composition and stale actions.

A new opening withdraws any pending Clear. An accepted sibling action
retires the folder preview. Denial between a committed edit and refreshed
results must also retire it. During that interval dismiss by withdrawing
the view and retiring the owner. The settled cancel action needs a current
frame. This is content only. Live folders, native host placement, hover
transfer, favicons, URL tooltips, arrow keys, actual activation, motion
and comparison against main are still open.

### Native folder checks for QUI-817

On 2 January 2027 UTC the [shared fixture](../../tools/eidos-settings-probe/src/folder.rs)
ran twice per guest using Eidos `20a9906b`. Both hosts showed two Notes
rows in order with different details, kept the search field through an
empty result and reset, rejected the detached row, accepted the current
second row once and dismissed the controls. The synthetic choice did
not navigate a browser.

- [AppKit](../../tools/eidos-settings-probe/native/FolderHost.swift)
  at `2c91aa47` kept the field editor as first responder during insertion
  and deletion. The initial check at `685e0ebe` only read a plain string.
  The corrected check reads the styled placeholder first and still requires
  the exact text “Search Work…”.
- [WinUI](../../tools/eidos-settings-probe/native/windows/FolderHost.cpp)
  at `685e0ebe` checked loaded labels, row positions, editability and
  retained control identity. The hidden ARM64 host changed Text directly
  and invoked buttons through automation. Keyboard focus and physical
  input remain unverified.

These are control checks against the QUI-816 behavior above. They do not
measure native appearance, timing, screen reader output or browser effects.

## Essentials grid · QUI-821

In the shared regular sidebar, the [grid](../../platforms/desktop/sidebar-view/src/lib.rs)
precedes the Space heading and the pinned rows. The [combined window](../../platforms/desktop/desktop-view/src/lib.rs)
and [workspace probe](../../tools/eidos-settings-probe/src/workspace.rs)
mount the same heading in that position. Essentials keep the order supplied by
AvenCore. Up to four equal columns fill a row before wrapping. Both clients
use 52-unit rows and 8-unit gaps. Tile text can truncate while the accessible
name keeps the role, full title and selection information.

Activating a tile uses the same scoped tab action as the earlier list.
Resizing, changing a title or reordering within the grid retains the control.
Moving a tab into or out of Essentials retires its prior control. A revoked
or invalid snapshot removes the grid contents. The original row indices
remain available to the menu, inline editor and Clear action.

Reviewed 2 January 2027 UTC against Aven main `4a5b8573`,
[EssentialsLayout](../../core/Sources/AvenCore/EssentialsLayout.swift),
[Mac sidebar order](../../platforms/macos/Sources/AvenUI/AvenView.swift),
[Mac tiles](../../platforms/macos/Sources/AvenUI/TabSidebar.swift)
and [Windows sidebar](../../platforms/windows/WinUI/SidebarSpaces.h).
[Grid checks](../../platforms/desktop/sidebar-view/tests/support/essentials.rs)
cover zero through twelve entries at two widths, reverse order, scope loss,
selection and same-batch changes. The [combined host test](../../platforms/desktop/desktop-view/tests/host.rs)
checks placement on both layouts with and without a page. These inspect Eidos
layout and actions. They do not establish native keyboard traversal, icon or
color fidelity, drag behavior, animated reflow, reduced motion or screen
reader behavior. Production routing is unchanged.

## Native Essentials checks · QUI-822

On 2 January 2027 UTC the [synthetic fixture](../../tools/eidos-settings-probe/src/essentials.rs)
at `db870669` used the same grid and Space disclosure as the shared window.
The [AppKit host](../../tools/eidos-settings-probe/native/EssentialsHost.swift)
and [WinUI host](../../tools/eidos-settings-probe/native/windows/EssentialsHost.cpp)
each passed twice in isolated guests with Eidos `20a9906b`. The first four
buttons shared a row, the fifth wrapped to the leading edge, and the heading
preceded Pinned. Activating the fifth button produced the expected scoped
action. After shrinking to two entries, the tiles widened, the heading moved
up and the old fifth button could no longer emit an action. Withdrawing the
snapshot removed the controls. The hosts used programmatic actions. This
checks labels and relative geometry, without exercising a physical keyboard,
a screen reader, live tabs or a pixel comparison.

## Empty sidebar sections · QUI-823

The [same passive view](../../platforms/desktop/sidebar-view/src/empty.rs)
shows “Drag tabs here for Essentials” above the Space heading when there
are no Essentials. With no pins or folders, “Drag tabs here to pin” appears
below the heading while the section is expanded. Collapsing pins leaves
Essentials visible. Neither hint is a button. Populating the section removes
its hint. Changing Space or withdrawing access retires the controls, even
if the same empty layout returns immediately.

Source review on 2 January 2027 UTC used Aven main `40c5a02f`,
[TabSidebar](../../platforms/macos/Sources/AvenUI/TabSidebar.swift)
and [SidebarSpaces](../../platforms/windows/WinUI/SidebarSpaces.h).
Both clients use 52 units for empty Essentials. The pin hint uses 37 points
on Mac and 40 DIPs on Windows. Windows supplies the drop area name for each
label. The heading or Clear owner specifies the platform. Standalone rows
without either use the build target. [Shared checks](../../platforms/desktop/sidebar-view/tests/support/essentials.rs)
cover visibility, order, labels and lifetime. The earlier native fixture
covers populated tiles only. Drag targets, animation, spoken output and
native empty-state rendering still need verification.

## Dynamic Essential preview · QUI-824

The inactive [preview body](../../platforms/desktop/library-view/src/dynamic.rs)
shows an ordinary service name and view, refresh and customization controls,
a scrolling list, and an action to open the service. The header and footer
stay outside the list. Mac shows a progress ring while Windows shows
Updating…. Refresh is unavailable during a read. A retry keeps any account
guidance visible. A failed refresh can leave saved rows and a status message.
Mac can show Join and owner-formatted relative start times for eligible
entries. On Windows an age tick updates the visible and spoken time without
replacing the rows. Deliver a tick only after validating its session,
revision and checked date against the same owner.

The [owner](../../core/Sources/AvenCoreDesktopBridge/DesktopDynamicPreview.swift)
uses [existing service rules](../../core/Sources/AvenCore/DynamicEssentials.swift)
and the [preview cache](../../core/Sources/AvenCoreDesktopBridge/DesktopIntegrationReads.swift).
Only the current regular Space and an eligible non-player Essential can
supply contents. A folder and an Essential cannot own a preview at the
same time. Display rows contain labels and presentation hints. Navigation
destinations stay with the owner. Each action names a session, a revision
and, for an item, a visible index. Before resolving it, the owner rechecks
access, profile, source, tab placement and the underlying items. Replacing
identically named entries still retires the previous actions. Open and
Customize retire the preview. Refresh consumes the current actions until a
new delivery arrives. A rejected or withdrawn current delivery clears the
body. A delivery for a different session cannot take it over.

Reviewed 2 January 2027 UTC against Aven main `40c5a02f`,
[Mac preview](../../platforms/macos/Sources/AvenUI/DynamicEssentialPreview.swift)
and [Windows preview](../../platforms/windows/WinUI/EssentialPreview.h).
[Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopDynamicPreviewTests.swift)
and [component tests](../../platforms/desktop/library-view/tests/dynamic.rs)
cover refresh, expiry, repeated titles, time labels, access loss and malformed
input. The [Swift](../../tools/eidos-library-check/main.swift) and
[Rust](../../platforms/desktop/library-view/examples/archive_exchange.rs)
peers use a synthetic mailbox on each layout. No sign-in, fetch, navigation
or saved workspace edit is part of that exchange.

This body does not place a popup or handle hover transfer, music controls,
live reads, customization screens, browser navigation or motion. Entry text
currently truncates to one line in the preview. Native two-line rendering,
focus, assistive technology and visual comparison remain open.

## Essential counts · QUI-825

The [shared count](../../platforms/desktop/sidebar-view/src/counts.rs)
belongs to its existing tile. A positive count appears at the lower trailing
edge on Mac and upper left on Windows. When showing title and status, the
tile reserves the measured badge width so both labels can truncate without
overlap. The count adds no separate action, keyboard stop or spoken label.
Updating it leaves the tile and its activation intact.

[DesktopEssentialScope](../../core/Sources/AvenCoreDesktopBridge/DesktopEssentialCounts.swift)
checks the current regular Space, profile, live sidebar membership, service
settings and the cached entries. Only tab identifiers and positive counts
are sent with the scoped frame. This does not initiate a read. A temporary
failure can retain a saved count. Sign-out, disabling badges, empty results
or loss of eligibility remove it on the next delivery. A frame replaces
the complete set. Invalid data for the current scope clears counts without
granting new actions. A later revision for the wrong presentation cannot
update the current tiles.

Reviewed 2 January 2027 UTC against Aven main `40c5a02f`,
[Mac badge](../../platforms/macos/Sources/AvenUI/DynamicEssentialPreview.swift)
and [Windows badge](../../platforms/windows/WinUI/EssentialPreview.h).
[Shared layout tests](../../platforms/desktop/sidebar-view/tests/support/essentials.rs)
include two digits, four columns and a 244-unit sidebar.
[Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopDynamicPreviewTests.swift)
cover disabled counts, stale data, access loss and saved items.
The [Swift](../../tools/eidos-sidebar-check/main.swift) and
[Rust](../../platforms/desktop/sidebar-view/examples/sidebar_exchange.rs)
peers exercise a synthetic mailbox on each layout. Live updates, native hit
testing, high contrast, Mac monospaced digits and pixel parity remain open.

## Shared tab artwork · QUI-826 and QUI-827

The [tab icon](../../platforms/desktop/sidebar-view/src/tab_icon.rs) sits
inside the existing Essential button on both layouts. It keeps the title
accessible while centering a decorative 24-unit image, Folio symbol, preset,
emoji or globe. The count stays at its platform corner. The globe remains
visible during image loading and after failure. Only the current image
can hide it. Withdrawing artwork restores the title and status. There is
no extra activation, focus stop or animation.

[The owner](../../core/Sources/AvenCoreDesktopBridge/DesktopSidebarIntents.swift)
checks the live presentation, window, Space, visible membership and the
tab's own accessible profile. The [projection](../../core/Sources/AvenCoreDesktopBridge/DesktopEssentialIcon.swift)
sends a label and platform help alongside a separate saved image of at most
1 MiB. Counts and icons have independent revisions. No live page or service
request is made.

The [Mac adapter](../../core/Sources/AvenCoreDesktopBridge/DesktopMacFavicon.swift)
uses ImageIO off the owner thread to convert bounded legacy TIFFs to PNG
with transparency. It passes supported PNG and JPEG bytes through unchanged.
It caps input dimensions at 4096 per axis and 16 million pixels, limits
converted output to 256 per axis and leaves the saved original unchanged.
The owner checks for cancellation, replacement and access changes after
conversion. No converted image cache is kept.

Reviewed 2 January 2027 UTC against Aven main `40c5a02f`,
[TabFavicon and EssentialTile](../../platforms/macos/Sources/AvenUI/TabSidebar.swift),
[Windows icons](../../platforms/windows/WinUI/SidebarIcons.h) and
[Windows tile labels](../../platforms/windows/WinUI/SidebarSpaces.h).
[Owner checks](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopEssentialIconTests.swift)
include a generated transparent TIFF and cancellation during either source
observation. [Layout checks](../../platforms/desktop/sidebar-view/tests/support/artwork.rs)
cover independent replacement, stale decoder responses, centered images,
counts and activation. Native color treatment, live favicon updates,
assistive technology, drag, hover, movement and pixel parity remain open.

## Native artwork checks · QUI-828

On 2 January 2027 UTC the [shared fixture](../../tools/eidos-settings-probe/src/essentials.rs)
with Eidos `20a9906b` passed twice in each isolated ARM64 guest.
[Windows](../../tools/eidos-settings-probe/native/windows/EssentialsHost.cpp)
ran at `da13d9fd`. [Mac](../../tools/eidos-settings-probe/native/EssentialsHost.swift)
ran at `705b9a30`, changing only the Mac test's pixel read after its
initial device color comparison failed. It now checks the decoded bitmap
directly in 8-bit sRGB. Both require the exact synthetic pixel
`[41, 109, 233, 255]`, a 24-unit image on the fifth tile, a count of 10
and a globe on the first tile. Activating the fifth tile and shrinking to
two preserves the first two buttons, puts the image and count of 3 on the
first tile and rejects the retired fifth action. Both runs checked label
ownership and final dismissal. These are programmatic control checks,
not a screen comparison or physical input test.

## Pinned and regular artwork · QUI-829

Visible ordinary pins, including visible folder children, and regular rows
reuse the [tab icon](../../platforms/desktop/sidebar-view/src/tab_icon.rs).
The decorative 16-unit image shares the existing row button, menu and
accessibility name. With artwork, the leading slot is 37 units on Mac and
27 on Windows. Decorated rows now keep status in the accessible name (QUI-835).
Withdrawal removes
the slot and restores the undecorated text layout. The current tab role
and visibility determine admission. Split panes and closed folder children
without a visible row cannot request this presentation.

The [owner](../../core/Sources/AvenCoreDesktopBridge/DesktopSidebarIntents.swift)
checks tab role, Space, profile and presentation for each delivery, and
rechecks after preparing a saved Mac image. The inactive path bounds
ordinary artwork to 256 addressed rows and 8 MiB per presentation, separate
from the Essential allowance. It keeps the latest revision after withdrawal.
A failed or cancelled Mac preparation releases only its own reservation.
A first request beyond either limit leaves the title alone. For a row
that has already received a revision, exceeding the byte budget on a
later request supplies the standard globe without image data (QUI-845).
This also applies when the first request could not reserve bytes.
Large-workspace recycling, live icons,
audio and loading overlays, motion and native visual comparison remain open.

Reviewed 2 January 2027 UTC against Aven main `40c5a02f`,
[TabSidebar](../../platforms/macos/Sources/AvenUI/TabSidebar.swift) and
[SidebarSpaces](../../platforms/windows/WinUI/SidebarSpaces.h).
[Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopEssentialIconTests.swift)
exercise hidden pins, profile changes, stale completions and limits.
[Shared tests](../../platforms/desktop/sidebar-view/tests/support/artwork.rs)
check narrow layout, movement, activation and byte bounds. The [menu test](../../platforms/desktop/sidebar-view/tests/tab_menu.rs)
checks the same retained row after replacing its icon.

## New Tab row · QUI-830

The [shared New Tab row](../../platforms/desktop/sidebar-view/src/new_tab.rs)
retains the existing button and request to open the command bar. Both
layouts place the plus and a secondary label in a 36-unit row. The leading
inset is 12 on Mac and 10 on Windows. The Mac preview uses an 8-unit gap
pending visual verification. The symbol has no independent focus or action.
Rebinding updates help and the Windows accelerator without changing the
button's name. Unbound shortcuts and rejected current help restore just
“New Tab”. Old presentations cannot update the new button.

[The owner](../../core/Sources/AvenCoreDesktopBridge/DesktopSidebarIntents.swift)
resolves the regular shortcut from current workspace overrides. Mac supplies
keyboard-layout mapping, availability and display functions. Windows reuses
the [shortcut formatter](../../core/Sources/AvenCoreDesktopBridge/DesktopShortcuts.swift)
with the host's ASCII casing rule for unmapped keys. Existing callers retain
their prior formatting.

Reviewed 2 January 2027 UTC against Aven main `40c5a02f`,
[Mac row](../../platforms/macos/Sources/AvenUI/TabSidebar.swift),
[Mac help](../../platforms/macos/Sources/AvenKit/AvenStore.swift),
[WinUI row](../../platforms/windows/WinUI/SidebarStyle.h),
[accelerator](../../platforms/windows/WinUI/TitleBar.h) and
[shortcut names](../../platforms/windows/chromium/window.cc).
[Row checks](../../platforms/desktop/sidebar-view/tests/support/new_tab.rs)
and [owner checks](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopSidebarIntentTests.swift)
cover defaults, rebinding, disabling, old settings, retirement and malformed
help. Native keyboard handling, motion and the paired visual check are open.

## Plain folder disclosure · QUI-831

For visible, unmarked ordinary folders, the [scoped transfer](../../core/Sources/AvenCoreDesktopBridge/DesktopSidebarTransfer.swift)
includes a positive flag. Custom marks and service folders stay on the
previous presentation. No mark text crosses this boundary. The existing
folder button handles activation and announces the path and expanded or
collapsed state. The [shared drawing](../../platforms/desktop/sidebar-view/src/folder.rs)
places the front and back panels around one hinge. It shows the settled
state immediately in both motion settings. The current draft has no clock
for the native 180 ms transition. The Eidos team owns the reusable animation
work. The Windows palette and Mac light and dark approximations still need
comparison against the real sidebar surface.

Reviewed 2 January 2027 UTC against Aven main `40c5a02f`,
[FolderIcon](../../platforms/macos/Sources/AvenUI/FolderIcon.swift),
[FolderGeometry](../../platforms/windows/WinUI/FolderGeometry.h)
and [SidebarIcons](../../platforms/windows/WinUI/SidebarIcons.h).
[Transfer checks](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopSidebarTransferTests.swift)
and [row checks](../../platforms/desktop/sidebar-view/tests/support/folder.rs)
exercise both endpoints, eligibility, replacement and activation. Partial
disclosure announcements, native keyboard traversal, assistive technology,
custom badges, line joins and frame timing remain unverified.

## Paired New Tab captures · QUI-832

On 2 January 2027 UTC, both [Mac](../../tools/eidos-settings-probe/visual/macos/README.md)
and [Windows](../../tools/eidos-settings-probe/visual/windows/README.md)
captured the resting shared row at 300 × 36 and 244 × 36 in light and
dark appearance, normal contrast and 100% scale. Both repeats of each
side matched exactly. The original unmasked comparisons failed in all
eight states. Neither baseline was updated.

| Host | Source | Candidate | Changed pixels at each width | Total |
| --- | --- | --- | --- | --- |
| Mac | `4c7d4e1c`, Swift and icon inputs verified through main `40c5a02f` | `35cef274` | 397 light, 424 dark | 1,642 / 39,168 |
| Windows | main `40c5a02f` | `41f87d76` | 382 in both themes | 1,528 / 39,168 |

The first Mac run showed differences in the template plus and text edges.
Windows showed a one-pixel shift on both axes and a different foreground.
QUI-833 and QUI-834 track the corrections. The paired reports have SHA-256
`85cb3065da6dfdc191fcb8fc82afba6794dba62f3005a7c72713666cadc174dc`
for Mac and `de8542a3881cecce9e136c22936ef5ccab9bdac13ac79d84f377cfe8983b191c`
for Windows. Hover, active input, motion and full-sidebar appearance are
not measured by these captures.

## New Tab corrections · QUI-833 and QUI-834

On 2 January 2027 UTC the Windows row at `6f6322d3` used the zero
border from SidebarStyle::MakeButton and the existing Aven secondary
foreground shared with Find. At 100% scale, both widths and appearances
above matched main `40c5a02f` exactly (0 / 39,168 pixels). All four
original reference frame hashes matched and both sides repeated exactly.
The report SHA-256 is
`8d6cb541697a9722d9baacac0f94c9ea680bc6c95d4a2f5308f2e18a0135494c`.
The six Windows palette and Find component checks also passed.
System contrast changes still need a live check.

A separate local Mac trial at `0a2a29ad` used the existing 14-point
plus template and Eidos `f5aa0298` for secondary tint and SwiftUI
title drawing. The isolated builder pinned that SDK and tree while
the checked-in build kept its published pin. All four reference frame
hashes matched the originals, both repeats were stable, and the full
rows matched (0 / 39,168 pixels). The report SHA-256 is
`e15fba1c9bdb0bc6c88dd2b41d2d34eef047a276ce16ddec53f8ea54192e62f8`.
The Mac change remains outside this draft pending upstream review,
publication and a rerun with the adopted SDK. All results here cover
resting rows in isolated guest hosts only.

## Tab titles and selection · QUI-835 and QUI-836

The shared [tab row](../../platforms/desktop/sidebar-view/src/tab_icon.rs)
shows the icon and title. The button name includes active and selection
status. With a current icon grant, active rows use medium text and
inactive rows use regular text. Membership in a multi-selection leaves
the weight unchanged. An inactive member uses 10% of the primary color
behind the row. Removing the selection clears that tint.

At ordinary density both clients use a 37-unit row with a 13-unit title
and an 11-unit corner radius. The title begins 37 units from the leading
edge. Regular rows reserve 40 units on the trailing side even before
Close is revealed. Mac pins retain that space. Windows pins without a
close slot reserve 10. Withdrawing artwork restores the undecorated
fallback. Split rows, Essentials, inline editing, away-from-pin hints
and detail rows are outside this comparison.

On 2 January 2027 UTC the references were Aven main `40c5a02f`,
TabSidebar.swift, TabSelection.swift and SidebarSpaces.h. AvenCore
[SidebarSnapshot](../../core/Sources/AvenCore/SidebarSnapshot.swift)
supplies both flags. [Row tests](../../platforms/desktop/sidebar-view/tests/support/artwork.rs)
exercise appearance changes, removal and activation. The native checks
reuse the [Essentials fixture](../../tools/eidos-settings-probe/src/essentials.rs)
and both of its guest hosts.

At `12c98939`, Windows completed a first run before a VM command
returned 255 without probe output. Two fresh guarded runs passed on
the same binary. On Mac the first font check rejected a system alias.
The diagnostic found the same 13-point size and weight in the applied
and displayed fonts. At `47884ed9` the probe resolves the expected
system descriptor and checks the face, point size and AppKit weight
on both. Both Mac runs passed on the same Rust archive.

The hosts required three visible regular buttons, each displaying
only the globe and title, with status in its accessible name. They
activated Inbox, refreshed its title and selection under a fresh token,
verified button and label identity and activated Notes. Both checked
the leading position and active weight. These are programmatic checks.
They do not measure color, physical input, screen-reader traversal,
motion or screenshot equality.

## Ordinary Close proposal · QUI-837

[DesktopSidebarClose](../../core/Sources/AvenCoreDesktopBridge/DesktopSidebarClose.swift)
allows a host to request one Close action per eligible regular web tab in
a presentation. Mac names it Close Tab. Windows includes the display
title. A matching event consumes the presentation, even when the host
now denies the action. A sibling activation or opening a preview seals
the grants. Multiple selection, pins, split panes, Folios and competing
editors or Quick View do not receive this action.

Resample eligibility on the owner loop. The host must rotate the unique
nonzero row ticket after page replacement, navigation including same-URL
reloads, pending or cancelled unload, changes of editor or Quick View
and any loss of permission. The resulting proposal is for immediate
dispatch only. Existing native close and unload checks still apply.
The shared component does not close pages.

Reviewed 2 January 2027 UTC against Aven main `40c5a02f`,
SidebarCloseButton, SidebarSpaces::AddCloseButton and WorkspaceBridge.
[Binding tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopSidebarIntentTests.swift)
cover denial, replacement and replay. The separate local reveal
experiment awaits upstream support and native input verification.

## Paired regular tab rows · QUI-839

On 2 January 2027 UTC the [Mac](../../tools/eidos-settings-probe/visual/macos/README.md)
and [Windows](../../tools/eidos-settings-probe/visual/windows/README.md)
collectors compared main `40c5a02f` and candidate `9b7b3bc5` with Eidos
`20a9906b`. The [isolated sample](../../platforms/desktop/sidebar-view/src/tab_icon/sample.rs)
uses the existing tab button and globe. Both references use their native
row, including the reserved Close space. The tab displays Example with
no saved or live icon. The active fill uses 16% of the primary color,
or 35% in Windows high contrast. The latter remains unmeasured.

The first Windows attempt stopped at the missing active fill. The
partial inactive frame also showed different title and globe colors.
The revised Windows row specifies those colors from the same palette
as Find and New Tab. The Mac fixture now sets visit dates before
mounting. The store previously initialized them and failed the equality
check. Neither failed attempt counts as a completed comparison.

All 12 frames on each side of each platform repeated exactly at 100%
scale. Each full row is 37 units high, 300 or 244 wide, in light or dark
appearance, inactive, active or inactive in the selection. No pixels were
masked. Both comparisons returned differences.

| Host | Exact frames | Changed pixels | Remaining differences |
| --- | --- | --- | --- |
| Mac | 0 / 12 | 80,462 / 120,768 | Primary fills, template globe and title edges (QUI-840) |
| Windows | 8 / 12 | 8 / 120,768 | Two top-right corner pixels on each 300-wide active and selection row (QUI-841) |

The original Windows main stream repeated byte for byte. Full report
SHA-256 values are
`6ef47244410b0fdb799417ecd7065a1c579ce8dd6f5f454715e5685e4f4e6075`
on Mac and
`96c823d6783816787159aa5da918ecbaf1798f5a513e6665bc3658981375e3dc`
on Windows. Both reports describe isolated settled rows. Hover,
keyboard input, close actions, animation, connected groups and the
full browser remain open.

## Regular tab follow-ups · QUI-840 and QUI-841

On 2 January 2027 UTC we repeated the same 12 settled cases per platform
against main `40c5a02f`. The original reference frames and both repeat
sets remained identical. These experiments are local. The draft retains
the public SDK and the QUI-839 results above.

- On Mac, Aven `2390b852` with Eidos `f5aa0298` uses the registered
  globe, SwiftUI title and a single rounded selection surface. It matched
  all 120,768 pixels. The control test keeps the activation button when a
  pin becomes a regular tab and back. The guest captures cover regular
  rows at rest. Hover feedback and detailed pinned rows remain unverified.
- On Windows the outer Grid with a painted Canvas (`fdec5a72`) changed
  344 pixels. Direct Grid painting (`8293f3cd`, Eidos `b7a43acc`) restored
  the original eight differences. The entire candidate stream matched
  QUI-839 byte for byte. Compare the native and embedded visual trees and
  capture order before attributing this to WinUI rasterization.

The strict comparison reports have SHA-256
`b9dc71db1145dcc3c0f81affa73ec3aeacc630deb322a01df916e74e945f24d3`
for Mac and
`c3f026b2fe650197fc1bbfff5e122ea7cc4d6dbb132a6337b9438cda753cef11`
for the direct Windows Grid.

## Ordinary folder commands · QUI-842

The [shared menu](../../platforms/desktop/sidebar-view/src/tab_menu/folder.rs)
uses the existing context menu on the addressed folder disclosure button.
The [owner](../../core/Sources/AvenCoreDesktopBridge/DesktopFolderMenu.swift)
and [Spaces Manager](../../core/Sources/AvenCoreDesktopBridge/DesktopSpacesManager.swift)
use the same FolderTree decisions for creation, promotion and ordered
destination paths. Only display labels travel to the menu. The owner
resolves a destination by its original index, including duplicate labels.

Mac shows Rename, Change Icon and New Subfolder. Windows offers New
Subfolder first when available. Mac disables it at the depth limit.
Move Folder to lists Top Level for nested folders, then eligible parents.
With no choices Windows omits the submenu. Mac needs a disabled submenu,
unsupported on Eidos `20a9906b`, so that opening remains native.
Remove Folder, Move Contents Up comes last on both platforms.

The owner rechecks visibility, access, presentation, host ticket and
destinations. A sibling activation or a consumed request invalidates the
opening. A proposal does not modify a workspace, show a dialog or begin a
drag. Private, protected, editing, sharing and live folder cases remain out
of scope. Native focus return, appearance, menu timing, assistive technology
and final command execution require separate verification.

Reviewed 2 January 2027 UTC against Aven main `40c5a02f`,
[TabSidebar](../../platforms/macos/Sources/AvenUI/TabSidebar.swift),
[FolderActions](../../platforms/macos/Sources/AvenUI/FolderOrganization.swift)
and [FolderPreview](../../platforms/windows/WinUI/FolderPreview.h).
[Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopFolderMenuTests.swift)
and [menu tests](../../platforms/desktop/sidebar-view/tests/support/folder_menu.rs)
exercise unavailable commands, cycles, replacement and malformed replies.
The [Swift](../../tools/eidos-sidebar-check/main.swift) and
[Rust](../../platforms/desktop/sidebar-view/examples/sidebar_exchange.rs)
peers request a move to the second identically named folder and check
replay and workspace integrity on both layouts.

## Shared tab icon slot · QUI-865

The sidebar and composed Archived Tabs rows now use the [same icon slot
and globe](../../platforms/desktop/components/tab_icon.rs). The original
sidebar code still selects and decodes eligible images. [Archived Tabs](library-results.md#shared-tab-artwork--qui-865)
currently exercises the fallback without any image grant.
