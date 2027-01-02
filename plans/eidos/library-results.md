# Selected-profile archive controls · QUI-570

[DesktopLibraryResults](../../core/Sources/AvenCoreDesktopBridge/DesktopLibraryResults.swift) transfers the existing [scoped archive](library-archive.md) to [ArchiveView](../../platforms/desktop/library-view/src/lib.rs). This is an inactive component for regular windows. Native Library routes and their broader all-profile scope remain unchanged. No ABI or restore transaction is added.

## Owner contract

1. Keep one transfer and view per window, Space, effective profile, presentation and exact query lifetime. Use a fresh presentation UUID and a new transfer on reopen or query replacement. Mount with the session UUID supplied independently by the transfer. Never reuse a mount across owners. Keep the query in memory only for that lifetime.
2. Refresh on the owner thread with live scope, query and restoring state. Deliver the current revision separately with the payload, even on denial. The existing Swift projection owns filtering, order and restore eligibility. The wire contains a version, session, revision, restoring flag and rows with record UUID, display title, host, Unix closure seconds and availability. It omits the destination URL, search text and workspace identities. Titles containing a scheme separator, about:blank or the current host followed by a slash fall back to the generic title. Titles and hosts remain sensitive. Never log, persist or replay messages.
3. Provide a localized empty heading and a pure, range-checked age formatter. Mac shows **No Archived Tabs**. Windows distinguishes **No Matches** during search. A successful empty projection shows the heading unless restoring. A failed read, stale delivery, malformed frame or mismatched session clears the controls without claiming a successful search. Retire the Swift snapshot on rejection. Drop both sides at close.
4. Record IDs retain buttons across reordering and label changes. Duplicate addresses stay distinct. Disabled rows show **Unavailable**. During restoration all row actions are disabled. Deliver each click synchronously as ASCII `1|session|revision|record` with uppercase UUIDs and decimal revision. Each resolution attempt retires the displayed Swift snapshot. Supply current scope, query and busy state, then refresh. Resolution uses `libraryArchiveRestore` against a fresh owner read and returns IDs only. An asynchronous caller must revalidate before any later transaction.

## Evidence and limits

