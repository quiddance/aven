# QUI-609 · Single-use archive selection

One [archive presentation](library-results.md) permits one restore attempt
across all records. The first enabled click consumes the active revision
before the callback. This blocks reentrant and repeated clicks, including
one on another record before Swift sends an update. The same gate disables
all restore buttons when Eidos publishes the batch. Disabled rows and
restoring frames cannot initiate a selection.

Submit the unchanged scoped bytes synchronously to the
[Swift owner](../../core/Sources/AvenCoreDesktopBridge/DesktopLibraryResults.swift)
and refresh after either acceptance or rejection. Only a newer valid
revision can restore availability. Ordinary updates preserve keyed row
identity through reordering, title changes and consumption. Clearing or
emptying the list ends that lifetime. Use a new mount and session for a new
scope. This binding performs no actual restore.

## Evidence

On 31 December 2026, reviewed Aven 4def1df5, the
[archive validation](../../core/Sources/AvenCoreDesktopBridge/DesktopLibraryArchive.swift),
[shared binding](../../platforms/desktop/library-view/src/lib.rs) and
Eidos 8c2ce745. On the original code, the new
[headless regression](../../platforms/desktop/library-view/tests/archive.rs)
emitted four intents for one revision across two synthetic records.
It now emits one, checks both button updates and verifies a later revision.
The dispatch unit test exercises nested delivery and a stale attempt
against a newer revision. The existing move and invalidation tests pass.

From platforms/desktop/library-view run the [offline checks](library-results.md)
and use cargo check with --all-targets for aarch64-pc-windows-msvc and
aarch64-unknown-linux-gnu. These compile checks do not exercise native
input, running browsers or persistent data.
