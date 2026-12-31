# Find overlay extent · QUI-653

On 31 December 2026 UTC the QUI-651 Mac guest report identified an
8 × 16 point Find editor at both tested widths. At Aven `4fdcafd1`,
[the page stack](../../platforms/desktop/desktop-view/src/page.rs)
end-aligned a column with no requested width. The [Find row](../../platforms/desktop/find-ui/src/presentation.rs)
caps its width and lets the editor grow into spare space. Sizing that
column to intrinsic content left no spare space.

[Mac PageFindBar](../../platforms/macos/Sources/AvenUI/PageFindBar.swift)
and [Windows PageFindBar](../../platforms/windows/WinUI/PageFindBar.h)
both cap the panel at 360 logical units. In the inactive page host, a
top-aligned row spans the page and places a 360-unit shrinkable panel at
the trailing edge. Closing Find removes the keyed content and leaves
both containers at zero height. This keeps the existing overlay placement
without adopting native window margins or changing the editor.

[Headless coverage](../../platforms/desktop/desktop-view/tests/support/overlays.rs)
uses Eidos #56 `0dd8a6ddb4b2ac8e0b26e39b5eb7a6c92214f79a`.
With synthetic 8 × 16 measurements the Mac Rust build gave a 203-unit
editor at root widths 1200 and 1300 and a 135-unit editor on a 292-unit
page. Both host configurations exercise the same compiled target's Find
styles. The checks also cover page and toolbar stability, command placement,
teardown and rejection of late events. Native measurements, hit testing,
extreme count overflow and narrow WinUI compact layout remain unverified.
