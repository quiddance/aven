# Windows Find query color · QUI-595

**The mounted native reference depends on when the first query is set.**
In a hidden Windows ARM64 fixture the query used the previous color when
set immediately after a palette change. A single dispatcher turn still
showed the old color. Awaiting one compositor commit before setting the
query produced the current color across both repeats. The shared control
already painted the current color. No change to the shared view or Eidos
is indicated by these captures.

All four strict comparisons exited 1. The extra commit is a diagnostic
for the native reference. Preserve the original sequence and failures.
Do not add an application delay, rewrite the query, promote a baseline or
use the extra commit as an acceptance rule.

## Which transition changed

The [mounted collector](../../tools/eidos-find-probe/visual/windows/Capture.cpp#L245-L253)
attaches the empty editor before applying the first palette. In each theme
it sets the palette, writes `alpha` for short counts, keeps it for long
counts and clears it for empty counts. It starts dark **empty**. This
differs from the [retained sequence](../../tools/eidos-find-probe/visual/windows/README.md#retained-query)
which attaches after applying the first palette and keeps the nonempty
query through both changes. Earlier [retained tests](desktop-snapshots.md)
already showed current ink without another query write.

The native [PageFindBar](../../platforms/windows/WinUI/PageFindBar.h#L53)
assigns the shared primary brush and [SidebarStyle](../../platforms/windows/WinUI/SidebarStyle.h#L282-L287)
changes its color in place. The [shared view](../../platforms/desktop/find-ui/src/presentation.rs#L84-L122)
selects primary text color from the active scheme in ordinary contrast.
[Eidos #30](https://github.com/quiddance/eidos/blob/d84dfb3d28c3e7cc82c2e0981520506b98865706/backends/windows/appearance.h#L181-L187)
assigns a brush when foreground changes. Both paths reported the expected
opaque brush after capture in every short 360 DIP frame. In the stock and
single-turn runs the native painted pixel at (49, 24) was black in light
and #1a202b in dark. With the commit or timer, both sides painted #1a202b
and #f5f7fa respectively. The same readings held at width 250 and at
(38, 24) for compact widths 240 and 249.

The earlier [brush experiment](../../tools/eidos-find-probe/visual/windows/brush-diagnostic.md)
found that immediately replacing the brush or waiting after the initial
text write did not correct the native ink. Here the extra wait precedes
the write. A commit and an elapsed delay both worked, so the test cannot
distinguish compositor work from other activity during that interval.
It cannot establish a minimum time, the internal WinUI cause or how a
visible browser popup responds to real system changes.

## Results · 31 December 2026

Each cell gives changed frames / changed pixels / maximum channel delta.
Each comparison covers 24 panels and 316,512 pixels. Exact counts states
identical in both pairs and both self-comparisons.

| Before the first query per theme | First pair | Repeat pair | Native repeat | Shared repeat | Exact |
| --- | --- | --- | --- | --- | --- |
| Original | 15 / 2370 / 219 | 15 / 2367 / 219 | 0 / 0 / 0 | 3 / 3 / 10 | 9/24 |
| One dispatcher turn | 16 / 2368 / 219 | 14 / 2368 / 219 | 4 / 4 / 10 | 0 / 0 / 0 | 8/24 |
| 100 ms requested | 0 / 0 / 0 | 3 / 3 / 10 | 3 / 3 / 10 | 0 / 0 / 0 | 21/24 |
| One commit | 2 / 2 / 10 | 3 / 3 / 10 | 1 / 1 / 8 | 0 / 0 / 0 | 21/24 |

The stock and dispatcher pairs each reproduced 169 changed query pixels
in all eight short and six long frames. The two 250 DIP long cases did
not show this difference. With the commit, the remaining differences
were single pixels at (126, 11) in both empty 250 cases and (105, 11) in
dark long 240. The timer group instead had its third change at (114, 11)
in dark short 249. Every pixel was included.

Comparing the commit group directly with the original group, native
changed 2,367 and 2,368 pixels on first and repeat. Shared changed three
and zero. Against [QUI-585](windows-find-refresh.md) the stock native
changed four and one pixels, shared three and zero. All differences in
that last comparison had maximum channel delta at most 10.

Elapsed microseconds between steady-clock readings on the UI thread
before suspension and after resumption, light / dark. These include
scheduling. The timer is a requested delay only.

| Wait | Native | Native repeat | Shared | Shared repeat |
| --- | --- | --- | --- | --- |
| Dispatcher | 13 / 106 | 25 / 65 | 18 / 119 | 19 / 40 |
| Commit | 11783 / 9942 | 11800 / 7602 | 12446 / 10010 | 8684 / 7437 |

## Reproduction and provenance

Use the [existing build and capture procedure](../../tools/eidos-find-probe/visual/windows/README.md)
and the same five features as QUI-585. The Mac host verified clean Eidos
#30 `d84dfb3d28c3e7cc82c2e0981520506b98865706`, Aven
`75adc8e82362fcbfb5f811dadd77b1209db8cce3` and fetched main
`f7c1719f5ca0eaa73bad3e78508799debf6a30ec`. The builder verified all
reference paths against main. Set `CARGO_INCREMENTAL=0` and
`CARGO_PROFILE_DEV_DEBUG=0` for the locked offline Windows ARM64 build.
The control uses the unmodified builder. Keep its archive and backend
object identical for all variants.

From the repository root use the [source generator](../../tools/eidos-find-probe/visual/windows/ink_variant.py)
for each of `turn`, `delay` and `commit` in a new private scratch directory.

```sh
python3 -B tools/eidos-find-probe/visual/windows/ink_variant.py turn .local/visual-turn
```

The generator was added after capture. Its output reproduced all three
scratch source hashes exactly. It rejects changed source and existing
output directories. In a separate driver reuse the builder's environment,
`verify(args)` before and after linking, includes, defines, client compile
and console link. Use the generated Capture.cpp and a fresh client object
and executable in the variant directory. Never replace the stock source.
Only the first write per theme is delayed. The variants add no query
writes or explicit layout passes. They require a hidden window and an
empty, unfocused editor on resumption. All post-write checks remain.

In the isolated Windows guest the SDR check passed. Each executable ran
`--environment` before the four independent mounted captures, with two
`--main` and two `--candidate` invocations. Windows 10.0.26300.10251,
en-US, 100%, normal contrast and motion. Every required plan matched
QUI-585 byte for byte. One delay staging attempt stopped on a host
directory assertion before execution. Its transfer was retired and
restaged at the correct path. All 20 invocations verified runtime files,
returned zero and retired their guest copies. All transfers were retired.

Package the unchanged streams with Python 3.14, the original revisions
and the corresponding executable digest. Keep distinct run IDs and
directories for each variant. The frame clock describes the unchanged
post-write capture steps. Only run identity and executable digest
distinguish the extra pre-write timing. Run `desktop_snapshots.py paired`
independently per group with the recorded native manifest pin. These
timing controls must stay outside baseline proposals.

| Fixed input | SHA-256 |
| --- | --- |
| Required mounted plan | `cb295dde76acb4bf1ebd3c9f44ab27bf26188ea5bbea7765fed5694d0942265c` |
| Combined archive | `23aedb34b5fedd6f612846b4e1f91ce41973f1e4643b06316d21d97709ebb017` |
| Backend object | `44a8bd6dc44d1ec4a37e3f6f7d1b5bfcf762b9022eee7a50d57744fc1f58aeee` |

| Group | Artifact | SHA-256 |
| --- | --- | --- |
| Control | Capture.cpp | `0a544e657a935623b89f0badffc7a6ebee1c6c08e033d73fcd6ee906b8e432b9` |
| Control | FindCapture.exe | `00250682aba1b4cf818cd63834b7a88ff3329ada8cb76ce9e0077a336df64a60` |
| Control | First native manifest | `c56674bc237d4b6cb31c3ab41644286fd758103bb28b628c11246e4a07ac733e` |
| Control | Paired report | `b1c59518ca830fd21fa89e6111a240a4316e2edc4d9b4238b037733ee2d73f45` |
| Turn | Capture.cpp | `0a49246b3e90be1d99b82a35e5a9f06f73b9065c771600e0a33bae520ce5abcb` |
| Turn | FindCapture.exe | `7647ac1e3f798c40c47324241e8204c764567d6558fd3e6ed22b42739d0418d9` |
| Turn | First native manifest | `794d8e6492e58d36f9cd90aa26ec1a1a8af841d713b90d4ed2578d0cfd8d6b76` |
| Turn | Paired report | `66ed1f70b668a89aa9f210f9eaa8040e1d0f796bc8bb77ea3c7681f3ad695843` |
| Delay | Capture.cpp | `a424e6203ef7b238328de104d2c6f233e3b8cbcf58cdc882f3a4201738294700` |
| Delay | FindCapture.exe | `e7d4b3227da6bea7b5eea87d46ea54cccf851593f493674a16e3cb270c754739` |
| Delay | First native manifest | `8ace59c272a6f400998fb9b68a666ee89816607fe00af9fbb99de431720f378d` |
| Delay | Paired report | `758761441dc4cd0f8e73059c700ec6c73d578e3931a877e148b2f82a17b9e424` |
| Commit | Capture.cpp | `6faef98602926ce91912aae3a95e3bf04e46d81e6076a14a351a67a037b4d1a0` |
| Commit | FindCapture.exe | `71527fe785c1b3ab07ee63410cecd9997f14a8aeace9944ccdf4d8c31588c4b7` |
| Commit | First native manifest | `794e3366e2a4e8d4f7c57ff5bf991b0e6433b47ec9d9c16e2a47b8e55d3fe36f` |
| Commit | Paired report | `8ef30c7f9f7a71ca51762e7fefdcf65bd946189ba3719759b0a6b6afabd35373` |
