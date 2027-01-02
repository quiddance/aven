# Mounted Find foreground diagnostic · QUI-547

On 31 December 2026, replacing the native editor's foreground brush
immediately after applying the palette **did not remove the query color
difference** in the hidden Windows ARM64 fixture.

## Method

[PageFindBar](../../../../platforms/windows/WinUI/PageFindBar.h#L53)
assigns the shared primary brush to the editor.
[SidebarStyle](../../../../platforms/windows/WinUI/SidebarStyle.h#L282-L287)
updates its color in place. In a scratch copy of [Capture.cpp](Capture.cpp#L315-L318)
at Aven `3daecf047021f0ae1f67cde2249df38a90f84773`, the only insertion
immediately after `style.Apply` and before `bar->ApplyTheme` was

```cpp
if (bar && !Fresh())
  editor.Foreground(aven::winui::Brush(style.primary().Color()));
```

The macOS host built this fixture with Eidos #16. Two independent hidden
`--main` runs used the [mounted protocol](README.md#capture), with the
same environment header and runtime inputs as the [original runs](README.md#qualification-on-31-december-2026).
Both completed with the editor unfocused. The original native and candidate
buffers stayed unchanged. Frame metadata matched before direct comparison
of all 316,512 pixels per run. The native headers, assets, original collector
and presentation source matched the original inputs. The executable differs
because of the diagnostic and intervening Rust event handling changes.
The diagnostic used only the native route. It did not rerun the candidate.

| Diagnostic run | Original native | Native repeat | Original candidate | Candidate repeat |
| --- | --- | --- | --- | --- |
| First | 1 / 1 | 1 / 1 | 16 / 2,368 | 15 / 2,367 |
| Repeat | 0 / 0 | 0 / 0 | 15 / 2,367 | 16 / 2,368 |

Cells give changed frames out of 24 and changed pixels. The diagnostic
runs differed from each other only at (126, 11) in light empty 250 DIP,
with a maximum channel delta of 10. Every candidate comparison retained
169 changed query pixels in all short cases and in long cases except
250 DIP, across both themes. Maximum channel delta remained 219.
The other differences were single pixels at (126, 11) in empty 250 DIP
frames. No pixels were excluded.

This result tests one reassignment timing. It does not identify the cause,
establish live popup behavior or change the visual acceptance criteria.
No baseline was promoted.

| Artifact | SHA-256 |
| --- | --- |
| Scratch collector | `72249204122645e09423166f7048848ffec7e215b76e1f9a25495527e5fc6b6b` |
| Diagnostic executable | `da0e14513e365bc0051a567b6b6f952dd08b27123d24d33536e5ea8effdc76cf` |
| First stream | `536be24393b1d5bab39fb8a0e18f8b131cd1d901ba494240ef67ada48820c2e4` |
| Repeat stream | `d0f94d704e49eb7a537076e81c1a2928597bd6927b26f355467671da580c0390` |

## Separate text refresh and timing control

Two additional scratch builds started from the original collector without
the brush reassignment. Each sampled the same mounted short-count 360 DIP
panel twice per theme, with the original state and visibility checks before
and after each bitmap. Both recorded the editor's actual theme, foreground
brush color and pixel (49, 24) within the synthetic query.

After the first capture, one run set the editor text to empty, updated
layout, requested a compositor commit, waited 100 ms on dispatch, verified
the unfocused empty field and restored `alpha` programmatically. The control
kept `alpha` throughout, verified it at the same point and used the same
layout, commit and wait sequence. Both then repeated the collector's
10 ms dispatch delay, count update and two commit requests with 100 ms
waits. This matches the scheduled delays, not measured wall time.

| Actual editor theme | Foreground throughout | First pixel in both runs | After wait only | After clear and restore |
| --- | --- | --- | --- | --- |
| Light | #1a202b | #000000 | #000000 | #1a202b |
| Dark | #f5f7fa | #1a202b | #1a202b | #f5f7fa |

All samples were opaque. In each theme the first and wait-only frames
matched both original native frames exactly and differed from both saved
candidate frames by 169 pixels. After clear and restore the complete frame
matched both candidate frames and differed from both native frames by
169 pixels. The editor reported the requested theme and color even when
the rendered query retained the older color. Waiting through this schedule
alone did not update the rendered text.

These observations apply to two checkpoints in a hidden fixture. They do
not establish a WinUI internal cause or justify rewriting user text. The
original parity failure stands.

| Scratch run | Executable SHA-256 | Stream SHA-256 |
| --- | --- | --- |
| Clear and restore | `c68351964ce77f670788920d0e44838ea95053c6824996d484cd45cbfc64264e` | `858947d5a9f562a6273680ad616dbf1d36e8e4d8bcc64dde78b42dd387d73a4b` |
| Wait only | `3608aeb487c1fbdcdf80cdd480451a32afdc5142d539de43758048644adc2e64` | `75f6c9e9a27d2cc0b3505ba14868c0a768ea2fb792a1dcb3930a5d7ea194c3f6` |
