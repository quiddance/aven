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

Use a clean [Eidos #20](https://github.com/quiddance/eidos/pull/20) checkout named
`eidos` beside Aven. Cargo's lockfile does not pin a path dependency. The
[Folio manifest](../../folio-eidos/Cargo.toml) selects Lorica `acbdeaa6`
from Aven main `b7301222`. This workspace's patch redirects Lorica UI to
the same Eidos checkout as Folio and Find. The standalone Folio patch
does not propagate to a consuming Cargo workspace.
With dependencies cached, run from this directory.

```sh
set -e
test "$(git -C ../../../../eidos rev-parse HEAD)" = 1db4784a8feb49b4a06c4e00b42d91aaba71ae8a
test -z "$(git -C ../../../../eidos status --porcelain)"
export CARGO_TARGET_DIR="$PWD/../../../.local/combined-target"
cargo tree --offline --locked -i eidos
cargo tree --offline --locked -i lorica-ui
cargo fmt --check
cargo clippy --offline --locked --all-targets -- -D warnings
cargo test --offline --locked
cargo test --offline --locked --manifest-path ../Cargo.toml --all-features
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

## Updating the probe

When main changes Folio's Lorica revision, refresh this separate lockfile
with `cargo update --offline -p lorica-ui` after caching the exact revision.
Verify that only the expected dependency changed. Check for a single Eidos
and Lorica UI in the combined tree. Rebuild each experimental client with
its matching native backend, header and combined archive. Keep the
[shipping SDK pins](../../folio-eidos/pins.json) and build slots separate.
In particular, use an explicit pinned `AVEN_FOLIO_SDK` for a Mac product
build so the experimental sibling cannot become the default host.

## Evidence and limits

For the reconciliation of `df1bfc42` with `b7301222`, the offline Rust
tests passed on Eidos #20 for the combined factory, Find with all features
and standalone Folio. These checks cover synthetic snapshots. They do not
exercise the new navigation repair action in Chromium or requalify earlier
native captures with the updated Lorica archive.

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

## Common Mac and Windows build

On 31 December 2026 at Aven `022034f4`, [the Windows host](Windows.md)
and the Mac mounted Find experiment linked the combined crate built with
the same feature selection and clean Eidos #16 at `51130b8a`.
The macOS ARM64 archive had SHA-256
`31b6b83ad43a237516838aa5727bab65525ca112ab45d7271404f0d34edd34d0`.
The Windows ARM64 archive had SHA-256
`3a9826b6c8803ea159d33d3655cdfd0655ef6dfebf15cd159cdbea321de72af1`.
These identify the tested inputs. Local build paths can affect archive bytes.

In the hidden Mac guest the named Find factory mounted 20 synthetic panels
twice. Each repeat matched its own frames. All 20 panels still differed
from the SwiftUI reference at main `a3cfd503`. This verifies common linkage
and Find mounting. It leaves pixel parity and simultaneous native use of the
other factories open.
