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

## Batched Find events · QUI-846

On 2 January 2027 UTC the peers above also exercise one retained toolbar
and Find field per layout, starting from Aven `42a01c1a` and Eidos #63.
The Rust peer drains two events together without an intervening frame.
The [window owner](../../core/Sources/AvenCoreDesktopBridge/DesktopWindowTransfer.swift)
copies the Find payloads and passes them to the existing
[intent owner](find-intents.md). A committed edit followed by Next uses
the new text. Previous followed by a new edit drops the old step.
Both edits keep the field and controls mounted. Two Close events stop once,
request page focus once and remove the field.

Use one batch per source root and callback turn. Finish collecting deferred
callbacks before draining. The host is responsible for identifying the
originating root, observing changes of document even at the same URL,
and applying effects in order. The synchronous effect callback must report
whether the renderer accepted each search before the next command. A rejected
search forces the next step to start fresh. A stop must succeed and the closed
presentation must remain current before a page focus request can follow.
Sample current admission without pumping events. Deny admission or retire the
field if the document changes during sampling. Recheck the live focus target
at delivery. Never refresh the same field while collecting.
The limit is 64 matching events and 1 MiB of envelope bytes per batch.
On overflow drain the ticket to retire the matching field. A replacement
opening keeps its own authority. The [owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopWindowToolbarTests.swift)
also check lost edits, composition and replacement during dispatch.

These are synthetic exchanges. The [Windows fixture](../../tools/eidos-find-probe/browser/WinBrowser.md)
still takes one event per turn. Native callback timing, real text composition,
focus restoration and renderer replies still need isolated browser checks.
