# Sidebar presentation transfer · QUI-557

This inactive adapter connects the [window-scoped Swift read](scoped-sidebar.md) to a [Rust presentation model](../../platforms/desktop/sidebar-ui/src/lib.rs). It introduces no C export, Eidos dependency, browser route or persisted data.

## Version 1

The [Swift encoder](../../core/Sources/AvenCoreDesktopBridge/DesktopSidebarTransfer.swift) emits UTF-8 JSON after a successful scoped read. The envelope carries version 1, the destination window and Space as uppercase UUID strings, `pinsCollapsed` and the ordered rows. Each row is a single named case with a payload. See the [synthetic fixture](../../platforms/desktop/sidebar-ui/tests/fixtures/sidebar-v1.json) for each shape.

- Essential, pin, folder pin and regular tab entries keep their tab identity across moves. A tab carries the existing display title and separate active and organization selection flags.
- A folder supplies its parent when present, depth, name, path, disclosure and live status. A folder pin supplies its containing folder ID and depth.
- A split carries its own ID, layout and ordered pane tabs. Divider and New Tab are structural rows. No localized action labels, profile records or separate URL fields cross this boundary.

Keep one `Sidebar` per regular window. Pass the destination's **independently known** window and Space IDs to `replace` alongside the current bytes. Scope row keys to that pair. AvenCore decides access, visibility, placement and order. Rust checks the transfer version and shape, including unique identities, split sizes and at most one active tab. It rejects embedded NUL characters in titles, folder names and paths before display. It preserves the supplied order.

Apply synchronously on the owner thread. Always forward absence as `None` on denial, lock, closure or encoding failure. Absence, malformed input and scope mismatches clear the previous snapshot. Invalidate any retained controls when that happens. Never queue or replay bytes. IDs alone cannot detect stale results in the same scope. The model accepts trusted local bridge data only. Titles and paths can be sensitive. Never log, store or upload the transfer.

## Verification

Both [Swift](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopSidebarTransferTests.swift) and [Rust](../../platforms/desktop/sidebar-ui/tests/transfer.rs) exercise the same fixture. Swift replaces only its synthetic window UUID with the runtime ID for the comparison. Rust checks the nested Unicode labels, split panes, selection and rejection of malformed or stale input. Swift verifies the [layout fixture](../../platforms/desktop/sidebar-ui/tests/fixtures/layouts-v1.json) against every encoded AvenCore layout and its tile count. Rust checks each layout with the expected count and a missing pane. Use the pinned Custos sibling for Swift.

```sh
swift test --scratch-path .local/swift-build --filter 'DesktopSidebarTransferTests|DesktopScopedSidebarTests|DesktopSidebarSelectionTests|SidebarSnapshotTests'
cd platforms/desktop/sidebar-ui
cargo fmt --all -- --check
cargo test --offline --locked
cargo clippy --offline --locked --all-targets -- -D warnings
cargo check --offline --locked --target aarch64-pc-windows-msvc
```

The 31 December 2026 review used QUI-557, Aven draft `e9f807e5`, [shared row semantics](sidebar-rows.md), [existing Swift JSON delivery](../../core/Sources/AvenCoreDesktopBridge/DesktopShortcutIntent.swift) and [shared split layouts](../../core/Sources/AvenCore/SplitLayout.swift). The Windows check covers Rust compilation only. Actual host transport, retained Eidos controls, runtime lifetime checks and [browser qualification](../eidos-desktop.md#implementation-and-activation) remain open.
