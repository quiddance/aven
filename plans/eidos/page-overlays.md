# QUI-651 · Page overlays

On 31 December 2026 UTC, reviewed Aven `5583f553`,
[AvenView.swift](../../platforms/macos/Sources/AvenUI/AvenView.swift),
the [page slot contract](page-slot.md) and Eidos `847322c` stack layout.
The Mac shell presents commands over content and Find at the top trailing
edge. The previous synthetic page root allocated separate horizontal space
for each control, reducing page width.

Only the inactive [page root](../../platforms/desktop/desktop-view/src/lib.rs)
now groups the retained native slot, centered command results and top trailing
Find in [one Eidos stack](../../platforms/desktop/desktop-view/src/page.rs)
beside the sidebar below the toolbar. The two columns size to their contents
and collapse on dismissal. Neither adds a full-page input surface. Both host
placements keep the existing toolbar and event routes. Roots without a page
keep their original horizontal layout.

[Headless geometry checks](../../platforms/desktop/desktop-view/tests/support/overlays.rs)
used synthetic leaf measurements on both placements. At 1200 × 800 and
720 × 500 the page measured 956 and 476 units wide respectively. Page and
Back button bounds held through opening both controls, resizing and closing.
The test also checks containment, separation, zero closed layer height,
current control actions and retired event rejection. All 24 desktop tests
passed with default and all features. Scoped rustfmt and Clippy passed.
The disposable Cargo target occupied 184 MiB.

These measurements are test evidence only. Native hit testing, z order,
occlusion, focus, long result lists, smaller viewports, text scaling and
visual parity require separate qualification. No shipping route changed.
