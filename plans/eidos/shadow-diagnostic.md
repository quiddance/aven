# QUI-548 · Populated Find shadow diagnostic

On 31 December 2026 we rechecked the synthetic [populated shadow control](../../tools/eidos-find-probe/visual/macos/README.md#populated-shadow-control)
at Aven base `3daecf04` using the two scratch executables identified there.
The source for the region bounds and panel geometry was Aven `e9489919`,
including that control's observations, PageFindBar.swift and FindCapture.swift.
This analysis addresses the 20 fresh 1× states only. It makes no claim
about retained-editor runs, live display output or a newer framework.

Run from the Aven root with the original local evidence directory containing
`ref1` and `cand1` (the `rerun` directory of `pairs-651e2095d45e6f0f`).

```sh
python3 -B tools/desktop_shadow_diagnostic.py "$RERUN"
python3 -B -m unittest tools.tests.test_desktop_shadow_diagnostic
```

The standard paired comparison does not track signed pixel transitions
between two different diagnostic journeys. This read-only command pins
the four original manifest digests, checks all 80 raw files using the
snapshot reader and compares ordered frame context including dimensions
after excluding only journey and digest. A changed input is an error.
The four RGBA values are reference and candidate with the original shadow,
then reference and candidate without it. The sign is reference minus
candidate. RGB differences agreed in sign and magnitude within each
pixel and paired alpha matched. No registration or resampling was used.

Original differences totaled 10,678. Removing the shadow from both
captures eliminated 9,198 and introduced 104, leaving 1,584. In the
full-height Next–Close strip [W−45, W−36), all 1,390 differing positions
were opaque white against #fefefe and returned to white on both sides.
The largest absolute channel difference across both pairs was two.

| Original magnitude two by rectangle | Same signed two | Became one | Became zero |
| --- | ---: | ---: | ---: |
| Magnifier | 0 | 22 | 18 |
| Query | 46 | 50 | 6 |
| Count | 50 | 20 | 0 |
| Outside those rectangles | 0 | 0 | 6 |
| Total (218) | 96 | 92 | 30 |

The half-open rectangles are the ones documented for the prior control.
They describe locations, not ownership by an individual view. Identical
capture geometry cannot establish identical internal control layout.
The gap depends on the shadow in this experiment. The remaining text
differences could arise before or during color conversion. These modified
panels are diagnostic evidence only and leave the original failures open.
