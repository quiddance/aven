# Shared workspace navigation · QUI-680 through QUI-686 and QUI-725

## What is shared

The [footer](sidebar-footer.md), [Library rail](library-rail.md), [drawer](../../platforms/desktop/library-view/src/drawer.rs) and [Manage Spaces board](spaces-board.md) use one Rust/Eidos implementation per component. The same drawer mounts the selected section on either host. The browser owner supplies availability, selection, shortcut help and layout. It owns every effect and revalidates access before dispatch. Neither host implements another view. Use a new drawer per opening.

- Retain the rail through section changes and the current pane through ordinary refreshes. Back and selection consume the current rail revision. Reselecting a section permits the host to restore focus without replacing the pane.
- Ignore foreign or stale frames. Clear a malformed newer frame and retire the view on access loss. Revisiting a section after switching away creates a new pane even when both changes arrive in one batch. Changing the set of available sections also retires the old buttons.
- Only authorized projections enter the shared controls. A locked card has its own safe display name and action availability. It cannot contain a profile, tab list or thumbnail. Unlock requests go back to the browser owner.

## Space and download controls

[Space disclosure](space-heading.md) and [Recent Downloads](recent-downloads.md)
reuse the sidebar selection and download rows. The synthetic host delivers
show and hide after simulated dwell. These transitions exercise popup content
and retirement. They do not measure pointer timing. The Windows Downloads
button opens the flyout before the Library request. Mac goes directly to
Library. Two isolated Mac guest runs checked the heading, temporary rows,
dismissal, Library, Spaces, Back and rejected detached controls on 1 January
2027. The [Windows check](../../tools/eidos-settings-probe/native/windows/workspace.md)
passed twice using the same shared factory. The WinUI peer also checked
selected states, the flyout handoff and detached buttons. Live profile
and native motion checks are separate.

## Verification and limits

On 1 January 2027 the behavioral references were Aven `afa2544e`, the sources linked in the three component descriptions, [Mac Library](../../platforms/macos/Sources/AvenUI/LibraryView.swift), [Windows Library](../../platforms/windows/WinUI/LibraryView.h) and [the Windows flyout](../../platforms/windows/WinUI/DownloadViews.h). Implementation uses Eidos `d3d5f3b` and the existing Aven icon catalog. The current users' applications still run the original routes.

[The combined fixture](../../tools/eidos-settings-probe/src/workspace.rs) mounts sidebar rows and footer, Library navigation, Downloads, Media and Clipboard, Archived Tabs and Spaces in a single Eidos root. It has synthetic inputs and no browser effects. The [interaction tests](../../tools/eidos-settings-probe/tests/workspace.rs) cover Mac and Windows entry, selection, reselect, Back, reopen, tab selection and retired clicks. The Windows flyout handoff is simulated. [Drawer tests](../../platforms/desktop/library-view/tests/drawer.rs) cover retention, stale input, batched revocation and teardown.

The [section tests](../../tools/eidos-settings-probe/tests/library_sections.rs) drive the [same search editor](library-field.md) in Downloads, [Media and Clipboard](media-list.md) and Archived Tabs. Each section owns one editor during edits. Synthetic result sets check filtering, clearing and rejection of outdated choices, including a click during an edit. The fixture contains no real clipboard data. It does not implement production search policy.

The [active Folios list](folios-list.md) starts unavailable. The synthetic owner can allow sample entries while Downloads is open. The same section tests exercise filtering, selection and New, drop a click during an edit, and reject actions during and after revocation. Revocation in the fixture returns to Downloads. Back clears this grant. A fresh opening requires another grant. Only fixed markers leave the fixture. Document operations and the existing drawing editor are outside this test.

The [AppKit fixture](../../tools/eidos-settings-probe/native/WorkspaceHost.swift) uses the same root. Build on Mac using the combined settings probe static library, EidosHost, WorkspaceProbe.h, AvenIcon.swift and AvenKit's icon catalog and resources. Place AvenIcons.ttf beside the executable. Run only with `--guest-workspace` in a hidden disposable Mac VM with audio and clipboard sharing off. Two separate temporary homes passed with visible controls, retained rail buttons, correctly retired targets and no extra actions. This exercises AppKit target-action delivery. It does not verify physical input or pixels.

On 1 January 2027 an additional guest-only AppKit check used two disposable homes. Entering Studio in Media retained the field editor, removed the nonmatching Clipboard choice and allowed Clear Search to restore it. This check used a local harness. The repeatable section tests above cover the shared controls. Eidos reported local work on scrolling (`01c5c6a1`) and reactive placeholders (`cd37ccfe`). Neither is part of the pin tested here.

