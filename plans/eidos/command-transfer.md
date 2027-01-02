# Desktop command presentation transfer · QUI-562

The inactive [Swift encoder](../../core/Sources/AvenCoreDesktopBridge/DesktopCommandTransfer.swift) reads [existing command rows](command-rows.md). The [Rust model](../../platforms/desktop/command-ui/src/lib.rs) receives only presentation values. No renderer, client route, C ABI, submission or persistence is added.

## Version 1

Create one transfer for each dedicated command bar opening, keeping the frequent-site option fixed. On the owner thread bind a fresh Rust receiver to the transfer’s session UUID. Refresh synchronously after every relevant change and deliver the current revision and optional bytes together. Supply the session and revision independently of the JSON. Drop both objects and invalidate retained controls on closure or context loss. Never queue or replay transfers.

The UTF-8 JSON contains version 1, a random uppercase session UUID, an increasing positive revision, an ordered list and a separate frequent strip. Rows supply a positive numeric handle, visible title, detail and hint, and the existing enabled and selected flags. The list has exactly one selection unless empty, even when the selected row is disabled. Frequent rows cannot be selected.

[CommandBarSession](../../core/Sources/AvenCore/CommandBarSession.swift) keeps the selected index nonnegative. [Desktop enumeration](../../core/Sources/AvenCoreDesktopBridge/DesktopCommandBar.swift) clamps it to the list including New Document before emitting rows. It never tests enabled state when comparing indices. With only frequent sites there is no selected row.

Swift checks typed identities across both groups before assigning handles. Handles stay stable across reordering while the same identity remains present. Removal, query replacement or denial retires those handles. Compare handles only within the same opening. They carry no authority to submit or navigate. Swift retains the underlying typed targets, including original URLs. The displayed text can itself contain a URL or sensitive input. Never log, store or upload it.

Always forward absence as `None`. Refresh increments the revision even on denial. Rust clears displayed rows on absent, malformed, stale or wrong-session input and consumes each new owner revision even on failure. An empty valid frame still supplies a presentation. These checks assume a trusted, synchronous local caller.

## Verification and provenance

Reviewed on 31 December 2026 against QUI-562, Aven draft `b28b70a5`, [desktop command row projection](../../core/Sources/AvenCoreDesktopBridge/DesktopCommandBar.swift), [display address handling](../../core/Sources/AvenCore/CommandBarResult.swift), [command behavior](../../docs/UI_BEHAVIOR.md#command-bar) and [the sidebar transfer](sidebar-transfer.md). The projected targets can include original history addresses that differ from visible labels. The transfer therefore encodes explicit visible fields only. The Rust model uses the sidebar model’s existing locked Serde dependencies. On 31 December 2026 the UUID parser from [sidebar-ui](../../platforms/desktop/sidebar-ui/src/lib.rs) at draft `27e9202c` moved into [desktop identity](../../platforms/desktop/identity/src/lib.rs). Both models use the same uppercase UUID type. The sidebar reexports `Id` for existing callers.

[Swift](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopCommandTransferTests.swift) compares sorted JSON against the [shared synthetic sequence](../../platforms/desktop/command-ui/tests/fixtures/command-v1.json), substituting only the runtime session UUID. The sequence covers a display address with the hidden query and fragment removed, a selected disabled row and absence after a Space switch. [Rust](../../platforms/desktop/command-ui/tests/transfer.rs) also checks rejection of extra target fields, duplicate handles, invalid selection, stale revisions and wrong sessions.

```sh
swift test --scratch-path .local/swift-build --filter 'DesktopCommandTransferTests|DesktopCommandRowsTests'
cd platforms/desktop/command-ui
cargo fmt --all -- --check
cargo test --offline --locked
cargo clippy --offline --locked --all-targets -- -D warnings
cargo check --offline --locked --target aarch64-pc-windows-msvc
```

The Windows check covers Rust compilation only. Host transport, rendering, accessibility and [browser qualification](../eidos-desktop.md#implementation-and-activation) remain open.
