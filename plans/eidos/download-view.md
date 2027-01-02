# QUI-584 · Download rows

[DownloadView](../../platforms/desktop/download-view/src/lib.rs) is an
inactive presentation of synthetic rows. It has no file, profile, browser,
engine or network access. The optional Library menu below adds proposals for regular rows.
The preview does not implement selection, file
activation, preview, a live search provider, history, thumbnails or the aggregate indicator.

## Owner contract

Mount once per window and host. Only accept trusted Swift projections
matching the [Windows and Mac examples](../../platforms/desktop/download-view/tests/fixtures/download-v1.jsonl)
at `6a5955c0`. The owner controls eligibility, ordering, formatted display
strings and the list of available actions. It must exclude private records,
paths and URLs. Never log frames or intents. Each complete v1 JSON object
is at most 1 MiB. Use canonical uppercase UUIDs and unique row identities.
All text must be nonblank without control characters. Supply a fraction
in [0, 1] only for measured running rows. Omit it for unknown or inactive
transfers. An empty actions array omits direct buttons. A separate menu
can still provide the row’s Actions button and context menu.

Supply a positive increasing revision and positive selection lifetime outside
the frame. Increase the lifetime on selection replacement and after a
zero-byte clear. Keep row identities stable within a selection. Rejection
removes the rows and revokes the prior actions. Use a new revision and
fresh token on retry. A row with unchanged title and identity retains its
progress control while running. Every revision replaces the direct buttons.
The Actions button can persist, but a previous menu choice expires. The first choice disables all
controls for that revision before handing the host the revision, lifetime and
ASCII `1|WINDOW|TOKEN|ROW|ACTION`. Legacy actions are `pause`, `resume` or
`cancel`. Opt-in rows also support `reveal` or a prefixed `menu.` choice
as described below.
Swift must revalidate the current scope and record before acting.
Refresh or clear after every attempt, including delivery failures,
rejections and no-ops. A paused transfer might produce no new event.
At execution, verify the panel is still open and the foreground owner
can act on it. Check held presses and focus during rapid updates. Drop the
mount on teardown. Swift must never reuse a token. Rust retains only the latest token to
detect consecutive reuse. Older frames are rejected by revision, and Swift
checks the active token and stamp before returning any target. This bounds
memory during frequent updates. The stream check submits 36,000 refreshes,
equivalent to one hour at the Windows 100 ms update interval.

## Source and verification

Reviewed Aven `d00acba1` on 31 December 2026. Both hosts show title and
secondary status above running progress, with controls to the right.

- [Mac](../../platforms/macos/Sources/AvenUI/DownloadViews.swift) shows a
  single playback action on hover. Feed native hover changes with the current
  lifetime and row ID, or clear hover on exit. The existing interrupted,
  resumable case uses a play icon and resume intent but can say “Pause
  Download” because the label depends on paused state. Preserve that
  discrepancy for owner review. Use the regular row title style here.
- [WinUI](../../platforms/windows/WinUI/DownloadViews.h) places playback
  before optional Cancel. Unknown progress is decorative and animates
  only when Pause is present and the host animation signal permits.
  When animation stops, the decorative control holds a 28% segment.
  This visual placeholder never becomes a measured value in the model.
  Measured progress remains accessible. The host supplies the current
  motion setting, including changes while mounted.

