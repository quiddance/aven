# Page Actions connection control · QUI-580

The inactive [connection view](../../platforms/desktop/connection-view/src/lib.rs)
renders one Page Actions indicator. It sends an inspection request only from
a live button. A passive summary has no click handler. The view cannot open
a certificate, change a browser page or establish a security verdict.

## Trusted transfer

Only accept complete v1 presentations from the Swift owner bound to this
window. **Swift is the sole authority for security and inspection.** The
[decoder](../../platforms/desktop/connection-view/src/frame.rs) checks
structure, canonical UUIDs, window identity, a known symbol, security code
0–3, Boolean inspection capability and bounded text. It does not infer
security from English, validate certificates or authenticate input. Never
pass web content or untrusted bytes to this interface.

Use the exact [shared fixture fields](../../platforms/desktop/connection-view/tests/fixtures/connection-v1.jsonl).
Limit the UTF-8 object to 1 MiB and each title and detail to 4096 bytes,
without control characters. The title must be nonblank. Assign a strictly
increasing positive revision before queuing. Keep the positive opening
generation stable only for the same live panel and document. Advance it
for replacement, including a same-address reload. Issue a new token on
every presentation. Rust rejects reuse of the latest token. Never reissue
older tokens or retag earlier input as current. Give each inspectable
token its own button identity even for identical content. A delayed click
must never resolve to newer evidence after a signal update completes.
Check focus restoration on replacement before native activation.

A missing or rejected presentation revokes the action and clears the item.
After a failed native send, retire the owner and explicitly clear or close
the root because a failed snapshot may leave pixels visible. Discard pending
native input at transitions. Each enabled token can emit one ASCII
`1|WINDOW|TOKEN|certificate` event. Revalidate on the browser executor
immediately before inspection. Refresh even on failed action delivery.
Keep tokens, page data and payloads out of logs.

## Rendering and resources

The caller must verify every entry of `SYMBOLS` before mount. Return false
for any missing resource and close the mount if its resources become
unavailable. No artwork or file paths travel in a frame. No new assets
are included.

- Mac uses a 17 pt required Apple template in a centered 28 pt slot.
  Follow [Find registration](../../tools/eidos-find-probe/geometry/FindTemplates.swift)
  with each symbol as its own registry key. Verify nonempty catalog commands
  before creating the regular image. Supply current system green, orange,
  red and secondary colors through the host signal. The passive template
  has an image label. The inspectable button has a decorative template.
  Both carry a separate detail value. Only the button has an inspection hint.
- Windows uses the [regular Aven font mappings](../../platforms/desktop/icons/aven_font_icons.h)
  at 17 DIP in a 28 DIP slot. Package and verify AvenIcons.ttf and its license.
  The passive element is named text. Inspection uses a button with decorative
  content. The [palette](../../platforms/desktop/connection-view/src/windows.rs)
  mirrors ApplyConnectionColor and defers to system foreground in high contrast.
  Supply the active scheme and Windows palette. Help includes the detail and,
  for an action, View Certificate. Tooltip and spoken help remain separate.
  [Native Windows](../../platforms/windows/WinUI/PageActions.h) disables
  text scaling for the passive glyph. The Eidos #29 opt-out applies only to this
  passive icon. Verify enlarged text and the fixed slot before claiming parity.

## Provenance and verification

Reviewed 31 December 2026 against Aven `20f9fbc4`,
[PageConnection](../../core/Sources/AvenCore/PageActions.swift),
[Mac PageConnectionIndicator](../../platforms/macos/Sources/AvenUI/PageActions.swift),
[WinUI Page Actions](../../platforms/windows/WinUI/PageActions.h),
[connection requirements](../../docs/UI_BEHAVIOR.md),
[catalog provenance and licenses](../../assets/icons/README.md),
Swift fixtures `6b60e77d` and
[Eidos #29](https://github.com/quiddance/eidos/tree/6c0430434494c4ecaf0d569187dc5382a9f8a38e/crates/eidos).
The [headless checks](../../platforms/desktop/connection-view/tests/controls.rs)
exercise both presentations, emitted help and tooltip commands, role changes,
single-use routing, batch retirement and missing-resource rejection. Tests
model successful registration. They do not validate native rendering, actual
template or font loading, colors on screen, accessibility announcements,
keyboard focus or certificate inspection. No shipping route changes.

Use the clean pinned sibling from the Aven root on macOS.

```sh
export CARGO_TARGET_DIR="$PWD/.local/connection-target"
cd platforms/desktop/connection-view
cargo fmt --check
cargo test --offline --locked
cargo clippy --offline --locked --all-targets -- -D warnings
cargo check --offline --locked --all-targets --target aarch64-pc-windows-msvc
cargo build --offline --locked --target aarch64-pc-windows-msvc
```
