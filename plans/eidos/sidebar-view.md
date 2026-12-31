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