Verify the existing [Aven catalog](../../assets/icons/catalog.json) before
mounting. Register Mac play.fill and pause.fill templates. Windows uses
the existing [shared font](../../platforms/windows/WinUI/SidebarStyle.h)
aliases E768, E769 and E711. Drop the host if these become unavailable.
No new assets or fallback icons. Use the clean sibling
[Eidos #30](https://github.com/quiddance/eidos/tree/d84dfb3d28c3e7cc82c2e0981520506b98865706)
for native progress options.

[Eight headless tests](../../platforms/desktop/download-view/tests/controls.rs)
cover both layouts, motion changes, known and unknown progress, stale and
disabled clicks, refresh, replacement, replay, missing resources, malformed
input and retirement. These commands passed from the crate on the Mac host.

```sh
cargo fmt --check
cargo test --offline --locked
cargo clippy --offline --locked --all-targets -- -D warnings
cargo check --offline --locked --all-targets --target aarch64-pc-windows-msvc
cargo build --offline --locked --target aarch64-pc-windows-msvc
```

## Isolated native checks · QUI-586

On 31 December 2026, the [named factory](../../tools/eidos-settings-probe/README.md#download-protocol)
at `c1a1cc8f` passed ten archive tests including two download tests.
The Mac host built both ARM64 consumers against Eidos #30. Neither
consumer connects to a browser, download manager or file action.

- The [Mac guest](../../tools/eidos-settings-probe/native/Download.md)
  showed one playback control in the simulated hover state. Its play
  image, Pause tooltip and Pause Download name preserved the discrepancy.
  Only one scoped resume survived clear, duplicate and detached clicks.
- Two [Windows guest runs](../../tools/eidos-settings-probe/native/windows/download.md)
  each checked five named choices, ordering, tooltips, glyph properties,
  a measured 25% value and a stationary decorative segment for unknown
  size. Each choice disabled the controls and delivered its original
  scoped reply after clear.

These checks exercise control properties and synthetic invocation.
Compare pixels against main and verify compact rows, actual pointer
tracking, focus through refresh, native motion, assistive announcements
and live authorization before activation.

## Library actions · QUI-848

On 2 January 2027 UTC the opt-in regular Library preview extends the same
rows. Compare [Mac DownloadActions](../../platforms/macos/Sources/AvenUI/DownloadViews.swift)
and [Windows LibraryView](../../platforms/windows/WinUI/LibraryView.h)
at main `40c5a02f`. Keep Recent Downloads on the existing contract.

The [owner](../../core/Sources/AvenCoreDesktopBridge/DesktopDownloadRows.swift)
uses [DownloadPresentation](../../core/Sources/AvenCore/MediaAndCapture.swift)
and current host evidence to provide an optional menu per row. Each entry
has an action, label and enabled state. The [shared view](../../platforms/desktop/download-view/src/menu.rs)
uses a single Eidos menu for secondary activation and the trailing Actions
button, named for the file. Both routes use the same list in display order.
Insert a separator before Hide from Aven when another item precedes it.
A choice sends `menu.` followed by the action in the existing verb slot.
Playback and menu choices consume the same frame.

Mac uses the file type in Open and Copy, allows verified Preview and
names Finder. Windows uses Copy File and Show in File Explorer. Withhold
unsupported Windows commands, including direct playback when the host
withdraws permission. Unavailable Mac file choices stay disabled. Suppress
Copy Download Link on screenshots. Require an eligible web source before
allowing that action. These checks can restrict actions that main still shows.

Enable menus only for a synthetic, regular, selected-profile Library.
Keep file paths, source addresses, profile and file identities out of view
data. Recheck exact identity, native path form, source, grant and access
before returning a proposal. The host must verify the file again immediately
before any future operation. No file or clipboard operation is connected.

Reserve 16 menu slots and 16 more for replacement on Eidos #63. Reject
oversized sets instead of truncating them. Capacity beyond the preview,
the destructive Mac Move to Trash role, live file reconciliation, native input, dismissal,
accessibility and visual parity remain open.

[Swift tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopDownloadRowsTests.swift)
and [Rust tests](../../platforms/desktop/download-view/tests/controls.rs)
exercise revocation, disabled items, replay and replacement. The
[paired exchange](../../platforms/desktop/download-view/examples/recent_downloads_exchange.rs)
opens the Actions menu and returns the Copy File proposal for a synthetic
completed row on each layout.

## Direct download actions · QUI-850

Compared Aven main `40c5a02f` on 2 January 2027 UTC. The Mac compact
[download row](../../platforms/macos/Sources/AvenUI/DownloadViews.swift)
uses a magnifying glass for Show in Finder on hover. Regular Mac rows
keep this action in their menu. In the [Windows Library](../../platforms/windows/WinUI/LibraryView.h)
the first available command among Pause, Resume and Show in File Explorer
appears as a direct button next to Actions. Cancel remains in the menu.
The shared row consumes one proposal across both controls. Legacy playback
frames without a menu retain their existing behavior.

The Mac [popup owner](../../core/Sources/AvenCoreDesktopBridge/DesktopRecentDownloads.swift)
requires host verification for direct Reveal. Windows checks the exact
same grant as the menu. An old action cannot follow a changed path.
[Mac](../../platforms/macos/Sources/AvenKit/DownloadIndex.swift) and
[Windows](../../platforms/desktop/chromium/download_index.cc) reconcile
external file renames. Neither reference offers an inline file rename
editor. The preview accepts a refreshed row from its owner and leaves
file inspection and reconciliation to the existing adapters.
The [synthetic exchange](../../tools/eidos-download-check/main.swift)
checks a single direct Reveal proposal on each platform without invoking
the OS. Native hover, focus, accessibility, menus and visual comparison
remain open.

## Native Reveal checks · QUI-851

On 2 January 2027 UTC the [AppKit](../../tools/eidos-settings-probe/native/Download.md)
and [WinUI](../../tools/eidos-settings-probe/native/windows/download.md)
hosts each passed twice against the shared preview. Both check the name,
tooltip, icon and a single deferred Reveal proposal after clear.
The AppKit fixture supplies hover. WinUI checks the sibling Actions
button without opening its menu. Real pointer input, screen reader
announcements, file operations and visual parity remain unverified.

## Library filters · QUI-855

Reviewed Aven main `40c5a02f` on 2 January 2027 UTC. The Mac
[Library header](../../platforms/macos/Sources/AvenUI/LibraryView.swift)
and [menu](../../platforms/macos/Sources/AvenUI/DownloadViews.swift)
and the Windows [header](../../platforms/windows/WinUI/LibraryView.h)
and [profile catalog](../../platforms/windows/chromium/window.cc)
supply the written behavior for this inactive component.

Use `DownloadView::mount_with_filter` for the regular Downloads pane.
Pass the existing [LibraryField](library-field.md) builder, its current
query and the host’s compact layout signal. Mac shows the template and
Filter in a 42-point control, dropping the label in the narrow variant.
Windows uses its 28-unit icon button. Both keep Filter Downloads as the
accessible name and tooltip. Reserve a menu slot in addition to the
32 possible outgoing and incoming row menus.

The [shared menu](../../platforms/desktop/download-view/src/filter.rs)
starts with All Downloads. Profile, Status and File Type follow in order.
All Profiles is available even with no named profiles. Mac places a
separator after reset and uses singular type names. Windows uses Images,
Documents and Archives. The active choice is checked. A Mac toggle of
the current choice has no effect. Windows can repeat that selection.
Closing the menu without choosing leaves the field and results unchanged.
The owner supplies the next selected state. No optimistic check changes
or custom transitions are required.

The [paired example](../../platforms/desktop/download-view/examples/recent_downloads_exchange.rs)
mounts the existing field and invokes reset. The
[control tests](../../platforms/desktop/download-view/tests/support/filter.rs)
use simulated menu events. The host must retire the field on access loss,
a rejected frame or close. A row refresh can dismiss the menu on Eidos
#63. Verify continuity during progress, keyboard focus and dismissal,
real width negotiation, announcements, motion and paired native rendering
before activation.

## Library result groups · QUI-856

Reviewed Aven main `40c5a02f` on 2 January 2027 UTC. With a filter
snapshot the [owner](../../core/Sources/AvenCoreDesktopBridge/DesktopDownloadRows.swift)
preserves repository page order on both platforms. The Windows
[index](../../platforms/desktop/chromium/download_index.cc) orders by
descending start time and descending identifier for ties. Active transfers
stay in place. The compact Windows preview retains its running-first order.

The first item and each local day boundary receive a heading using
[DownloadPresentation.day](../../core/Sources/AvenCore/MediaAndCapture.swift).
A finite date outside the supported range suppresses headings for the
whole page. A nonfinite date still withdraws the page. The [shared view](../../platforms/desktop/download-view/src/results.rs)
places each heading before the corresponding row without adding a control.
Windows exposes a level-two heading and a polite empty-result title.
Compare locale-specific dates with the existing Windows calendar formatter
before enabling this path.

Only an admitted empty result can supply an empty reason. Both the
[Mac list](../../platforms/macos/Sources/AvenUI/DownloadViews.swift)
and the Windows [owner](../../platforms/windows/chromium/window.cc)
and [view](../../platforms/windows/WinUI/LibraryView.h) distinguish an
empty query from a search. Choosing a filter alone does not create
a search. A clear, rejection or loss of access removes the message.
The [paired exchange](../../tools/eidos-download-check/main.swift)
checks image filtering, reset and explicit search clearing. Synthetic
checks do not establish native wrapping, localized date parity,
scroll position, keyboard focus or screen reader output.

## Native Library checks · QUI-857

On 2 January 2027 UTC the [AppKit](../../tools/eidos-settings-probe/native/Download.md#library-results--qui-857)
and [WinUI](../../tools/eidos-settings-probe/native/windows/download.md#library-results--qui-857)
checks passed twice each. Both hosts retained the editor and Filter
button while replacing Today and its file with No Matches. A separate
blank field showed No Downloads Yet. The final snapshot withdrew the
field, button and results. These checks inspect controls. They do not
open the menu, type, compare rendered pixels or exercise a live download.

## Empty results comparison · QUI-859

Compared Aven main `40c5a02f` with Eidos #63 on 2 January 2027 UTC.
Both hosts used an empty catalog and blank search in a 420 × 400
Downloads body, excluding the rail. The Mac reference uses the pinned
Library body and original DownloadList in a resized drawer. Windows
mounts the original LibraryView panel at the corresponding pane width.
Each theme and build repeated exactly. All four pairs differed.

| Host | Candidate | Light pixels changed | Dark pixels changed | Report SHA-256 |
| --- | --- | --- | --- | --- |
| [Mac](../../tools/eidos-settings-probe/visual/macos/README.md) | `5fd56a6f` | 28,297 | 28,839 | `44fab8ea2c2fbb4be15b4fb5c570a88e23aea03a5a873c1bb288ea4ff1d5666c` |
| [Windows](../../tools/eidos-settings-probe/visual/windows/README.md) | `e7a730db` | 22,183 | 22,183 | `a1f73458a4d69599df5d05895de6f0fc4a687bdebb16f6f8b757288efebc0b6a` |

The shared pane starts above the native header and lacks the gap between
search and results. Both platform sources specify these insets. The Mac
reference chooses its compact filter and system empty presentation.
Keep the native route active while these differences are open. These
fixtures exclude populated downloads, scrolling, live focus and motion.

## Header spacing and compact Filter · QUI-860

On 2 January 2027 UTC, checked the search and results insets against
Aven main `40c5a02f`, Mac LibraryView.swift lines 82 and 106 and Windows
LibraryView.h lines 1826 and 2496. The regular shared header keeps 12
logical units above and below the controls. A narrow Mac fixture uses the
existing compact signal and a 16-point template in a 36-point button.
The wide fixture still uses the 14-point template and Filter title.
Automatic width selection and live template replacement remain open.

Repeated the QUI-859 comparison at `ec61cbf7` on Eidos `20a9906b`.
The reference images were byte-identical to the earlier captures. Both
builds repeated exactly in each theme. Each frame contains 168,000 pixels.

| Host | Light changed | Dark changed | Report SHA-256 |
| --- | ---: | ---: | --- |
| Mac | 23,326 | 23,768 | `aea1fbef889d4dc9b2f1aa842a33a84aa05b2c5daab02b27a634ed263582fd59` |
| Windows | 16,953 | 16,934 | `a132950e1bb6f08a09c17c52680c1fcc007e7045e639f83b19efd996e19c1e47` |

All four pairs still fail exact comparison. The Mac empty state differs in
vertical placement, text size and contrast. Windows has differences in
field bounds and colors. Both search controls still differ in appearance.
The empty pane excludes the navigation rail, filled searches, progress,
keyboard interaction and animation. Production routes remain unchanged.

## Library colors · QUI-859

On 2 January 2027 UTC the [shared Library](../../platforms/desktop/library-view/src/lib.rs)
at `461db95f` used Aven main `271a93bc` and Eidos #65 (`920cb437`).
[LibrarySearchField](../../platforms/windows/WinUI/LibrarySearchField.h),
[SidebarStyle](../../platforms/windows/WinUI/SidebarStyle.h) and
[LibraryView](../../platforms/windows/WinUI/LibraryView.h) define the Windows
field, filter and empty result presentation. The header, placeholder,
decorative glyphs and empty results now use the same [Windows palette](../../platforms/desktop/find-ui/src/windows_ink.rs)
as Find. The field background takes 7.5% of the primary color. Filter
uses the native header button radius and zero border. Without the Windows
palette the field and result labels keep their existing colors.

The [regression test](../../platforms/desktop/download-view/tests/support/filter.rs)
switches a retained editor and empty results between light, dark and
synthetic high contrast, then restores dark appearance. No query, focus
request or filter action is required. The shared field also serves Media,
Archived Tabs and Folios. Archived Tabs shares the empty message.

Both guests repeated each full 420 × 400 Downloads body twice per build
and appearance, without masks or tolerance. Every reference matched the
earlier QUI-863 capture. The Mac candidate also matched its predecessor.
Both Windows frames improved. All four comparisons still fail exact
equality. This covers idle, blank search with no items. It excludes the
rail, filled queries, keyboard interaction, active transfers, motion and
native high contrast. Other sections have no new pixel evidence.

| Platform | Light differences before → after | Dark differences before → after |
| --- | ---: | ---: |
| macOS | 23,326 → 23,326 | 23,768 → 23,768 |
| Windows ARM64 | 16,953 → 2,626 | 16,934 → 2,626 |

The paired report SHA-256 values are
`ded15ae5d455a2186218dce9923095a6a39d91e50c6937116a02d11b4bded3db`
on Mac and
`188ffe02bcc0f9f26a05945daee65b812bbb07be2767c2c018366fc918206a0b`
on Windows. QUI-859 remains open. Existing native browser routes and
end-to-end tests are unchanged.
