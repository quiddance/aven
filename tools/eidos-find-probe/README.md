# QUI-510 Find surface experiment

This isolated crate exercises the [desktop migration decision](../../plans/eidos-desktop.md)
with synthetic data. It does not change Aven builds or dependency pins.
Both hosting experiments can call `eidos_app_create` for the same surface.
The reusable `find_view` takes the surface's single snapshot receiver.
Each host owns and destroys its root on its UI thread.

## Reproduce offline

Place a clean checkout of [Eidos draft #11](https://github.com/quiddance/eidos/pull/11)
beside the Aven worktree as `eidos`. The lockfile covers registry dependencies.
Check the path dependency separately. From this directory with dependencies cached, run

```sh
set -e
test "$(git -C ../../../eidos rev-parse HEAD)" = fd72852c06319a1c05b293d4de4025661e508ec7
test -z "$(git -C ../../../eidos status --porcelain)"
export CARGO_TARGET_DIR="$PWD/../../.local/find-target"
cargo fmt --check
cargo test --offline --locked
cargo clippy --offline --locked --all-targets -- -D warnings
```

The [presentation experiment](presentation/README.md) adds an independent
factory for native controls. The default factory still builds the original row.

## Synthetic protocol

Send a UTF-8 JSON snapshot via `eidos_ui_snapshot`. For example,

```json
{"count":"1 of 2","previous":false,"next":true,"close":true,"replace_query":"sample"}
```

The host supplies display text and all three button enablement flags.
Omit `replace_query` or use null to preserve the draft during unrelated updates.
The optional `shown` flag defaults to true. Set it to false to hide the row
without removing the controls. An empty count hides its label. The optional
`select_all` flag defaults to false. Pass true only on the snapshot requesting
focus and selection, including a repeated keyboard command. The
[selection check](selection/FindSelection.swift) exercises this in a guest window.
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

On Windows the presented surface uses six grid columns. When a popup
owns the border, pass its actual outer width in DIP as `outer_width` on
every snapshot, including after resize. Resize the Eidos viewport to the
available inner size. The outer width selects the existing compact spacing
below 250 DIP. When omitted, the viewport width selects the spacing.
The width must be finite and positive if provided.

## Delayed host actions · QUI-511

Use a separate root per window. Give every binding of the root to a document
and open Find session a new, strictly increasing positive 64-bit integer
`generation`. Use an integer codec that preserves all 64 bits. Start scoped
hosts with a complete snapshot, for example

```json
{"generation":1,"replace_query":"","count":"","previous":false,"next":false,"close":true}
```

Keep the generation on every refresh. When changing it, supply the new
document's query explicitly, even if empty. First binding also requires the
query. A malformed, missing or older generation after binding rejects the
entire snapshot before the editor changes. Never wrap or reuse a generation.
The original unscoped fixture remains available for hosts that never bind.

The Rust view copies the generation into the top level of edits, submits,
button actions and delivery errors **when emitting them**. For instance,
`{"action":"find.next","generation":1}` may be delivered after switching
to generation 2. The receiving host must match both the originating root and
its current active generation before dispatch. Retire the binding immediately
on dismissal, navigation, tab change or shutdown, including a hidden retained
row. Reject unscoped deliveries in a scoped host. If binding fails, keep the
destination inactive until a complete snapshot succeeds. Do not route by the
window or tab focused at delivery time.

[ABI tests](src/generation_tests.rs) cover independent roots, delayed batches,
hidden edits, teardown, oversize edits and invalid transitions. The
[native checks](native/README.md#queued-actions-across-documents) exercise
actual deferred host callbacks. This contract starts when Rust receives an
event. Native input still in flight before that point, IME composition during
rebinding and Chromium completion callbacks need separate browser checks.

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
[upstream host contract](https://github.com/quiddance/eidos/blob/fd72852c06319a1c05b293d4de4025661e508ec7/include/eidos_ui.h).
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
already focused field. [Eidos draft #5](https://github.com/quiddance/eidos/pull/5) covers that operation
and hiding a retained control without losing its state. Test both with native
input. Aven still owns the destination window, Chromium startup and returning
focus to the correct page. A standalone host needs separate evidence for native
page stacking and dispatcher shutdown. See the [host inventory](../../plans/eidos/desktop-hosts.md).

## AppKit selection check · QUI-543

Build the [native AppKit host](native/README.md) first. From the Aven root
with the same paths, compile the separate test executable on macOS.

```sh
out="$PWD/.local/mac-native"
lib="$PWD/.local/find-target/aarch64-apple-darwin/debug/libaven_find_probe.a"
xcrun swiftc -Onone -target arm64-apple-macosx13.0 \
  -module-cache-path "$out/cache" -I "$out" \
  tools/eidos-find-probe/selection/FindSelection.swift \
  "$out/libEidosHost.a" "$lib" -framework AppKit -o "$out/FindSelection"
```

Run `./FindSelection --guest-selection` **only in the isolated hidden guest**.
It activates its own window there. Require exit 0 and the success line.
The field must retain its identity across hide and reveal. A queued selection
must never take focus from the neighboring field after hiding or closing.
The check uses AppKit marked text directly. Exercise real input methods and
assistive technologies separately.

On 30 December 2026 in the hidden macOS 26.6.2 guest, two initial inspections
failed because they searched for views in a tree exposing text field cells.
Traversal from the window with exact cell or view identity found the query
once when visible, zero times while hidden and once after reveal. The
neighboring field remained present. Both controls carried their expected IDs,
but neither exposed cell reported an ID in this traversal. External automation
and screen reader output remain unverified. Unicode reselection, marked text
and focus cancellation passed. The original two-root AppKit consumer also
passed unchanged against draft #5.
