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
