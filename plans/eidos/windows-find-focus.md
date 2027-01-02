# Windows Find after the focus change · QUI-619

On 31 December 2026 the Mac cross-built the [hidden ARM64 collector](../../tools/eidos-find-probe/visual/windows/README.md)
against [Eidos #43](https://github.com/quiddance/eidos/tree/7d646505b29ae94ca60f4eb0f5e2cc0eaf40e9ac).
Use the [QUI-598 recipe](windows-find-combined.md) with `--eidos 43`
and the same five features. The [builder](../../tools/eidos-find-probe/visual/windows/build.py)
verified native reference inputs against fetched main. Capture.cpp,
the combined lock, packaging and paired verification matched [QUI-607](windows-find-search-sdk.md).

| Input | Revision or SHA-256 |
| --- | --- |
| Fetched main | `f7c1719f5ca0eaa73bad3e78508799debf6a30ec` |
| Aven collector | `ae73d04303a7fb20e52a71711fb08d49d6fc6910` |
| Eidos #43 | `7d646505b29ae94ca60f4eb0f5e2cc0eaf40e9ac` |
| Combined archive | `64f23a235930c0b5a05fbb72d1b453428cc40de0ba8814521176db463addb626` |
| FindCapture.exe | `1aefc9b5960ffec8e9346d330cb0c807527273ece3d998fe67d8d8209cf311fc` |

The isolated Windows 10.0.26300.10251 guest reported en-US, 100% scale,
SDR, normal contrast and motion. Fresh and mounted repeated the two
QUI-607 plans byte for byte. Both cover light and dark, short, long and
empty counts at 360, 240, 249 and 250 DIP. Mounted keeps the editor
across theme changes. A separate `--retained-*` sequence used the
QUI-554 plan at 360 DIP, switching light to dark and back with text in
place, then clearing and restoring the query.

Each setup used two independent captures per side. Strict paired checks
pinned the first native manifest. Each cell gives changed frames / changed
pixels / maximum channel delta. Exact counts require identical pixels in
both pairs and both self-comparisons.

| Setup | First pair | Repeat pair | Native repeat | Shared repeat | Exact |
| --- | --- | --- | --- | --- | --- |
| Fresh | 0 / 0 / 0 | 1 / 1 / 8 | 0 / 0 / 0 | 1 / 1 / 8 | 23/24 |
| Mounted | 14 / 2366 / 219 | 16 / 2369 / 219 | 2 / 2 / 10 | 1 / 1 / 10 | 8/24 |
| Retained | 0 / 0 / 0 | 0 / 0 / 0 | 0 / 0 / 0 | 0 / 0 / 0 | 7/7 |

| Setup | Artifact | SHA-256 |
| --- | --- | --- |
| Fresh | Required plan | `e30f3b28c612e866cbd18b94389b266571338c0266992b7e4fca79b7835ec718` |
| Fresh | First native manifest | `85e8e43440849697fcd8dcdbec1e5824fad58105a7f9566b88dbebc06a4a03bd` |
| Fresh | Paired report | `c61ef8710155b61955d3d7fc719c67a868a7caaa890571ce3b116d3bc4575fd2` |
| Mounted | Required plan | `cb295dde76acb4bf1ebd3c9f44ab27bf26188ea5bbea7765fed5694d0942265c` |
| Mounted | First native manifest | `e02da76719d2bab2fc3966d9cb068603d853e77f5bba2df1f890ea09dcf73653` |
| Mounted | Paired report | `eef4f2098af294c9e4bb3a31bd0e160896bea441f4a9ab2d6b06905f15749137` |
| Retained | Required plan | `d14a7700050bf5d8d3e8498911d1d3c88c9ff3c46fb330a9784d4235710f85e4` |
| Retained | First native manifest | `634ca4ef9072881e92bb40f621e6e2cf5e0e5dcedacf465bb6a10047821e7763` |
| Retained | Paired report | `92088fcc5ce4fd707f0cf5b9cbacca298335cbd2a2042e1b0126cd208879472d` |

**Fresh and mounted exited 1. Retained exited 0.** Fresh matched on the
first pair. The shared repeat changed one pixel at (126, 11) in dark
empty 250 DIP. Mounted still differs on 169 query pixels in each of
14 states. At (49, 24) for short 360 DIP in light and dark, mounted
native painted black and #1a202b. Shared and both fresh sides painted
#1a202b and #f5f7fa. The mounted native repeat also changed one pixel
in each empty 250 DIP state at (126, 11). The shared repeat changed
one pixel at (114, 11) in light long 249 DIP.

Against the hash-verified QUI-607 captures, shared matched 95/96 and
native 92/96. Every difference was one pixel on row 11. The distinct
retained sequence matched QUI-554 on 14/14 shared and 13/14 native
frames. The native difference was one pixel at (199, 11) on restore.
The [query timing investigation](windows-find-ink.md) explains the
different setups. This comparison cannot isolate causes of pixel variation.

All 13 invocations verified the executable, 53 runtime files, font and
license, passed the activation guard, exited zero and retired guest
staging. The host transfer was retired. The collector checks button
identity, availability and bounds, rejects unsolicited shared intents
and verifies retained editor identity and TextChanged counts. It never
invokes a button. Find action delivery, live focus and keyboard behavior
remain unverified here. No baseline was promoted or pixel excluded.
