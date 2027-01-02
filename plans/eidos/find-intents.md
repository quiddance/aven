# Scoped Find intents · QUI-558

[DesktopFindIntents](../../core/Sources/AvenCoreDesktopBridge/DesktopFindIntents.swift)
is an inactive Swift consumer for the scoped pilot wire format. Neither
browser calls it. It adds no C exports or logging. Keep query text and
payloads out of logs, diagnostics and persistence.

## Delivery contract

1. Keep one adapter on the owning loop per window. Give each root an
   opaque identity and each document a lifetime ID, even on same-URL reload.
   Retire before replacement, navigation, hiding or teardown. Apply the stop
   to the old document if still live. Leave the destination inactive on
   failed binding. After a complete snapshot seeded with the window's
   retained query succeeds, bind with a strictly increasing positive
   generation and positive revision. Never recycle a generation.
2. Copy bytes before the batch expires. Capture the source root at emission.
   Pass the currently selected document and the last accepted frame’s button
   availability on delivery. Ignore disabled Previous, Next and Close actions
   before applying any revision change. Consume effects in order
   under the [session contract](find-session.md), including rejection of
   renderer requests and matching replies by request identity. Enabled Close remains
   valid across edits, with page focus subject to a final native ownership check.
3. Ingest all edits and failures before dispatching deferred navigation.
   Each accepted arrow or submit gets a separate single-use ticket.
   Recheck eligibility including composition, visibility, shortcuts and
   button state. Only Shift reverses submit. Browser shortcuts outside this
   path must independently check the block and any pending edits.
4. An undelivered edit or admitted navigation ahead of the applied revision stops the
   stale search and clears the session query. This deliberately fails closed
   without writing into the mounted editor. Discard late edits at that same
   revision. Recover with a strictly newer committed edit or a successful
   authoritative replacement. At UInt64.max a repeated failure invalidates
   even a previously applied revision. Rebind under a newer generation.
   A completely silent loss without a later tag remains undetectable.

## Evidence and limits

Reviewed Aven at `16901056` on 31 December 2026. The
[Rust emitter](../../tools/eidos-find-probe/src/lib.rs#L116-L183),
[synthetic ABI examples](../../tools/eidos-find-probe/src/generation_tests.rs#L223-L338)
and [pilot contract](../../tools/eidos-find-probe/README.md#delayed-host-actions--qui-511)
supply the positive 64-bit tags, payload shapes and recovery semantics.
The [Eidos embedding limit](https://github.com/quiddance/eidos/blob/71ee9d56a4edcd00efeef97f460e1d7d46510f74/crates/eidos/src/embedding.rs#L3-L26)
bounds each message at 1 MiB. [Mac](../../platforms/macos/Sources/AvenUI/PageFindBar.swift#L22)
and [Windows](../../platforms/windows/WinUI/PageFindBar.h#L97-L103)
use Shift for reverse navigation.

Run `swift test --filter DesktopFindIntentsTests` with the pinned Custos
dependency. [Focused tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopFindIntentsTests.swift)
consume synthetic wire examples only. Native draining, focus, command eligibility,
delivery ordering, renderer tokens and browser journeys still require the
[activation checks](../eidos-desktop.md#implementation-and-activation).
