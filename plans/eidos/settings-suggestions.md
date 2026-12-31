# QUI-591 · Native Windows Settings suggestions

The opt-in [search mount](../../platforms/desktop/settings-view/src/header/search.rs)
extends the [Windows header](settings-header.md) with one Eidos search field.
It leaves Mac, the default sidebar and all browser routes unchanged. The
[Swift transfer](settings-search-transfer.md) still owns matching, admission,
history and effects. No result filtering or new popup implementation lives here.

## Synchronous delivery

1. Mount `WindowsHeader::mount_with_search` once per opening, with the same
   owner and independent search session as the Back-only mount. Verify
   the packaged Aven font provides both regular arrow.left and
   magnifyingglass glyphs before mounting.
   The 48 DIP row keeps **Find a setting** (ID `SettingsSearch`) mounted,
   initially disabled. Deliver the existing v1 snapshots with their revision.
   A valid frame enables editing. A rejected or missing frame disables the
   field, clears text and results, and retires Back. Close the host if a
   rejected delivery prevented a native flush.
2. Pass each committed edit directly to the trusted owner on its thread.
   Handle it synchronously before the next input. Never enqueue obsolete
   replies. Editing immediately revokes the old choices and Back while
   leaving the editor enabled. Neither the query nor preedit text belongs in
   presentation frames, action bytes, logs or diagnostics. Native editor
   state survives ordinary frame updates.
3. Preserve order and key each result by its issuing revision and zero-based
   index. The native list may contain duplicate captions. No rows and no
   empty message closes the list. The unmatched message is inert.
   Highlighting a row leaves text and navigation unchanged. Accepted keys
   emit the original `pick:N` action. Synchronous bare submit emits `enter`
   only for a live, open, nonempty result set. Back and both submit paths
   share the same single-use revision. Eidos validates native row identity
   and list generation before forwarding a selection.
4. The visibility callback reports the live revision and native open state.
   A close revokes that revision and preserves the query. Ignore visibility
   notifications after consumption. For dismissal without another edit,
   retire the Swift result and reissue a closed-list frame to refresh Back.
   Only route a real native Escape through the owner's dismissal policy.
   A close notification alone supplies no reason. Apply a returned text
   clear through `clear_query(source_revision)` before sending the next
   frame. Later committed edits or frames invalidate that clear. Revalidate
   scope and deferred focus effects using the existing transfer contract.

## Evidence and limits

Reviewed 31 December 2026 against Aven `076d01d0`,
[SettingsHeader.h](../../platforms/windows/WinUI/SettingsHeader.h),
[DesktopSettingsSearchTransfer](../../core/Sources/AvenCoreDesktopBridge/DesktopSettingsSearchTransfer.swift)
and [Eidos #32](https://github.com/quiddance/eidos/blob/495a87d789169e2d8d34e43038f0e011ac06275d/docs/controls.md#winui-query-icon-and-popup-height).
For comparison, Aven `4f118a5d` used [Eidos #31](https://github.com/quiddance/eidos/tree/40f6ba2847623c399316f386f8cad51fa3e2679a)
with the system Find icon. Reproduce the original checks with #32. Use the current
[component pin](component-check.md) for integration. The Windows field now uses the [regular Aven glyph](../../platforms/desktop/icons/aven_font_icons.h)
U+F132 at 15 DIP and caps the suggestion list at 320 DIP. WinUI may
shorten the list when space is limited. Native icon rendering, popup
geometry, title and caption placement, Escape handling, composition,
focus through Back replacement and assistive behavior still need host
qualification. No synthetic focus or keyboard input substitutes for that work.

[Headless tests](../../platforms/desktop/settings-view/src/header/search/tests.rs)
exercise committed edits and bare submit through the Eidos event API, and
call the Rust suggestion handler directly for duplicate labels, preview,
replay, stale keys and visibility. Eidos only connects the native suggestion
binding on Windows. Thirteen tests passed across the Settings crate on the
Mac host. The Windows target was cross-compiled only. Run in the crate
with the clean pinned sibling checkout.

```sh
cargo fmt --check
cargo test --offline --locked
cargo clippy --offline --locked --all-targets -- -D warnings
cargo check --offline --locked --all-targets --target aarch64-pc-windows-msvc
cargo build --offline --locked --target aarch64-pc-windows-msvc
```

## First popup after enabling search

Source review of #32 identified a first-delivery risk. When an initially
disabled editor receives enablement and open results in one batch,
[the WinUI host](https://github.com/quiddance/eidos/blob/495a87d789169e2d8d34e43038f0e011ac06275d/backends/windows/main.cpp#L1039-L1062)
synchronizes enabled state after applying the commands.
[The popup](https://github.com/quiddance/eidos/blob/495a87d789169e2d8d34e43038f0e011ac06275d/backends/windows/suggestions.h#L146)
can still see the disabled editor and remain closed. [Eidos #33](https://github.com/quiddance/eidos/tree/d4b3c21d070b9e9a6bf92a944929949055fbaf92)
applies suggestion lists after synchronizing native enablement. It
changes only the WinUI host and C++ checks. Keep the original failed
[guest run](../../tools/eidos-settings-probe/native/windows/search.md)
on record. Checking row data, a closed field or the underlying Rust
callbacks alone cannot verify popup behavior in an active window.

The [separate visible guest run](../../tools/eidos-settings-probe/native/windows/search.md#separate-visible-guest-run--31-december-2026)
on #33 confirmed first open, dismissal and replacement twice. The editor
remained unfocused at the recorded checkpoints. This leaves native input,
IME and hidden activation unverified. Window visibility and the host
revision both changed between experiments, so the results do not isolate
the earlier failure's cause.
