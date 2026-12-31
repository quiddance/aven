# Inactive navigation controls · QUI-576

The standalone [navigation view](../../platforms/desktop/nav-view/src/lib.rs) presents three standard Eidos text buttons in a row. Back and Forward each use the owner’s availability. Loading selects Stop in place of Reload. The separate enabled bit governs that third button, including a disabled Stop. The owner supplies all browser policy. The view has no page data, execution, client route or new ABI.

Mount once on the UI thread with the regular window’s independent canonical UUID. At production assign a strictly increasing positive revision and a positive, monotonically increasing opaque page lifetime. Hold the lifetime steady for updates to the same target. Advance it for every selection or target replacement, including a return to an earlier selection. Deliver both values alongside each original frame. Never renumber queued frames or replay tokens. Pass absence on revocation. Invalid, stale, missing or foreign frames clear the controls.

Each accepted presentation requires a fresh single-use token. The view checks consecutive reuse and consumes local eligibility on the first enabled click. Send the exact ASCII event to the current Swift resolver, which must check the token and current target again. Refresh even if the action fails. Drop pending native input at transitions. Native clicks on retained IDs carry no source revision. Each surviving action retains its ID within a page lifetime. Mode changes replace only the Reload or Stop control. A clear or page change retires every ID, even when changes share a reactive batch.

## Evidence

Reviewed 31 December 2026 using QUI-576, Aven draft `b64a0881`, [navigation behavior](../../docs/UI_BEHAVIOR.md), [retained controls](command-view.md), the Swift owner’s [shared synthetic contract](../../platforms/desktop/nav-view/tests/fixtures/navigation-v1.jsonl) and [Eidos #26](https://github.com/quiddance/eidos/tree/511fc14368bb1be5459189e08f09a102ff529f39/crates/eidos). [Headless tests](../../platforms/desktop/nav-view/tests/controls.rs) inspect button titles, availability via event dispatch, node identity, stale clicks and exact returned bytes. Text titles are provisional English labels. Native accessibility announcements, icons, keyboard handling, layout, visuals and browser routing remain unverified.

Use a separate checkout pair and verify the sibling pin before running from Aven’s root. The Windows ARM64 check covers compilation only.

```sh
test "$(git -C ../eidos rev-parse HEAD)" = 511fc14368bb1be5459189e08f09a102ff529f39
test -z "$(git -C ../eidos status --porcelain)"
export CARGO_TARGET_DIR="$PWD/.local/nav-target"
cd platforms/desktop/nav-view
cargo fmt --check
cargo test --offline --locked
cargo clippy --offline --locked --all-targets -- -D warnings
cargo check --offline --locked --tests --target aarch64-pc-windows-msvc
```
