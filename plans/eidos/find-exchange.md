# Two-document Find exchange · QUI-622

Run the [desktop component check](component-check.md). Its
[Swift owner](../../tools/eidos-desktop-check/main.swift) sends actual
regular-window snapshots to a [Rust peer](../../platforms/desktop/desktop-view/examples/find_exchange.rs)
over private pipes. Each side has its own temporary process. An opening
starts with an independently supplied window ID. The owner waits for the
view to accept each frame. The peer returns the exact emitted bytes.
Only a fixed synthetic query, synthetic workspace and simulated renderer
replies are used. The workspace must remain byte-identical.

On 31 December 2026, Aven d24e3d3f plus [QUI-621](find-commands.md) and
Eidos #43 exercised the following for both host policies.

1. Start empty on the first document. Both arrows produce no intent.
   Commit a query containing Japanese, an accented letter and a slash.
   Reject the same event for the wrong document and reject replay.
2. Keep the field and draft across count updates. Next, Shift-Return,
   Return and Previous move the simulated ordinal through 1, 2, 1, 2, 1.
   A partial reply preserves the total of three. An old request cannot
   change the count. Each deferred action dispatches once.
3. Decline refocus during composition. An explicit Find on Mac restarts
   the query. Windows keeps the count. Both retain the presentation and
   request focus on the same field.
4. Hold one more Next intent while changing documents. Remove the old
   editor and reject late input. Reopen with the same query in a new field.
   Reject the old action, old request and a reply for the wrong document.
   Check zero matches and close. Stop and return focus to the second page.
   Reject another Close and any later reply.

This covers the component and transport portions of the
[Find journey](find-journey.md). It does not exercise a live Chromium
document, keyboard routing, native focus delivery, motion or visual parity.
