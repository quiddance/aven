# Inactive address button · QUI-577

[AddressView](../../platforms/desktop/address-view/src/lib.rs) renders one
Eidos content button. The browser supplies a display label, security hint
and the owning window identity. It keeps the editor, shortcuts, adjacent
actions and all placement. No production route includes the component.

## Contract

Bind the host style and canonical uppercase window UUID independently at
mount. For each delivery supply the [v1 object](../../platforms/desktop/address-view/tests/fixtures/address-v1.jsonl),
a positive increasing revision assigned at production and a positive context
number. Increase context on any target change, including returning to a
previous tab or replacing the same document. Keep it stable for display-only
updates. An empty browser still has an address action and needs its own context.

Use at most 1 MiB of UTF-8 JSON. A nonblank label cannot contain control
characters. Accept only an empty hint or `Connection is not secure`. The view
never classifies addresses. It retains the same button through updates in
one context. A missing or invalid frame, stale revision, context rollback
or repeated latest token revokes the button. Clear or close the host on
failed delivery, since failed snapshots may leave native pixels on screen.

Each activation consumes its presentation before emitting exactly
`1|WINDOW|TOKEN|edit-current` as ASCII. Issue a fresh token for every frame
and revalidate it against current ownership before any effect. The view
retains only the latest token. Never retag older payloads as new or record
address data in logs. Refresh after a click, including delivery failures.

## Evidence and limits

Reviewed 31 December 2026 against Aven `89d73d10`, the [address behavior](../../docs/UI_BEHAVIOR.md#address-bar-and-loading),
[Mac address button](../../platforms/macos/Sources/AvenUI/AddressBar.swift),
[Windows address button](../../platforms/windows/WinUI/AddressBar.h),
[identity parser](../../platforms/desktop/identity/src/lib.rs), fixtures
`7893792d` and [Eidos #26](https://github.com/quiddance/eidos/tree/511fc14368bb1be5459189e08f09a102ff529f39/crates/eidos/src).

The Mac name is “Address bar”. Windows uses the visible label, prefixed
with “Not secure, ” when the owner supplies a warning. **Eidos #26 lacks a
separate content-button accessibility hint.** The view keeps the warning
available as data. It cannot publish the Mac hint or Windows HelpText.
Leave activation blocked until framework support and native checks cover
this gap. Icons, single-line truncation, tooltips, focus and assistive
technology remain unverified.

The [headless tests](../../platforms/desktop/address-view/tests/address.rs)
check both names, labels, separate hint data, exact intent bytes, retained
identity, batched replacement, teardown and invalid input. All five passed
on macOS. The Windows ARM64 library cross-compiled without guest execution.
Run from the Aven root with the clean pinned Eidos sibling and an isolated
target slot.

```sh
export CARGO_TARGET_DIR="$PWD/.local/address-target"
cd platforms/desktop/address-view
cargo fmt --check
cargo test --offline --locked
cargo clippy --offline --locked --all-targets -- -D warnings
cargo build --offline --locked --target aarch64-pc-windows-msvc
```
