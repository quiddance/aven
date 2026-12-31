# Windows Find with the search SDK · QUI-607

On 31 December 2026 the Mac cross-built the [Windows ARM64 collector](../../tools/eidos-find-probe/visual/windows/README.md)
against Eidos #39. All native reference inputs checked by the
[builder](../../tools/eidos-find-probe/visual/windows/build.py) matched
fetched main. Use the [QUI-598 recipe](windows-find-combined.md) with
`--eidos 39` and the same five features. The new Mac count option was
off. The Eidos Windows backend matched #38. The capture source, combined
lock, packager and paired checker were unchanged.

| Input | Revision or SHA-256 |
| --- | --- |
| Fetched main | `f7c1719f5ca0eaa73bad3e78508799debf6a30ec` |
| Aven collector | `55bb3fcb196d2f6f723f2474e6659bc3025cde71` |
| Eidos #39 | `8c2ce745cb25b685e86217a3e2dfe5d936819929` |
| Capture.cpp | `0a544e657a935623b89f0badffc7a6ebee1c6c08e033d73fcd6ee906b8e432b9` |
| Combined Cargo.lock | `ae8b6fa125ecec187fd9e217a9891ea84f2ed7e700164bf657a1519d2e89a6bd` |
| Combined archive | `bbea463c109d9a3d88e45761fddc1305c2968f64871a8e6b09ef6908bfbc4062` |
| FindCapture.exe | `07bb13e08b3472aa515f200427392ea641eece8cb7bb1d64dc38c28f4e4194e9` |

The isolated guest reported Windows 10.0.26300.10251, en-US, 100% scale,
SDR, normal contrast and motion. Both required plans matched QUI-598
byte for byte before capture. Each covers 24 states in light and dark
with short, long and empty counts at widths 360, 240, 249 and 250 DIP.
Mounted keeps the editor across theme changes using `--main` and
`--candidate`. The separate `--retained-*` sequence was outside this
comparison. Each setup used two independent runs per implementation
and the first native manifest digest for strict paired verification.

## Results

Each cell shows changed frames / changed pixels / maximum channel delta.
Exact counts only states identical across both pairs and both self-comparisons.

| Setup | First pair | Repeat pair | Native repeat | Shared repeat | Exact |
| --- | --- | --- | --- | --- | --- |
| Fresh | 2 / 2 / 8 | 1 / 1 / 8 | 2 / 2 / 8 | 1 / 1 / 8 | 21/24 |
| Mounted | 15 / 2367 / 219 | 15 / 2367 / 219 | 0 / 0 / 0 | 0 / 0 / 0 | 9/24 |

**Both paired checks exited 1.** Fresh native varied at (105, 11) in
dark short and long 240 DIP. Shared varied at (126, 11) in dark empty
250 DIP. Mounted differed at (126, 11) in light empty 250 DIP and on
169 query pixels in each of 14 other states. At (49, 24) in short 360 DIP
frames, mounted native painted black in light and #1a202b in dark.
Shared and both fresh sides painted #1a202b and #f5f7fa respectively.
See the separate [timing investigation](windows-find-ink.md).

Against QUI-598, all 96 shared frames matched their corresponding
SHA-256-verified captures byte for byte, including the varying fresh repeat.
Native matched 46/48 fresh and 45/48 mounted. Each remaining native
difference was one pixel on row 11. This comparison cannot attribute
variability to the SDK or establish live browser, input or high-contrast parity.

| Setup | Artifact | SHA-256 |
| --- | --- | --- |
| Fresh | Required plan | `e30f3b28c612e866cbd18b94389b266571338c0266992b7e4fca79b7835ec718` |
| Fresh | First native manifest | `d33229f5ea17940f9e83742c1a33270f55ea98789795d5eaf42ced6cfabeb8f1` |
| Fresh | Paired report | `a6b37fb4090ca577a13b74b75bb0f1e228c6accd1d811b5c50994017bf8f2245` |
| Mounted | Required plan | `cb295dde76acb4bf1ebd3c9f44ab27bf26188ea5bbea7765fed5694d0942265c` |
| Mounted | First native manifest | `b68ce24d999830998351cc5e7b8ebb7863f5b6126ae6f12b86b7a9a5e947d99d` |
| Mounted | Paired report | `caea9949f7bb12e06b1c439502b71a2e0e3c486469c12b9195cf1e7a6164e669` |

The environment check and all eight hidden captures verified the executable,
53 app-local runtime files, font and license, exited zero and retired
their temporary guest copies. The host transfer was retired. No pixels
were excluded and no baseline was promoted.
