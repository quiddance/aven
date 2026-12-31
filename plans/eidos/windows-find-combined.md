# Windows Find with the combined Eidos SDK · QUI-598

On 31 December 2026 the Mac cross-built the [hidden Windows collector](../../tools/eidos-find-probe/visual/windows/README.md)
for ARM64. The [builder](../../tools/eidos-find-probe/visual/windows/build.py)
adds `--eidos 38` alongside the earlier pins. The selected archive must
export exactly one presented Find factory and one Windows palette marker.
All native reference paths matched fetched main. The Find capture source,
packager, Find component and combined manifest and lock matched [QUI-585](windows-find-refresh.md).

| Input | Revision or SHA-256 |
| --- | --- |
| Fetched main | `f7c1719f5ca0eaa73bad3e78508799debf6a30ec` |
| Aven collector | `77aa1f24a128b2f12ea6f0553b2459983fbec758` |
| Eidos #38 | `a05d7fe4ac248bbb7b75df258b34cb55c494c232` |
| Capture.cpp | `0a544e657a935623b89f0badffc7a6ebee1c6c08e033d73fcd6ee906b8e432b9` |
| Combined Cargo.lock | `ae8b6fa125ecec187fd9e217a9891ea84f2ed7e700164bf657a1519d2e89a6bd` |
| Combined archive | `b03f06936962a0ebb141dd7cd210c764da49f276b511e8b0b37e7e16b7b4a72a` |
| FindCapture.exe | `f03c864861b67ed78c711a88c8c5c48033cdd7c6bc73b938e37f7c1bd0da469a` |

Use the linked Windows build recipe with the #38 pin and the existing
`apple-submit-selection`, `button-feedback`, `windows-accelerator`,
`localized-counts` and `windows-palette` features. The offline locked
debug build used `CARGO_INCREMENTAL=0` and `CARGO_PROFILE_DEV_DEBUG=0`.
Use only the ordinary fresh and mounted sequences. The separate [query
timing experiments](windows-find-ink.md) were excluded.

The isolated guest reported Windows 10.0.26300.10251, SDR, en-US,
100% scale, normal contrast and motion. Both plans matched QUI-585 byte
for byte before the first image capture. Each covers light and dark,
short, long and empty counts and widths 360, 240, 249 and 250 DIP.
Each comparison includes 316,512 pixels. The Python 3.14 paired checks
use each setup's independent first native manifest digest and two repeats,
one per implementation.

## Results

Entries show changed frames / changed pixels / maximum absolute channel
delta. Exact counts states identical across both pairs and both repeats.

| Setup | First pair | Repeat pair | Native repeat | Shared repeat | Exact |
| --- | --- | --- | --- | --- | --- |
| Fresh | 0 / 0 / 0 | 1 / 1 / 8 | 0 / 0 / 0 | 1 / 1 / 8 | 23/24 |
| Mounted | 16 / 2368 / 219 | 15 / 2367 / 219 | 1 / 1 / 10 | 0 / 0 / 0 | 8/24 |

**Both paired commands exited 1.** Fresh differed at (126, 11) in dark
empty 250 DIP. The shared repeat was BGRA `3a332fff`. The other three
samples were `322b27ff`. Mounted differed at that coordinate in both
empty 250 DIP themes in the first pair and in dark in the repeat pair.
The native repeat varied only in light at that coordinate.

Both mounted pairs also differed on 169 query pixels in each of 14
states. At (49, 24) in short 360 DIP frames, native painted black in
light and #1a202b in dark. Shared painted #1a202b and #f5f7fa. Both
fresh sides painted those current colors. All 16 post-capture foreground
brush observations reported the current color, including mounted native.

Comparing the SHA-256-verified frames directly by group, role and run
against QUI-585 with Eidos #30, 95 of 96 shared frames were byte-identical.
All 48 mounted shared frames matched. Only the dark empty 250 DIP fresh
repeat differed, by the same pixel as above. Native matched 47/48 fresh
and 42/48 mounted. Each remaining native difference affected one pixel
on row 11. These runs cannot attribute individual pixel changes to the
SDK or establish visible browser behavior, interaction or high contrast.

| Setup | Artifact | SHA-256 |
| --- | --- | --- |
| Fresh | Required plan | `e30f3b28c612e866cbd18b94389b266571338c0266992b7e4fca79b7835ec718` |
| Fresh | First native manifest | `0aa0f009de7ba9c53ad8245a33bb691710e9508a88ff2ee85b677c6019e96a31` |
| Fresh | Paired report | `80eb64d57e23ad6b09546a3a1e72c373d9777ad50c3cf803a61e69f68619c01c` |
| Mounted | Required plan | `cb295dde76acb4bf1ebd3c9f44ab27bf26188ea5bbea7765fed5694d0942265c` |
| Mounted | First native manifest | `a29ecd410722e10732b923552a3095d5db11c8cc47538cfe878751f15eb46116` |
| Mounted | Paired report | `85d647169600c4c56d6e9480d290132c02445e549072b6cc9fde1f85b483e6bb` |

The environment probe and all eight hidden captures checked the executable,
53 runtime files, font and license. All nine exited zero, reported PASS
and retired their temporary copies. The host transfer was retired. The
paired results remain failures. No pixels were excluded or baselines
promoted.