Reviewed Aven `0491dd58` on 31 December 2026 for QUI-570, using the [owner and restore checks](../../core/Sources/AvenCoreDesktopBridge/DesktopLibraryArchive.swift), [Mac archive](../../platforms/macos/Sources/AvenUI/LibraryView.swift#L155), [Windows archive](../../platforms/windows/WinUI/LibraryView.h#L991), [UI behavior](../../docs/UI_BEHAVIOR.md), [design](../../DESIGN.md) and [Eidos 511fc143](https://github.com/quiddance/eidos/tree/511fc14368bb1be5459189e08f09a102ff529f39/crates/eidos).

[Swift tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopLibraryResultsTests.swift) and [headless Eidos tests](../../platforms/desktop/library-view/tests/archive.rs) share a [synthetic frame and intent](../../platforms/desktop/library-view/tests/fixtures/archive-v1.json). With the pinned Custos sibling run `swift test --filter 'DesktopLibraryArchiveTests|DesktopLibraryResultsTests|DesktopArchiveTests'`. With the reviewed Eidos sibling run the following in the Rust crate.

```sh
cargo fmt --all -- --check
cargo test --offline --locked
cargo clippy --offline --locked --all-targets -- -D warnings
cargo check --offline --locked --target aarch64-pc-windows-msvc
```

The owner excludes private and protected scopes. Full Library integration needs separate qualification for broader profile visibility, search input, status announcements, restore progress and failure, focus, favicons, native accessibility, relative-time updates and motion. English action labels and geometry are provisional. The scroll view currently mounts every projected row. Large archive performance and native platform parity are unverified. Windows evidence covers Rust compilation only.

## Shared empty results · QUI-862

On 2 January 2027 UTC, compared Aven main `40c5a02f` in
[Mac ArchivedTabs](../../platforms/macos/Sources/AvenUI/LibraryView.swift)
and [Windows LibraryView](../../platforms/windows/WinUI/LibraryView.h).
The [composed search](../../platforms/desktop/library-view/src/search.rs)
and [Downloads](../../platforms/desktop/download-view/src/results.rs)
now use one [Library message](../../platforms/desktop/library-view/src/message.rs)
on Eidos `20a9906b`. Mac uses the archivebox and **No Archived Tabs**
even during a search. Windows uses **No Matches** and **Try another search.**
for a nonempty query, and **No Archived Tabs** for an empty one.
The heading requests a polite announcement on Windows. The composed
presentation records only whether an accepted query was empty. It leaves
scope, ranking and restore to the owner. Existing standalone callers keep
the plain status. Unknown statuses, an oversized query, pending restore
and denied results never become a successful empty message.

[Shared tests](../../platforms/desktop/library-view/tests/support/search.rs)
cover replacement, denial and editor retention. At `e3d84212` the
[Mac](../../tools/eidos-settings-probe/native/WorkspaceHost.md) and
[Windows](../../tools/eidos-settings-probe/native/windows/workspace.md)
workspace probes each passed twice in isolated guests. Typing a miss hid
the previous result and showed the platform message. Clear restored the
result and removed the empty labels and icon. These tests do not establish
visual parity, screen reader delivery, focus traversal or motion. Archive
header spacing is tracked under QUI-863. The open Mac system presentation
differences in QUI-859 also apply to this shared layout.

| Evidence | SHA-256 |
| --- | --- |
| Mac probe | `5de63aa9b05801b057d78dc7fa15bc8bd491609d1095b03fda8cf1fd02f9f5bf` |
| Windows probe | `9abab9968fd463e862d95a56fff381edb92e8f8e2441325d428ca1952492c8df` |
| Windows receipt | `f723952ace53dd941a2231cc3e9527e19fb6d82251444852c94956eeca181395` |

## Composed restore rows · QUI-864

The 2 January 2027 UTC source review used Aven `40c5a02f`,
[ArchivedTabs](../../platforms/macos/Sources/AvenUI/LibraryView.swift)
and [WinUI archive results](../../platforms/windows/WinUI/LibraryView.h).
The [shared row](../../platforms/desktop/library-view/src/lib.rs)
keeps the existing restore intent and one button per record. Both layouts
inset populated content by 12 and separate rows by 4. The title and
secondary line truncate independently. Mac places relative time beside
the origin column and uses Restore Tab help. Windows includes age and
availability in the detail line and uses the title as the tooltip.
Unavailable records stay disabled. Restoring disables the row without
turning a temporary state into permanent unavailability. The legacy
standalone result mount and owner format are unchanged.

[Shared tests](../../platforms/desktop/library-view/tests/archive.rs)
exercise updates to labels and authority, disabled rows and stale actions.
At `052cb121` on Eidos `20a9906b`, the [Mac](../../tools/eidos-settings-probe/native/WorkspaceHost.md)
and [Windows](../../tools/eidos-settings-probe/native/windows/workspace.md)
probes each passed twice in isolated guests. Both checked a disabled row,
the current accessible name and restore imagery through search and clear.
The Windows check also verified unavailable help and minimum height.
Neither probe restores a real tab.

Leading artwork is separate under QUI-865. The current framework uses
secondary text for the Mac age. Windows status remains in the accessible
name because a separate item status is unavailable in this SDK.
Real screen readers, relative-time refresh, focus restoration, motion,
pixels and delivery to a live browser remain unverified.

| Evidence | SHA-256 |
| --- | --- |
| Mac executable | `e5773fe1bd77d0018ea390a246b518807b0fee2d16fc10ea1fb1b216db2a00e3` |
| Windows executable | `9068a40da5a807f2d2e6974c892bec32837a163df16fccda7765d262d9819d8a` |
| Windows receipt | `eeee7a2fc21cbf767b4e3b930f2e0a640ec3bd86a867bcd0adca3dafa231c098` |

## Shared tab artwork · QUI-865

Source review on 2 January 2027 UTC used Mac TabSidebar.swift,
Windows SidebarIcons.h and both LibraryView implementations at
Aven `40c5a02f`. Both clients show a globe when no usable icon is
available. The [shared icon slot](../../platforms/desktop/components/tab_icon.rs)
now renders this fallback for the [sidebar](../../platforms/desktop/sidebar-view/src/tab_icon.rs)
and composed archive results. The existing sidebar still owns its
authorization, artwork choices, encoded bytes and decoder lifetime.
The archived row uses a leading 16-unit slot and 14-unit decorative
globe. Its title still names the only restore button. No live icon data,
page lookup, profile access or image requests enter the archive fixture.

At `89076d1a` on Eidos `20a9906b`, both guests passed twice.
AppKit checked the globe before the title, its accessibility exclusion
and removal on navigation. WinUI counted a globe in each row, verified
enabled and disabled examples, and checked removal on search. The WinUI
glyph checks do not establish placement or rendered pixel equality.
The reference asset directories remained identical to main. The five
Windows visual builder unit tests passed. Real favicon delivery, custom
icons, decoding failures in live data and native appearance remain open.

| Evidence | SHA-256 |
| --- | --- |
| Mac executable | `a49b14db25c6fe3ab6d09f890974191843702e592d90386d57a5ad63f3ec2d56` |
| Windows executable | `7cb443ac0f938d98969652dcfa7cd9c4f805b2552cdf2071f0ed1ee88a9cc5bc` |
| Windows receipt | `303e2f8a819b1ad88476199898aad6e0e46f3a027d006869a9e3d8d216370718` |
