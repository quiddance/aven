# QUI-638 · AppKit Settings heading reveal

[RevealHost.swift](RevealHost.swift) tests the synthetic
[factory](RevealProbe.h) with Eidos #51
`48b8fda22c4e113a6c24d08e711a4e8a2d8cb0c2`. Reviewed 1 January
2027 against [Settings heading delivery](../../../plans/eidos/settings-reveal.md)
and the first two [Startup](../tests/fixtures/startup-v1.jsonl)
and [Tab switcher](../tests/fixtures/switcher-v1.jsonl) snapshots.
The groups use separate synthetic sessions.

Use the [AppKit probe procedure](Switcher.md) with the pinned Apple
sources including NativeScrollReveal.swift, RevealProbe.h and
RevealHost.swift. Launch only as `RevealHost --guest-reveal` inside
the disposable hidden guest. Assign first responder to the synthetic
pane before snapshot delivery. Start with a single empty scroll view.

| ASCII byte | Fixture operation | Expected viewport |
| --- | --- | --- |
| 1 | Mount both groups at revision 1 with a 500-point spacer | Startup at top |
| 2 | Reveal Tab switcher at revision 1 | Entire Tab switcher heading |
| 3 | After manually scrolling to top, repeat consumed request | Still at top |
| 4 | Replace both groups with revision 2 and request old revision 1 | Still at top |
| 5 | Reveal Tab switcher at revision 2 | Entire Tab switcher heading |
| 6 | Reveal Startup at revision 2 | Startup at top |

The probe checks full containment in both clip bounds and actual visible
bounds, exclusion of the opposite heading, heading and cell accessibility
roles on macOS 26, switch states, menu selections and replacement of
stale heading views. The pane must keep focus and emit no preference
edits. Empty data removes the groups. No Settings search UI, production
routing, real preferences, VoiceOver or physical gestures are exercised.

## Rejected at initial layout · 1 January 2027

**Both attempts stopped at snapshot 1 with exit 133.** On macOS 26.6.2
in the hidden guest the initial Startup heading failed full containment.
The second executable added flushed bounds logging without changing
assertions. Its scroll view measured 480 × 300 with zero insets. The
clip bounds and visible document rectangle were (0, 0, 463, 300).
The converted heading bounds were (0, 0, 480, 16). The rightmost
17 points of the heading frame fell outside the viewport. This does
not establish clipped glyphs. Investigate reserved scrollbar width in
the native layout before qualifying reveal. No scroll override or local
compensation was applied. Steps 2–6 and clear remain unverified.

Factory `09e97d3a0d18d50bb9bc7b2ff2638e86a714477c`.

| Artifact | SHA-256 |
| --- | --- |
| EidosHost archive | `8167f842d2a7de85f24a8fa955ce681e2c00232861f6b10d82336820ffb1e0ff` |
| Rust archive | `da0b631479cf721cb521af80f34a8526693d23ee092f78674901387cc1bb9f75` |
| Initial signed probe | `09530e941edc6a07754d4f00156cb0cf36de4c6b07fa57c496816dd53d81218a` |
| Signed bounds diagnostic | `1cd805cc317d28efe7f3f20f2ce7384b8ec61e63987e5c46134d411e9f0589e8` |

Both temporary guest stages and transfers were retired and the guest
stopped. Keep one failed signed diagnostic and log receipts for the
open investigation. Other owned outputs were retired. Free space in
KiB went from 10,657,764 to 8,790,132 on the shared host and from
12,945,024 to 12,910,368 across guest sessions.
