# Shared desktop composition · QUI-563

[DesktopView](../../platforms/desktop/desktop-view/src/lib.rs) mounts the existing [sidebar](sidebar-view.md) and [Find](find-component.md) together in one Eidos root per regular window. The parent still owns the root receiver, chrome, page slot, placement and input routing. The row grouping is provisional. No native integration, binding selection, ABI or route changes are included. [QUI-536](../eidos-desktop.md#implementation-and-activation) still needs both real test hosts.

## Find features

The crate forwards the optional Find features `apple-templates`, `apple-submit-selection` (includes templates), `button-feedback`, `windows-accelerator`, `windows-palette` and `localized-counts`. All six remain off by default. Hosts choose the reviewed subset for their platform. Enabling the formatter leaves label delivery with the caller.

## Delivery

- Keep the handle on the owning UI thread. Apply complete frames synchronously outside reactive batches, before flushing any native updates. Allocate strictly increasing revisions per mount **when producing** each frame, including revocations. Never relabel delayed responses with a newer revision. Foreign-window and older or duplicate deliveries leave the current mount untouched.
- Pair the scoped [sidebar token and bytes](sidebar-intents.md) from a single read. Include Find only while shown. Use the current Space and opaque document and [presentation](find-session.md) identities. Change the document identity even on a same-URL reload. Omit query replacement on ordinary count and sidebar updates. A new scope starts with an empty field unless the owner explicitly supplies a query for that scope.
- Apply an absent frame on lock or access loss **before** granting access again. Drop the view before destroying the root. Failed current frames clear both components and consume their revision. A deferred fresh mount also fails closed. Retire the sidebar binding on rejection or revocation. Never queue, persist or log editors or transfers.
- Resolve sidebar intents through the current binding. Route Find intents only to the matching window, Space, document and live presentation. Return false for an undelivered edit. Access, command validation and search remain the owner's responsibility.

## Evidence and limits

Source review on 31 December 2026 used the QUI-563 request, Aven `27e9202c`, [design principles](../../DESIGN.md), [behavior](../../docs/UI_BEHAVIOR.md), the component contracts above and [Eidos 75139a99](https://github.com/quiddance/eidos/tree/75139a99879b82c9dc2425cd019a1764b37e2025/crates/eidos).

[Headless tests](../../platforms/desktop/desktop-view/tests/composition.rs) exercise two roots, scoped actions, retained editor identity and text, sidebar selection labels, rejected or stale frames, retirement across scope transitions and teardown. With Eidos beside Aven, run these in the crate.

```sh
cargo fmt --all -- --check
cargo test --offline --locked
cargo clippy --offline --locked --all-targets -- -D warnings
cargo check --offline --locked --target aarch64-pc-windows-msvc
cargo test --offline --locked --all-features
cargo clippy --offline --locked --all-features --all-targets -- -D warnings
cargo check --offline --locked --all-features --target aarch64-pc-windows-msvc
```

Inspector data cannot establish native selection ranges. IME, actual page focus, accessibility, native teardown, resizing, clipping, performance and visual parity require separate integration checks. Windows evidence here covers compilation only.
