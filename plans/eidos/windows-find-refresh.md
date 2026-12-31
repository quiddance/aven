# QUI-585 · Windows Find recheck

On 31 December 2026 the Mac cross-built one ARM64 [hidden WinUI collector](../../tools/eidos-find-probe/visual/windows/README.md)
for the native reference and shared candidate. The [builder](../../tools/eidos-find-probe/visual/windows/build.py)
checked all reference product paths against fetched main. The native and
shared controls use the same process recipe and separate invocations.
The only builder change adds the explicit Eidos #30 revision to the
palette-enabled set. One presented factory and one palette marker are
required. The older #22 and #25 checks remain unchanged.

| Input | Revision or SHA-256 |
| --- | --- |
| Main | `f7c1719f5ca0eaa73bad3e78508799debf6a30ec` |
| Collector | `c9466a732c4fabbbf841c7f9444471cde5d3882f` |
| Eidos #30 | `d84dfb3d28c3e7cc82c2e0981520506b98865706` |
| Combined Cargo.lock | `ae8b6fa125ecec187fd9e217a9891ea84f2ed7e700164bf657a1519d2e89a6bd` |
| Combined archive | `7a113454a30b71dbd1a1ebdb08aec799cf460038310ccd55d7972834547948a4` |
| FindCapture.exe | `d9314f3b6aa5eab9fee37d1ef3b0cfb3db63f18169245112dcf5388bd832fb59` |

Follow the linked palette recipe with the #30 pin and `--eidos 30`.
The combined debug build used apple-submit-selection, button-feedback,
windows-accelerator, localized-counts and windows-palette. The guest
display check reported SDR on every active path. The environment was
Windows 10.0.26300.10251, en-US, 100% scale, normal contrast and motion.
Before collecting pixels, the environment stream fixed both 24-state
plans. Each covers light and dark, short, long and empty counts and
widths 360, 240, 249 and 250 DIP. Both plans matched the previous
QUI-548 ink check byte for byte.

The offline paired checks used Python 3.14. The first offline attempt
with Python 3.9 stopped before comparison because it lacks strict zip.
The same captured inputs were used without recollection.

## Results

Both paired commands exited 1. Entries are changed frames / changed pixels /
maximum absolute channel delta. The last column counts states identical
across both pairs and both repeat checks.

| Setup | First pair | Repeat pair | Native repeat | Candidate repeat | Exact |
| --- | --- | --- | --- | --- | --- |
| Fresh | 1 / 1 / 10 | 0 / 0 / 0 | 1 / 1 / 10 | 0 / 0 / 0 | 23/24 |
| Mounted | 14 / 2,369 / 219 | 16 / 2,368 / 219 | 5 / 5 / 10 | 0 / 0 / 0 | 8/24 |

Fresh differed only at (126, 11) in light empty 250. The first native
sample was BGRA `f0ece9ff`. The other three were `f8f4f3ff`.
The mounted native repeats differed at (114, 11) in light short, light
long and dark short at 249 DIP, and (126, 11) in both empty 250 states.
These isolated differences do not explain the larger mounted discrepancy.
Comparing raw frames by role and checkpoint with the retained QUI-548
ink runs (main `8c70288d`, candidate `8cbc4451`, Eidos #25), all 96
candidate frames matched byte for byte. Native matches were 47/48 fresh
and 38/48 mounted. The cause of the native variation remains open.

| Setup | Required plan SHA-256 | First native manifest SHA-256 | Paired report SHA-256 |
| --- | --- | --- | --- |
| Fresh | `e30f3b28c612e866cbd18b94389b266571338c0266992b7e4fca79b7835ec718` | `2759e945a2554d1b22ac19932c0738b2e5c89c9444201111bb52bd5f926a8928` | `7b446233330dc522a22b015d7a57f5e440860d904c1e53efc274a8ba73e36b40` |
| Mounted | `cb295dde76acb4bf1ebd3c9f44ab27bf26188ea5bbea7765fed5694d0942265c` | `5844730f218101263cbde69c22243587ef39e015901512c250f80fa1cb1f48a6` | `fca4dd59b022607d2fe79c35353d5e103d762882c1b2cc5a0f06ceff26dd958c` |

The environment probe and eight hidden capture invocations each checked
53 app-local runtime files plus font, license and executable. Each exited
0, reported PASS and confirmed process and temporary copy retirement.
The host transfer was retired. Raw images and failure reports stay in
private storage. No baseline changed. The environment and synthetic
static controls give no evidence for real popup visibility, keyboard
focus, assistive technology, motion, private windows or high contrast.
