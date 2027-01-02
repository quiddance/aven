# Inactive toolbar composition · QUI-578

[ToolbarView](../../platforms/desktop/toolbar-view/src/lib.rs) joins one
[address action](address-view.md) and one [navigation group](navigation-view.md)
under a shared window, selection lifetime and delivery gate. Mount both slots
once in the same synchronous root build. The caller chooses placement. The
[synthetic host](../../platforms/desktop/toolbar-view/tests/common/mod.rs)
places the Mac group above the address and the Windows group beside it.
Neither layout supplies native chrome, editors, icons or positioning metrics.

## Delivery

Bind the window UUID independently. Deliver one complete UTF-8 v1 object
of at most 1 MiB with the bound window, positive increasing revision,
positive page lifetime and both original child objects. Only an explicit
null navigation field gives an address-only presentation. Keep page stable
for display updates. Increase it for every target change including a return
to an earlier target and any transition into or out of address-only mode.

Use distinct, newly issued tokens on every refresh. The view rejects token
collisions within the frame and reuse from the most recent accepted frame.
The producer must never recycle tokens or assign new revisions to queued
content. Child decoders receive original bytes to catch duplicate fields.
Eidos batches changes to both slots together. A new page with invalid child
data advances the page and revision floors, but only a successful delivery
establishes whether navigation is present. A corrected higher revision on
that same page can therefore recover. Failed or absent input clears
both slots and retires local admission. On a failed host delivery stop input,
drop queued events and explicitly clear or close the native root. A failed
snapshot alone cannot prove native pixels disappeared.

The first enabled click consumes admission for both slots before emitting
the unchanged ASCII action. The Swift owner must revalidate window, token
and current selection and refresh after activation even on failure. Native
input on a retained control has no source revision. Discard queued input at
transitions. Keep addresses and event payloads out of logs.

## Checks and provenance

On 31 December 2026 the implementation used Aven `10023c68` with
address hint support from `e9489919`,
[Swift contract fixtures](../../platforms/desktop/toolbar-view/tests/fixtures/toolbar-v1.jsonl)
at `0a98c934`, [Mac placement](../../platforms/macos/Sources/AvenUI/AvenView.swift),
[Windows placement](../../platforms/windows/WinUI/TitleBar.h) and
[Eidos #27](https://github.com/quiddance/eidos/tree/76758d57c160b808f49555ef01517ccea76ea052/crates/eidos).
The [offline tests](../../platforms/desktop/toolbar-view/tests/toolbar.rs)
exercise both placements, cross-slot consumption, node identity, independent
windows, malformed input and revocation inside a batch. The ARM64 check
cross-compiles on macOS. Browser routing, native focus and visual or spoken
output remain unverified. No product or E2E entry point changes.

```sh
export CARGO_TARGET_DIR="$PWD/.local/toolbar-target"
cd platforms/desktop/toolbar-view
cargo fmt --check
cargo test --offline --locked
cargo clippy --offline --locked --all-targets -- -D warnings
cargo check --offline --locked --all-targets --target aarch64-pc-windows-msvc
cargo build --offline --locked --target aarch64-pc-windows-msvc
cargo build --offline --locked --example round_trip
```

The [non-shipping example](../../platforms/desktop/toolbar-view/examples/round_trip.rs)
accepts the synthetic owner UUID followed by five newline-terminated frames
on stdin, each line bounded to 4096 bytes before LF. Use only the first
five fixture scenarios with live owner-issued tokens. It sends and flushes
one event per frame on stdout in edit-current, back, forward, stop and reload
order. Run without arguments for Mac placement and with `--windows` for Windows
placement. Both independent runs produced identical five-event output from
the synthetic fixtures. The filter reads no files and returns failure on
unexpected input or dispatch.

## Native checks · QUI-579

On 31 December 2026, [AppKit](../../tools/eidos-settings-probe/native/Toolbar.md)
and [WinUI](../../tools/eidos-settings-probe/native/windows/toolbar.md)
each passed twice in isolated guests using Eidos #27 and the same six
[synthetic frames](../../tools/eidos-settings-probe/tests/fixtures/toolbar-native-v1.jsonl).
The address button survived warning updates. AppKit cleared the help
on the button and its cell. WinUI restored “Open Location”. Both checked
ordered action bytes. WinUI delivered its last event after the controls
cleared. AppKit checked the accumulated bytes after clearing without
asserting the timing of that callback. Swift revalidation is tested separately. These checks do not cover visible
geometry, screen readers, physical input or a live Chromium page.
