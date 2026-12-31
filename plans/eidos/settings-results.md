# QUI-602 · On-demand Settings results

Nick chose on-demand search for Mac Settings. This inactive binding shares
the [v1 transfer](settings-search-transfer.md) and result handling with the
[Windows header](settings-header.md). It mounts no controls and adds no
permanent field or Windows header to Mac. Windows keeps its existing header,
native list and sidebar integration. Swift owns matching, admission,
history, destinations and effects.

## One explicit opening

1. On an explicit request, create a fresh Swift session and call
   [TransientSearch::open](../../platforms/desktop/settings-view/src/header.rs)
   with the expected window and session UUIDs and a synchronous action sink.
   Keep the editor and raw query native. Never log them or the frames.
2. Apply each trusted owner frame with its increasing revision. A missing,
   stale, malformed or foreign frame invalidates all handles and Back.
   On failure close the native list and drop the binding. Also drop on
   teardown or scope loss, even before the first frame.
3. Capture the frame's opaque stamp and suggestions handle with the native
   controls. Absent suggestions close the list. An empty message stays
   visible but inert. Keep label order and duplicates. Pass the original
   handle to choose with Pick(index) or bare Enter. Back uses the original
   stamp and is available only when the owner says so, including with no
   list. Never look up current handles for queued events.
4. The first valid action consumes the revision before the callback.
   Revalidate the scoped action immediately in Swift. Native dismissal
   uses dismiss with the original stamp, including after consumption.
   It emits no navigation action and permanently retires that binding.
   Reopening creates a new binding with a fresh session. Revision numbers
   alone cannot identify an opening.

## Evidence and limits

Reviewed 31 December 2026 against QUI-602, Aven 620955cc, the
[search owner](settings-search.md), [Windows suggestions](settings-suggestions.md)
and Eidos #38 a05d7fe4. The [transient tests](../../platforms/desktop/settings-view/tests/transient.rs)
reuse the existing synthetic search frames. They cover replacement, blank
and empty results, Back, dismissal, replay, malformed input and reopening.
From platforms/desktop/settings-view with the pinned SDK sibling, run
`cargo test --offline --locked`, `cargo fmt --check`,
`cargo clippy --offline --locked --all-targets -- -D warnings` and
`cargo check --offline --locked --target aarch64-pc-windows-msvc --all-targets`.

The native Mac suggestion binding, opening gesture, focus restoration,
keyboard and pointer handling, composition, accessibility, appearance and
motion remain unverified. No shipping Settings route changes.
