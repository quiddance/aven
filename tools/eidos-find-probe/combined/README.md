# Four surfaces in one runtime

This offline experiment checks [Aven's host design](../../../plans/eidos/desktop-hosts.md).
Folio and the standalone Find probe normally both export `eidos_app_create`.
Link the **one combined archive** into a consumer. Linking two standalone Rust
archives could duplicate the runtime or select a factory by link order.

Folio keeps the default entry and its two existing Lorica factories. This
workspace disables Find's default factory and exposes `aven_find_create`.
Create each root on the host UI thread, use the same Eidos ABI for all four,
and release each root once. The two Lorica panels have the same identifier.
Retain the actual handle for routing.

## Reproduce

Use a clean [Eidos #11](https://github.com/quiddance/eidos/pull/11) checkout named
`eidos` beside Aven. Cargo's lockfile does not pin a path dependency. The
workspace patch keeps Folio's Lorica dependency at `25a3e8e5` on that same Eidos
checkout. No application dependency or product build setting changes.
With dependencies cached, run from this directory.

```sh
set -e
test "$(git -C ../../../../eidos rev-parse HEAD)" = fd72852c06319a1c05b293d4de4025661e508ec7
test -z "$(git -C ../../../../eidos status --porcelain)"
export CARGO_TARGET_DIR="$PWD/../../../.local/combined-target"
cargo tree --offline --locked -i eidos
cargo fmt --check
cargo clippy --offline --locked --all-targets -- -D warnings
cargo test --offline --locked
cargo test --offline --locked --manifest-path ../Cargo.toml
cargo test --offline --locked --manifest-path ../../folio-eidos/Cargo.toml
cargo build --offline --locked --target aarch64-apple-darwin
cargo build --offline --locked --target aarch64-pc-windows-msvc
```

The last two commands require the matching Rust targets on the Mac host.
Inspect the archive's defined external symbols with `nm` or `llvm-nm`.
Expect one definition each of `eidos_app_create`, `aven_lorica_privacy`,
`aven_lorica_page`, `aven_find_create` and `eidos_ui_updates`.
The [factory test](tests/factories.rs) tries each snapshot against all four
roots, rejects malformed input, then updates each surviving root as siblings
are destroyed.

## Evidence and limits

On 31 December 2026 with Aven base `ba960857` and Eidos #5 at `c6a310d2`, separate
temporary consumers exercised the archive in isolated ARM64 guests. The
windowless AppKit host mounted four roots, applied scoped updates and disposed
of siblings. It used measurement substitutes for Folio's native views. A
headless Windows C consumer also rejected swaps between the Lorica panels and
checked Find actions after other roots were destroyed. The commands above
reproduce the portable tests and archive builds. The guest consumers were
one-off linkage checks.

The QUI-546 revision adds a second named Find factory for isolated presentation
checks. Both combined archives built on the Mac host and the same four-root
Rust test passed on Eidos #6 at `a8287b78` and #7 at `524012f7`. The separate guest linkage evidence above
remains specific to #5.

Neither guest exercised a full browser window. Production Folio extensions,
WinUI rendering, Chromium startup, keyboard routing, delayed callbacks,
motion and visual parity remain open.
