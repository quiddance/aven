# Shared Settings navigation controls · QUI-568

The inactive [Swift transfer](../../core/Sources/AvenCoreDesktopBridge/DesktopSettingsTransfer.swift) projects the [Settings navigation owner](settings-navigation.md) into a [Rust view](../../platforms/desktop/settings-view/src/lib.rs) mounted in an existing Eidos tree. No browser route or ABI changes.

## Synchronous delivery

1. Create a transfer for one Settings presentation. Supply its window and session UUIDs independently to the mount. Keep both on the owner thread. On every context or capability change, refresh with the current host inputs and native navigation admission. Send the revision separately with the returned bytes, including missing frames.
2. The v1 payload carries ordered rows, group names, titles, selected ID, admission and an optional detail Back label. IDs 1 through 11 identify General, Account, Privacy, Profiles, Passwords & Autofill, Links, Live Folders, Dynamic Essentials, Shortcuts, Icon and Advanced respectively. Only Account may be omitted. The transfer keeps the owner's provider title and platform-specific icon label. The view checks identity, version, revision, row structure, selection and labels before building controls.
3. Section rows use Eidos selectable controls. Headings are text. Detail Back is a separate button. Disabled frames still show the selection. Callbacks emit ASCII `1|window|session|revision|target` with canonical UUIDs, decimal revision and section ID, or zero for detail Back. Resolve immediately through `perform` with fresh host capabilities and admission. The transfer consumes a matching action before the owner rechecks its scope. Refresh after handling it. Never replay or log messages.
4. Missing, stale and malformed frames clear the controls. Retire the Swift delivery on rejection. Drop both sides when closing. An owner must use a fresh session for a new presentation.

## Evidence and limits

Source review on 31 December 2026 used the QUI-568 request, Aven `229e8eb6`, [Settings behavior](../../docs/UI_BEHAVIOR.md#settings), [design](../../DESIGN.md), the [Mac sidebar](../../platforms/macos/Sources/AvenUI/SettingsWindow.swift), [Windows map](../../platforms/windows/WinUI/SettingsParity.h), [Windows header](../../platforms/windows/WinUI/SettingsHeader.h) and [Eidos 511fc143](https://github.com/quiddance/eidos/tree/511fc14368bb1be5459189e08f09a102ff529f39/crates/eidos).

[Swift tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopSettingsTransferTests.swift) and [headless controls](../../platforms/desktop/settings-view/tests/controls.rs) share [synthetic snapshots and exact action bytes](../../platforms/desktop/settings-view/tests/fixtures/navigation-v1.json). Run the Swift filter `DesktopSettingsTransferTests|DesktopSettingsNavigationTests|SettingsCapabilityTests` with the pinned Custos sibling. In the Rust crate with the [current component SDK](component-check.md) run

```sh
cargo fmt --all -- --check
cargo test --offline --locked
cargo clippy --offline --locked --all-targets -- -D warnings
cargo check --offline --locked --target aarch64-pc-windows-msvc
```

Control placement is provisional. Pane content, Site Transparency entry, provider marks, native admission and effects, focus, assistive behavior and visual parity remain outside this check. [Shared search and history](settings-search.md) supply the inactive
[Windows header](settings-header.md). Use the sidebar variant without
the detail Back button when the header owns Back. Keep the ordinary
standalone sidebar on Mac. Native input, focus and popup behavior in
the combined Windows header remain unverified.
