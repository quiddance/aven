# Shared desktop composition · QUI-563, QUI-567 and QUI-571

[DesktopView](../../platforms/desktop/desktop-view/src/lib.rs) mounts the existing [sidebar](sidebar-view.md), [command results](command-view.md) and [Find](find-component.md) together in one Eidos root per regular window. The parent still owns the root receiver, chrome, page slot, placement and input routing. The row grouping is provisional. No native integration, binding selection, ABI or route changes are included. [QUI-536](../eidos-desktop.md#implementation-and-activation) still needs both real test hosts.

## Find features

The crate forwards the optional Find features `apple-templates`, `apple-submit-selection` (includes templates), `button-feedback`, `windows-accelerator`, `windows-palette` and `localized-counts`. All six remain off by default. Hosts choose the reviewed subset for their platform. Enabling the formatter leaves label delivery with the caller.

## Delivery

- Keep the handle on the owning UI thread. Apply complete desktop frames synchronously on the owner thread, including inside an Eidos snapshot batch. Allocate strictly increasing revisions per mount **when producing** each frame, including revocations. Never relabel delayed responses with a newer revision. Foreign-window and older or duplicate deliveries leave the current mount untouched.
- Pair the scoped [sidebar token and bytes](sidebar-intents.md) from a single read. Include Find only while shown. Use the current Space and opaque document and [presentation](find-session.md) identities. Change the document identity even on a same-URL reload. Omit query replacement on ordinary count and sidebar updates. A new scope starts with an empty field unless the owner explicitly supplies a query for that scope.
- Apply an absent frame on lock or access loss **before** granting access again. Drop the view before destroying the root. Failed current frames clear all components and consume their revision. Retire the sidebar binding on rejection or revocation. Never queue, persist or log editors or transfers.
- Resolve sidebar intents through the current binding. Route Find intents only to the matching window, Space, document and live presentation. Return false for an undelivered edit. Access, command validation and search remain the owner's responsibility.

## Command openings and independent refreshes

- Include a `CommandScope` only while the command bar is open. Supply the current window, Space and the [Swift transfer’s session UUID](command-transfer.md). The owner must allocate a fresh UUID for every opening and context replacement, including a changed profile or split target. A continuous identical scope means the same opening even when Find switches documents. Omit the scope to close. A mismatched window or Space inside a current desktop frame rejects the frame.
- After applying the opening, capture `command_route()` once. Send every command revision through `apply_commands` with this exact route and its own increasing revision, including missing data. Never relabel delayed bytes with a newer route. Command refreshes do not advance the desktop revision or replace the Find field. Sidebar and Find updates with an unchanged command scope do not replay results.
- A missing or invalid command delivery clears the current results alone. A retired or foreign route cannot clear or update its successor. Closing, replacing the scope, losing the window or dropping the root retires the command controls and their route. The route is available immediately after a valid opening, including before control construction.
- Each emitted `CommandEvent` retains its originating route and typed opaque intent. Check `is_current_command` before using it. This checks mount identity, current revision and enabled membership only. The browser must still validate the target and context. No submission is performed. The native text field, keyboard handling and focus remain with the host. Never queue events or store payloads.

## Snapshot delivery

Eidos batches the snapshot receiver. A new editor generation carries its validated initial Find state into construction. If a count refresh arrives before construction, it preserves an earlier explicit query unless a newer replacement supersedes it. The command opening prepares a scoped receiver before controls exist. The owner can deliver the initial command frame through the captured route in the same snapshot callback. Keyed construction attaches the controls to the prepared state. Only the opening generation determines whether controls are replaced.

No intermediate flush is required. Control inspection is meaningful after the outer batch returns. Rejection and revocation also invalidate pending mounts. Dropping the desktop handle releases the owner callback even while the Eidos root remains alive. Host receivers should hold weak references when their owner also owns the UI.

## Evidence and limits

Source review on 31 December 2026 used the QUI-563 request, Aven `27e9202c`, [design principles](../../DESIGN.md), [behavior](../../docs/UI_BEHAVIOR.md), the component contracts above and [Eidos 75139a99](https://github.com/quiddance/eidos/tree/75139a99879b82c9dc2425cd019a1764b37e2025/crates/eidos).

[Headless tests](../../platforms/desktop/desktop-view/tests/composition.rs) exercise two roots, scoped actions, retained editor identity and text, sidebar selection labels, rejected or stale frames, retirement across scope transitions and teardown. The QUI-567 review on 31 December 2026 used Aven `1958d7bc`, the [command transfer](command-transfer.md), [retained command controls](command-view.md) and [Eidos #26](https://github.com/quiddance/eidos/tree/511fc14368bb1be5459189e08f09a102ff529f39/crates/eidos). Additional tests exercise all three surfaces together, rejection of previous command revisions, close and reopen with a deliberately repeated session ID, route replacement, revocation inside a batch and independent root identity. Layout remains provisional.

The QUI-571 review on 31 December 2026 used Aven `0491dd58`, [Eidos snapshot delivery at #26](https://github.com/quiddance/eidos/blob/511fc14368bb1be5459189e08f09a102ff529f39/crates/eidos/src/embedding.rs), [Find validation](../../platforms/desktop/find-ui/src/lib.rs) and [command preparation](../../platforms/desktop/command-view/src/lib.rs). A synthetic test invokes `eidos_ui_snapshot` with existing command transfer bytes and passes a typed desktop frame from the test owner. It verifies immediate availability on return, retained updates, replacement, stale input and callback retirement. This does not define a native desktop wire format.

The standalone composition now opts into Eidos #26. Other standalone pilots and native collectors retain their own documented pins. Run from a dedicated Aven checkout with the Eidos sibling beside it.

```sh
set -e
test "$(git -C ../eidos rev-parse HEAD)" = 511fc14368bb1be5459189e08f09a102ff529f39
test -z "$(git -C ../eidos status --porcelain)"
export CARGO_TARGET_DIR="$PWD/.local/command-target"
cd platforms/desktop/desktop-view
cargo fmt --all -- --check
cargo test --offline --locked
cargo clippy --offline --locked --all-targets -- -D warnings
cargo check --offline --locked --target aarch64-pc-windows-msvc
cargo test --offline --locked --all-features
cargo clippy --offline --locked --all-features --all-targets -- -D warnings
cargo check --offline --locked --all-features --target aarch64-pc-windows-msvc
```

Inspector data cannot establish native selection ranges. IME, actual page focus, accessibility, native teardown, resizing, clipping, performance and visual parity require separate integration checks. The [native probe runs](window-frame.md#native-probes--qui-575) separately cover synthetic AppKit and WinUI roots.
