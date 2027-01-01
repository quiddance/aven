# QUI-613 · Opt-in command editor

[CommandEditor](../../platforms/desktop/command-view/src/editor.rs)
mounts one plain Eidos input above the existing results. The ordinary
CommandView still leaves editing to the host. No live route changed.

- Create one binding per command opening with a fresh Swift session UUID,
  the current accessible label and initial draft. The first valid result
  frame creates CommandBarInput and requests focus once. Result refreshes
  retain the editor. The host owns activation and eventual focus restoration.
- Pass generation zero for the initial presentation. Each committed edit
  advances generation and immediately revokes old results and Return.
  Forward the edit locally on the owner thread. Never queue, serialize,
  log or persist query text. Marked drafts remain in the editor.
- Apply a newer result revision with the generation captured at request
  time. An older generation's result is ignored. Missing data, a future
  generation or a rejected current frame permanently retires the binding,
  including before first presentation. Retire on denial or scope loss.
- A row choice or Return consumes the displayed revision before notification.
  Swift must revalidate [selection](command-selection.md), scope, draft,
  admission and actual destination before effects. A terminal action
  requires immediate retirement. If Swift keeps the opening, a delayed
  edit is a new query and cannot rearm the prior submission. Refresh only
  after checking current owner state, even on rejected actions.
- EditorEvent carries session, last presented revision and local generation.
  Return supplies Shift, Control, Alt and Command independently. The host
  supplies outer window, Space and root revision, current focus, marked
  text, completion and key repeat facts for QUI-612. Tab handling stays
  in the host. No command semantics or shortcut routing run in Rust.

## Verification and provenance

Reviewed 31 December 2026 at Aven 838beac1 using [command behavior](../../docs/UI_BEHAVIOR.md#command-bar),
[Mac input](../../platforms/macos/Sources/AvenUI/CommandBarInput.swift),
[Windows command bar](../../platforms/windows/WinUI/CommandBar.h),
the shared command rows and Eidos 8c2ce745 input, plain style and submit
APIs. The ID and zero insets are provisional. [Synthetic tests](../../platforms/desktop/command-view/tests/editor.rs)
check a retained node with no extra text or focus writes, marked input,
stale row and generation rejection, modifiers, single delivery and teardown.
They do not establish native focus, composition, selection, accessibility
or visual parity.

From platforms/desktop/command-view with the [component SDK](component-check.md) adjacent to Aven run

```sh
cargo fmt --check
cargo test --offline --locked
cargo clippy --offline --locked --all-targets -- -D warnings
cargo check --offline --locked --all-targets --target aarch64-pc-windows-msvc --target aarch64-unknown-linux-gnu
```

## Empty results and history

QUI-734 was checked against Aven `6ca33f06` on 1 January 2027,
including the [Mac result stack](../../platforms/macos/Sources/AvenUI/CommandBar.swift),
[Windows result notices](../../platforms/windows/WinUI/CommandBar.h)
and [desktop metrics](../../platforms/desktop/prototype/appearance.h).
The shared controls use Eidos `b27be025`.

The [command owner](../../core/Sources/AvenCoreDesktopBridge/DesktopCommandBar.swift)
classifies the current projection. Only editor frames carry the optional
status. It contains a prompt kind, the current provider display name when
needed and the history failure flag. Keep raw drafts out of the status.
[Transfer](../../core/Sources/AvenCoreDesktopBridge/DesktopCommandTransfer.swift)
checks the status again before acting. The existing [results view](../../platforms/desktop/command-view/src/lib.rs)
renders plain text without creating selectable targets or replacing the field.

[Swift owner checks](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopCommandStatusTests.swift)
cover provider names, stale actions and command-only input.
[Editor tests](../../platforms/desktop/command-view/tests/editor.rs) cover
both layouts. The [paired check](../../platforms/desktop/command-view/examples/keyboard_exchange.rs)
uses synthetic history failure and recovery, with no browsing data.
Live provider transitions, native announcement, visual parity and motion
still need verification.