Outstanding checks include horizontal overflow and selection reveal with Eidos, native mouse-down timing, real profile changes, menu and edit effects, Windows flyout and WinUI controls, assistive technology, shortcuts, focus, transitions, reduced motion and the visual comparison against current main. The fixture does not open files, restore tabs or authenticate users. Keep existing E2Es unchanged and activation blocked.

## Downloads in the workspace · QUI-861

On 2 January 2027 UTC, the [workspace](../../tools/eidos-settings-probe/src/workspace.rs)
at `f663e020` used the [same header](../../tools/eidos-settings-probe/src/download_filter.rs)
and [grouped results](download-view.md) as the regular Downloads preview.
The native references are Aven `40c5a02f` and its shared DesktopDownloadRows.
Recent Downloads keeps its compact layout and aggregate count. Opening
the Library presents one search field alongside Filter. Matching rows
keep day headings. A miss replaces the list with an explanation.
Clear Search restores the original groups and retires its button.

The synthetic owner admits an edit, clear or filter proposal only for the
current opening and result. Reset preserves the query. Other menu choices
emit a proposal and wait for fresh results. No fixture applies real filter
policy. Replacing the drawer on a Folios permission change also retires
pending Media and Spaces actions, even within the same event batch.

Both [AppKit](../../tools/eidos-settings-probe/native/WorkspaceHost.md)
and [WinUI](../../tools/eidos-settings-probe/native/windows/workspace.md)
passed twice in isolated guests on Eidos `20a9906b`. Checks included
editing, no matches, clearing, header retention and removal on navigation.
The [shared tests](../../tools/eidos-settings-probe/tests/library_sections.rs)
also exercise menu delivery and revoked controls. Native menus, search
against real data, keyboard traversal, visual parity and motion remain open.

| Evidence | SHA-256 |
| --- | --- |
| Mac executable | `fd4be2bf11050cb9305f4fc9e3af585f00efc56ad73194cdb7ab7bb074db7fd5` |
| Windows executable | `fbaed578bc050b5fe80ea8aec9763088ff4f408db175f444dc5b0d698d11383d` |
| Windows paired receipt | `f6ba3e229850d6c18a8365abef468373a6dc8898c1bf4d13d9f56e44ad00ca5c` |

## Restore proposals in the workspace · QUI-866

The [workspace](../../tools/eidos-settings-probe/src/workspace.rs)
now accepts proposals from the same ArchiveSearch used by the isolated
[archive checks](library-results.md). On 2 January 2027 UTC the implementation
was checked against the existing archive fixture at Aven `89076d1a` and
the selected-profile behavior from main `40c5a02f`. Only an enabled row
from the current opening and query can emit the proposal. The synthetic
owner checks the session, revision and complete record identifier.
The first row emits `restore`. The other eligible row emits
`restore-other` only when present in the full result. These fixed markers
contain no address, title, query, profile or record identifier.

The drawer stays open in this fixture. One choice disables every result
until the owner supplies a new search, Clear or opening. The [tests](../../tools/eidos-settings-probe/tests/workspace.rs)
cover stale and unavailable actions, replays and the other eligible result.
[Section tests](../../tools/eidos-settings-probe/tests/library_sections.rs)
check permission changes and selection within a single event batch. AvenCore still owns actual restoration.
The preview does not open a tab or modify an archive. Focus transfer,
browser effects, announcements, transitions and native pixel comparison
of the archive remain outside these checks.

At `46ef3121` on Eidos `20a9906b`, two hidden AppKit runs and two
hidden WinUI runs each passed in disposable guests. After clearing a
miss, the enabled 東京 button delivered one matching proposal. Results
were disabled after selection. Both hosts then continued through Spaces
and Back. The [Mac probe](../../tools/eidos-settings-probe/native/WorkspaceHost.md)
also retried disabled and detached controls. The [Windows probe](../../tools/eidos-settings-probe/native/windows/workspace.md)
checked immediate disablement before deferred marker delivery.

| Evidence | SHA-256 |
| --- | --- |
| Mac executable | `af42f0f0627fda31ee7ff07e8f93194a1306c206a860ee057ac2c7a7492a2929` |
| Windows executable | `dac3523a6971bf358efd5d3a804e4f17b62f212406ea3137c5bfe90075c132c5` |
| Windows receipt | `7b35990f9cbdc6cb9152767c74fb65259799746d42c7e981ac44ef6cdc581ec5` |
