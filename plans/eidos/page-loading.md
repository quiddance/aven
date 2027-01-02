# Page loading badge · QUI-847

The [shared pane preview](../../platforms/desktop/desktop-view/src/page_loading.rs)
mounts one Eidos ring named “Loading page” for either desktop. Host code
supplies the window background and the visibility and loading state of
one pane. Windows uses its palette when available. A pending navigation
with an old document still visible must supply an unknown estimate.

Bind a fresh, increasing generation on every navigation, including reload.
The page key alone cannot identify a navigation. Sequence observations
within that generation. Older generations or revisions cannot restore a
stale badge. A conflicting page key retires the generation. Hide removes
the node temporarily. Stop, failure or teardown ends the binding. A new
observation after Stop requires a fresh binding.

During loading only a finite fraction strictly between zero and one
displays measured progress. A complete estimate can precede completion,
so it still shows unknown progress. The preview requests movement only
when reduced motion is explicitly off. Changing progress or appearance
retains the same ring. Windows also removes it below the native minimum
of 56 units in either dimension.

## Verification and remaining work

Reviewed Aven main `40c5a02f` on 2 January 2027 UTC against the
[Mac indicator](../../platforms/macos/Sources/AvenUI/PageLoadingIndicator.swift),
[Windows owner](../../platforms/windows/chromium/window.cc) and
[Windows arc](../../platforms/windows/chromium/page_loading_badge.h).
[Headless tests](../../platforms/desktop/desktop-view/tests/support/page_loading.rs)
inspect geometry, native ring properties, motion preferences, palette
changes and retirement on both layouts. Use the [component check](component-check.md).

Eidos #63 leaves the styled container hit-testable. Keep this preview
outside the native page until pointer pass-through and accessibility are
verified together. Exact arc motion and stroke, native percentage speech,
shadow, page opacity, placement beside other controls and layering above
the Windows page need separate native checks. No browser is attached.
