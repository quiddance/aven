# Recent Tabs list · QUI-629

The inactive [list](../../platforms/desktop/desktop-view/src/switcher.rs)
shows the supplied rows in order. Its heading gives the selected position.
Each selectable row displays the title and Space, with a one-based position
in the accessible label. The selected flag follows the supplied zero-based
index. An already selected row can still be picked.

Mount `RecentTabs` once per modifier hold with independently supplied
window and session UUIDs and a synchronous byte sink. Call `apply` with
the expected positive revision and a complete v1 list frame. Use a fresh
session on reopening. Only the [owner](tab-switcher.md) knows tab identities,
admission, order and how to resolve a click. An index identifies one row
only for that window, session and revision, even when labels match.

Frames must be objects of at most 1 MiB, with a nonempty list, valid
selection and nonblank, control-free titles and Space names. The view
does not impose the Mac preference count. A malformed, stale or absent
frame clears the list. A failed revision cannot be replayed. A new
revision retires old controls together. The first click disables all
rows and emits `1|WINDOW|SESSION|revision|pick|index` without a newline.
Drop the view on dismissal or access loss. The owner must still reject
any previously emitted event whose hold or revision has expired.

The [headless tests](../../platforms/desktop/desktop-view/tests/switcher.rs)
exercise selection commands, duplicate rows, batched replacement, replay,
teardown and lists longer than seven rows. In the desktop-view crate run
`cargo run --offline --locked --example switcher_rows_exchange` with one
LF-terminated synthetic JSON line. For this peer alone the line also
supplies both mount identities. Use two rows titled Same in General and
select either index. The peer clicks index 1 twice and returns the sole
event followed by LF.

Sources reviewed 31 December 2026 at Aven `8b2ac3c8` include the
[Mac chooser](../../platforms/macos/Sources/AvenUI/TabSwitcher.swift#L244),
[behavior](../../docs/UI_BEHAVIOR.md#L140) and shared hold design above.
The [Eidos #43 selectable row](https://github.com/quiddance/eidos/blob/7d646505b29ae94ca60f4eb0f5e2cc0eaf40e9ac/crates/eidos/src/navigation.rs)
supplies selection semantics. No Gallery, middle-click, modifier handling,
browser routing or native presentation is included. Visual highlighting
and assistive technology output still require native checks.
