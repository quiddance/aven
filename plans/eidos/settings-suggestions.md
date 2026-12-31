# QUI-591 · Native Windows Settings suggestions

The opt-in [search mount](../../platforms/desktop/settings-view/src/header/search.rs)
extends the [Windows header](settings-header.md) with one Eidos search field.
It leaves Mac, the default sidebar and all browser routes unchanged. The
[Swift transfer](settings-search-transfer.md) still owns matching, admission,
history and effects. No result filtering or new popup implementation lives here.

## Synchronous delivery

1. Mount `WindowsHeader::mount_with_search` once per opening, with the same
   owner, icon check and independent search session as the Back-only mount.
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
and [Eidos #31](https://github.com/quiddance/eidos/blob/40f6ba2847623c399316f386f8cad51fa3e2679a/docs/controls.md#winui-search-suggestions).
The draft supplies a system Find icon. The current Aven query icon, maximum
popup height, title and caption placement, native Escape handling, composition,
focus through Back replacement, and assistive behavior still need host
qualification. No synthetic focus or keyboard input substitutes for that work.

[Headless tests](../../platforms/desktop/settings-view/src/header/search/tests.rs)
exercise committed edits and bare submit through the Eidos event API, and
call the Rust suggestion handler directly for duplicate labels, preview,
replay, stale keys and visibility. Eidos only connects the native suggestion
binding on Windows. Twelve tests passed across the Settings crate on the
Mac host. The Windows target was cross-compiled only. Run in the crate
with the clean pinned sibling checkout.

```sh
cargo fmt --check
cargo test --offline --locked
cargo clippy --offline --locked --all-targets -- -D warnings
cargo check --offline --locked --all-targets --target aarch64-pc-windows-msvc
cargo build --offline --locked --target aarch64-pc-windows-msvc
```
