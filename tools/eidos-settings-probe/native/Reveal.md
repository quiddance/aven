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

## Viewport recheck · 1 January 2027

Both launches passed with exit 0 in the hidden macOS 26.6.2 guest
at Aven `f2d4791d0383a1b6bb8be199245d07a8258f64ed` using test-only Eidos
#53 `677b43421431fb3484bc84537938eb72dab2ed70`. Rebuild the Apple
module as above including NativeScrollViewport.swift, which measures
the width reserved outside the clip view. Use the same bounds diagnostic
source as the second #51 run, with all assertions unchanged. No shipping
SDK or browser code changed.

| Artifact | SHA-256 |
| --- | --- |
| RevealHost.swift | `6b604ee940754fadb4c0b1c7906fe118781a13771292114d312ad17ac292ba7c` |
| EidosHost archive | `d2376858dfccba82710914008991243b32063ee819498894bd1d43631d0778cd` |
| Rust archive | `be2cd6145d060203909c543194ab82a8cb701f590465163fe031a872b7fa4b54` |
| Signed probe | `ec712354a75a021e4c44ff130e12473e401192e6d6187fb2098f740ff4527855` |

The same 480 × 300 view and 463 × 300 clip now produced 463 × 16
headings. Startup fit at the origin. Both Tab switcher reveals placed
the clip at y = 280, fully containing the heading at y = 564 through
580. Manual return, replay and stale replacement stayed at zero.
The final Startup reveal returned to zero. Focus, control states,
accessibility properties and teardown passed without preference edits.
Each run used a fresh temporary home with graphics, clipboard and audio
disabled. The guest stage and read-only transfer were removed and the
guest stopped. These results qualify only the synthetic #53 path.
