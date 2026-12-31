# QUI-589 · Inactive Windows Settings header

[WindowsHeader](../../platforms/desktop/settings-view/src/header.rs)
offers a standalone Back slot and an opt-in [native suggestion
binding](settings-suggestions.md) that includes the same slot. The [Swift search owner](settings-search.md) retains
matching, admission, history, selection, capability checks and focus policy.
Neither path replaces the live Settings window.

## Delivery

1. Verify the packaged Aven font contains the regular arrow.left glyph.
   Mount WindowsHeader once for the window and a fresh search session.
   In the same root mount [SettingsView](../../platforms/desktop/settings-view/src/lib.rs)
   with `mount_with_windows_header` and a separate sidebar session. This
   opt-in suppresses the sidebar detail button while still validating its
   frame. The header shows one Back button, disabled without a destination.
   Mac and standalone hosts keep the ordinary sidebar mount.
2. Deliver both owners' explicit updates on the owner thread when context
   changes. Batch them together, using each transfer's own positive,
   increasing revision. Never infer a header update from the sidebar or
   reuse a session on reopen. On denial or delivery failure revoke both
   bindings with fresh `apply(revision, None)` calls, close the native list
   and retire stale transfers. A missing frame clears the view and returns
   false. Drop both mounts on teardown.
3. Only accept trusted [v1 search frames](../../platforms/desktop/settings-view/tests/fixtures/search-v1.jsonl)
   up to 32 KiB with at most 64 static nonblank control-free labels of up
   to 256 UTF-8 bytes each. No query, profile text, editor values or
   provider names belong in frames or logs. Preserve order and duplicate
   labels. Absent suggestions close the list. An empty result displays
   the inert “No matching settings” message.
4. Retain the exact suggestions handle together with the native result
   list. Pass it to `choose` with `Pick(index)` for selection or Enter
   on a selected row, or `Enter` for bare Enter. Never reconstruct an old
   choice from a current list or by matching display text. A fresh frame
   invalidates the old handle even if labels match.
5. The first valid action consumes the revision before emitting ASCII
   `1|WINDOW|SESSION|REV|ACTION` with `back`, `pick:N` (zero-based) or
   `enter`. Revalidate with the current Swift owner and refresh after
   dispatch. Each revision replaces the Back node to prevent a queued
   click reaching a new destination. **Keyboard focus may be lost on
   replacement**, including after edits. Verify focus preservation and
   assistive behavior in both native and composed hosts before activation.

## Implementation evidence

Reviewed 31 December 2026 against Aven `546c057d`,
[SettingsHeader.h](../../platforms/windows/WinUI/SettingsHeader.h),
[SidebarStyle.h](../../platforms/windows/WinUI/SidebarStyle.h), the generated
[Aven font map](../../platforms/desktop/icons/aven_font_icons.h) and
[Eidos #30](https://github.com/quiddance/eidos/tree/d84dfb3d28c3e7cc82c2e0981520506b98865706).
Back uses the existing regular U+F018 decorative glyph at 16 DIP in a
34 by 32 DIP named button. The generic WinUI search binding remains with
Eidos. Native text entry, popup presentation, composition, focus, keyboard
routing, motion and visual parity are unverified.

[Six header tests](../../platforms/desktop/settings-view/tests/header.rs)
use synthetic fixtures from `07680c78` and exercise paired delivery,
clear, exact events, stale lists and clicks, malformed input and replay.
Three existing sidebar tests also passed. Run in the Settings view crate
with the pinned sibling checkout.

```sh
cargo fmt --check
cargo test --offline --locked
cargo clippy --offline --locked --all-targets -- -D warnings
cargo check --offline --locked --all-targets --target aarch64-pc-windows-msvc
cargo build --offline --locked --target aarch64-pc-windows-msvc
```
