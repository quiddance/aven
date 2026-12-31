# Retained command result controls · QUI-564

The inactive [command view](../../platforms/desktop/command-view/src/lib.rs) mounts a result list and a separate horizontal strip of frequent sites under a parent Eidos tree. The [command presentation model](command-transfer.md) validates each delivery. Swift still owns the original targets, lookup, ordering, selection, eligibility and submission. The native field, focus, IME, keyboard handling, browser routes and C ABI are unchanged.

## Mount and delivery

1. Mount once on the UI thread with the independently supplied opening ID. Keep the view for this opening only. Drop it on close or scope loss. Mount a new view for another opening.
2. Forward every owner revision synchronously to `apply`, including `None` for absence. Forwarding stale, invalid or wrong-session input clears both groups. A later valid frame uses fresh controls after a clear, even if both changes occur inside one reactive batch.
3. Each enabled button emits an intent containing the opening, the current revision and either a result handle or a frequent-site handle. Never execute an intent without independently validating the current owner, revision, membership and availability. No dispatch or submission is provided here. Never queue clicks or replay transfers. Do not persist or log payloads or visible labels.

The model’s opaque handles remain the keys across reorder and label updates. A revision change invalidates callbacks from the previous presentation before Eidos finishes reconciling. A retained control clicked after reconciliation refers to the refreshed presentation. The raw click has no source revision, so a host must discard delayed native events before handing them to the tree.

## Provisional presentation

Each row exposes a selected trait independently of enabled state. Its accessible label combines the visible title, detail and hint, omitting redundant hints equal to the title. An empty title gets an English fallback. Result rows use a vertical collection and frequent sites a horizontal one. All rows mount at once. Spacing, typography, clipping, localization, icons, scrolling, hover, motion and native accessibility still need platform qualification. Headless inspection does not show what a screen reader announces.

## Verification and provenance

Reviewed 31 December 2026 against QUI-564 and Aven draft `1d6a66eb`, [command behavior](../../docs/UI_BEHAVIOR.md#command-bar), [scoped rows](command-rows.md), [shared fixture](../../platforms/desktop/command-ui/tests/fixtures/command-v1.json) and [retained sidebar controls](sidebar-view.md). [Eidos #26](https://github.com/quiddance/eidos/tree/511fc14368bb1be5459189e08f09a102ff529f39/crates/eidos) provides keyed collections, selectable content buttons, reactive labels and the list style. One style subscription reads the list tokens and the row’s enabled state together, so refreshing the theme preserves disabled controls. The shared handle derives ordering for Eidos keyed lookups only. Rows follow the owner’s order.

[Headless tests](../../platforms/desktop/command-view/tests/controls.rs) use synthetic data and inspect Eidos updates for selection, enabled state and movement. They exercise scoped events, reordering, renaming, disabled and frequent-only states, token changes and batched invalidation. This standalone view opts into Eidos #26. Other desktop components and native pilots retain their own older pins, including Eidos #25 for the sidebar view. Use a separate checkout pair for this build. The Cargo path dependency does not verify the sibling revision. From the Aven root run the following checks.

```sh
set -e
test "$(git -C ../eidos rev-parse HEAD)" = 511fc14368bb1be5459189e08f09a102ff529f39
test -z "$(git -C ../eidos status --porcelain)"
export CARGO_TARGET_DIR="$PWD/.local/command-target"
cd platforms/desktop/command-view
cargo fmt --all -- --check
cargo test --offline --locked
cargo clippy --offline --locked --all-targets -- -D warnings
cargo check --offline --locked --target aarch64-pc-windows-msvc
```

The Windows ARM64 check covers Rust compilation. Live input delivery, rendering, browser integration and [E2E qualification](../eidos-desktop.md#implementation-and-activation) remain open.
