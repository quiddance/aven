# QUI-510 Find surface experiment

This isolated crate exercises the [desktop migration decision](../../plans/eidos-desktop.md)
with synthetic data. It does not change Aven builds or dependency pins.
Both hosting experiments can call `eidos_app_create` for the same surface.
The reusable `find_view` takes the surface's single snapshot receiver.
Each host owns and destroys its root on its UI thread.

## Reproduce offline

Place a clean checkout of [Eidos draft #4](https://github.com/quiddance/eidos/pull/4)
beside the Aven worktree as `eidos`. The lockfile covers registry dependencies.
Check the path dependency separately. From this directory with dependencies cached, run

```sh
set -e
test "$(git -C ../../../eidos rev-parse HEAD)" = aa8904166d55aa2f5f0c8c9d6ad91c4fb5122a96
test -z "$(git -C ../../../eidos status --porcelain)"
export CARGO_TARGET_DIR="$PWD/../../.local/find-target"
cargo fmt --check
cargo test --offline --locked
cargo clippy --offline --locked --all-targets -- -D warnings
```

## Synthetic protocol

Send a UTF-8 JSON snapshot via `eidos_ui_snapshot`. For example,

```json
{"count":"1 of 2","previous":false,"next":true,"close":true,"replace_query":"sample"}
```

The host supplies display text and all three button enablement flags.
Omit `replace_query` or use null to preserve the draft during unrelated updates.
Only replace the query outside composition. No programmatic replacement emits an edit.
The host owns routing, command eligibility and search semantics.

Drain updates after each event or snapshot. Copy intent bytes before releasing the
batch. Deliver later on the owning loop. The field `find.query` emits
`{"edit":"sample"}` on committed changes and a separate
`{"submit":{"shift":true,"control":false,"alt":false,"command":false}}`
for Shift+Return. Buttons emit an action carrying their exact ID, for example
`{"action":"find.next"}`. Other button IDs are `find.previous` and `find.close`.
The count uses `find.count`.

A serialized edit can exceed Eidos's 1 MiB message limit, including from JSON
escaping. The probe attempts `{"error":"edit-undelivered"}` on rejection.
Delivery during shutdown is not guaranteed. Recovery and preventing subsequent
commands against stale data require host qualification.

## Limits

[Headless tests](tests/surface.rs) use the public Eidos ABI and inspect real Rust
controls. They do not exercise native hosts, operating system IMEs or Chromium.
Compared with [macOS](../../platforms/macos/Sources/AvenUI/PageFindBar.swift)
and [Windows](../../platforms/windows/WinUI/PageFindBar.h), the provisional row
uses text buttons, a persistent count node and synthetic English labels.
Appearance, layout, focus return, native shortcuts, announcements, timing,
accessibility peers and the browser journey remain unverified.

## Host comparison

The 30 December 2026 experiment uses the Aven sources linked above at `3ddb50ab`,
the [Find behavior](../../docs/UI_BEHAVIOR.md#L1517) and the
[upstream host contract](https://github.com/quiddance/eidos/blob/aa8904166d55aa2f5f0c8c9d6ad91c4fb5122a96/include/eidos_ui.h).
It isolates the shared editor transaction before either browser hosts it.
Keep the two process models on the same Rust surface. Build on the Mac host with
Rust 1.96.0, using the checked inputs and target directory above.

```sh
cargo build --locked --offline --lib --target aarch64-apple-darwin
cargo build --locked --offline --lib --target aarch64-pc-windows-msvc
```

The static libraries export the default factory for an isolated process. In Aven
the existing Folio integration already supplies a runtime. Use a distinct
factory and the same Eidos revision for all surfaces before linking them together.
Do not load the experiment alongside the current Folio library.

Eidos confirmed that a focus request alone cannot select all text in an
already focused field. The upstream follow-up for QUI-543 covers that operation
and hiding a retained control without losing its state. Test both with native
input. Aven still owns the destination window, Chromium startup and returning
focus to the correct page. A standalone host needs separate evidence for native
page stacking and dispatcher shutdown. See the [host inventory](../../plans/eidos/desktop-hosts.md).
