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

## Paired Mac reference · QUI-849

On 2 January 2027 UTC the [Mac collector](../../tools/eidos-settings-probe/visual/macos/README.md)
ran main `40c5a02f` and candidate `4e3c3e93` with Eidos #63 twice each in
the disposable guest. Both repeats matched their own first run exactly.
All four cross-build pairs differed, with 5,190 changed pixels across
230,400 compared. At 20% and 85% progress the light frames differed by
545 and 1,007 pixels. The dark frames differed by 1,721 and 1,917.
Differences were confined to the badge and shadow region. The report
SHA-256 is `8460e3c3de4dd1ea577f796be1e8c3006336a0b204255a160a55e4a514d112ac`.
Keep the native indicator. Windows needs the Chromium Views reference
in the actual pane. A WinUI reproduction cannot establish that comparison.
