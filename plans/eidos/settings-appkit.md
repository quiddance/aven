# QUI-604 · On-demand Mac Settings editor

[MacSearch](../../platforms/desktop/settings-view/src/header/mac.rs)
is an inactive binding. The Mac host chooses when to open it. It adds no
permanent Settings header and leaves pane filters alone. The Windows
header retains its existing layout and WinUI field. Both use the same
[v1 result decoder, scope and action gate](settings-results.md), keyed
list projection and submission mapping.

## Delivery

- Mount once per explicit request with the expected window and fresh Swift
  session. The first valid frame builds a focused “Find a setting” field
  with identifier SettingsSearch and a contextual Back button only when
  available. The 36-point row and 8-point gap are provisional. A blank
  frame keeps the editor. An empty message has no selectable index.
- Provide a visible key window. Give EidosHost.handleKeyEvent first chance
  at Escape before window shortcuts. AppKit owns the child panel, editor,
  highlight and marked text. A preview does not navigate. Visibility
  reports track the list alone. Closing it leaves the editor and Back.
- Deliver committed edits directly to the scoped Swift owner. Never log
  or serialize query text. A probe may forward a constant marker and the
  revision only. Each edit revokes results and Back before notification.
  More edits or Escape may arrive with the same revision until replacement.
  Process edits in order on the owner loop, discarding obsolete responses.
- Selected Return and row activation send the original index. Bare Return
  sends enter only with selectable rows. Back keeps the revision of the
  button that received the click. Each accepted submission or Back consumes
  its revision and retires this opening before notifying the owner.
  Revalidate the action in Swift before applying navigation and focus.
  Escape retires even with a closed list and leaves focus restoration to
  the host. A rejected frame, explicit dismissal or drop also retires.
  Never reuse a retired mount or forward old input into a new opening.

## Evidence

Reviewed 31 December 2026 using QUI-604, Aven d7d76323, the
[search transfer](settings-search-transfer.md) and Eidos #39
8c2ce745cb25b685e86217a3e2dfe5d936819929 docs/controls.md and
crates/eidos/src/suggestions.rs. [Synthetic tests](../../platforms/desktop/settings-view/tests/mac.rs)
exercise Eidos input dispatch without windows. Run the offline commands
in [settings-results.md](settings-results.md) with this SDK. Actual native
focus, child panel placement, VoiceOver, marked text, motion and visual
parity need separate qualification. No production routing changes.
