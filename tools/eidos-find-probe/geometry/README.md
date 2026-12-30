# Compare native Find rows · QUI-509

The [reference](FindReference.swift) mounts the unchanged SwiftUI
[PageFindBar](../../../platforms/macos/Sources/AvenUI/PageFindBar.swift)
with AvenKit, a disposable store without an engine, a private pasteboard
and the same synthetic page as [PageFindBarTests](../../../platforms/macos/Tests/AvenUITests/PageFindBarTests.swift).
The [candidate](FindCandidate.swift) mounts the Rust presentation in AppKit.
It supplies an opaque backing for measurement. Neither executable starts
the browser. A successful collection can still reveal a parity failure.

## Build on Apple silicon

Start from a clean Aven worktree with the [probe inputs](../README.md) and
a clean sibling Custos checkout at `b0ffc57d7b1a659e912b1fc13515b89aa83adf62`.
Use the Mac host, the normal build lock, an isolated output slot and the Xcode
toolchain. Leave optional Folio, module and Tessera inputs unset. Build the
[AppKit host and Rust archive](../native/README.md) first. From the Aven root
with cached dependencies, run the following in zsh.

```zsh
set -e
src=tools/eidos-find-probe/geometry
out="$PWD/.local/reference"
host="$PWD/.local/mac-native"
lib="$PWD/.local/find-target/aarch64-apple-darwin/debug/libaven_find_probe.a"
mkdir -p "$out"
test "$(git -C ../custos rev-parse HEAD)" = b0ffc57d7b1a659e912b1fc13515b89aa83adf62
test -z "$(git -C ../custos status --porcelain)"
cargo build --locked --offline --release -j 4 --target-dir "$out/cargo" --manifest-path ../custos/Cargo.toml
swift build --scratch-path "$out/swift" --disable-automatic-resolution -j 6 --target AvenUI
xcrun swiftc -parse-as-library -Onone -target arm64-apple-macosx13.0 \
  -module-cache-path "$out/cache" -I "$host" "$src/FindCandidate.swift" "$src/FindInk.swift" \
  "$host/libEidosHost.a" "$lib" -framework AppKit -framework CoreText -o "$out/FindCandidate"
```

Link the reference against the same SwiftPM debug objects. The debug build
description supplies Clang's module map arguments.

```sh
python3 -B - <<'PY'
import json, shutil, subprocess
from pathlib import Path

out = Path(".local/reference").resolve()
debug = (out / "swift/debug").resolve()
commands = json.loads((debug / "description.json").read_text())["swiftCommands"]
flags = next(c for c in commands.values() if c["moduleName"] == "AvenUI")["otherArguments"]
maps = [x for i, flag in enumerate(flags) if flag == "-Xcc" for x in flags[i:i + 2]]
modules = ["AvenCore", "AvenWebKit", "AvenBridge", "CustosMac", "AvenKit", "AvenUI"]
objects = [p for name in modules for p in sorted((debug / (name + ".build")).glob("*.o"))]
src = Path("tools/eidos-find-probe/geometry")
exe = out / "FindReference"
subprocess.run([
    "xcrun", "swiftc", "-target", "arm64-apple-macosx14.0", "-Onone", "-swift-version", "5",
    "-package-name", "aven", "-parse-as-library", "-I", debug / "Modules",
    "-module-cache-path", debug / "ModuleCache", *maps, src / "FindReference.swift", src / "FindInk.swift",
    "platforms/macos/Tests/AvenUITests/QuickViewTestPage.swift", *objects,
    out / "cargo/release/libcustos.a", "-liconv", "-lsqlite3", "-o", exe,
], check=True)
shutil.copytree(debug / "Aven_AvenKit.bundle", out / "Aven_AvenKit.bundle")
subprocess.run(["codesign", "--force", "--sign", "-", "--timestamp=none", exe], check=True)
PY
```

Use a fresh stage for the bundle copy. Check both signatures and input
digests after transfer. Run only in the [hidden Mac guest](../../../docs/CHROMIUM_UPDATES.md#run-smoke-tests-off-your-desktop)
with isolated home, preferences and temporary paths. Both collectors
activate a window. Stage the reference with its bundle and the candidate
with [AvenIcons.ttf](../../../assets/icons/AvenIcons.ttf) and its
[license](../../../assets/icons/LICENSE). Use the same unlocked session.

```sh
./FindCandidate --guest-candidate > candidate.json
./FindReference --guest-reference > reference.json
```

Compare the two JSON arrays by width at identical scale and appearance.
Rectangles use logical points from the top left of the panel. Distinguish
native frames, editor bounds, selection and caret from approximate ink
bounds. [Sampling](FindInk.swift) uses the red channel against the background
in fixed regions of the light fixture. Empty regions or edge contact require
inspection. Ink bounds cannot establish pixel or accessibility equality.
Keep all captures local and retire guest copies after process exit.

## Measurements on 31 December 2026

Aven base `63dd208c`, unchanged reference UI from main `a3cfd503`,
Eidos #8 `c755ce75`. At 1× in the Mac guest with the same Unicode query
and a count of `1 of 2`, both editors selected all six UTF-16 units.
The reference link warned that the Custos SQLite object targeted macOS
26.5 above the declared minimum of 14. Qualification here is limited to
the newer guest.

| Width | Editor x, reference / candidate | Editor width | Caret x | Magnifier ink x | Count ink x |
| --- | --- | --- | --- | --- | --- |
| 360 | 35 / 41 | 173 / 161 | 37 / 43 | 13 / 15 | 216 / 214 |
| 276 | 35 / 41 | 89 / 77 | 37 / 43 | 13 / 15 | 132 / 130 |

The query ink shifted six points to the right. The arrow ink boxes matched.
Close ink began one point higher and measured one point taller.
No region touched the sampling boundary. The extra native text padding
was referred to Eidos under QUI-547. These discrepancies block parity.

### Windows ARM64

A temporary diagnostic constructed the original [WinUI Find bar](../../../platforms/windows/WinUI/PageFindBar.h)
and SidebarStyle with synthetic search callbacks. A test-only C++ member
pointer accessed Aven's own panel. The diagnostic kept the popup closed.
It compared the detached panel with a hidden, mounted Eidos row. The
reference TextBox lacked the template child present in the candidate.
This limits the comparison to a layout diagnostic. Check the actual popup
before drawing conclusions about clipping or hit targets.

The first run failed during shutdown and included stale layout results.
The second separated query, layout and disposal across dispatcher turns,
verified the query, count and visibility at each step and exited cleanly.
Both sides trimmed the long count at all five widths. The reference panel
measured 48 DIP high and the isolated row 46. Each cell below gives the
reference and candidate in DIP. The short count was `1 of 2` and the long
one was `123456789 of 987654321`.

| Width | Empty editor width | Short editor width | Long editor width | Close right edge with long count |
| --- | --- | --- | --- | --- |
| 144 | 24 / 28 | 24 / 24 | 24 / 24 | 150 / 178 |
| 240 | 118 / 124 | 81 / 83 | 81 / 80 | 233 / 234 |
| 249 | 127 / 133 | 90 / 92 | 90 / 89 | 242 / 243 |
| 250 | 91 / 102 | 54 / 56 | 24 / 24 | 237 / 265 |
| 360 | 201 / 212 | 164 / 166 | 110 / 107 | 347 / 348 |

At 144 DIP the reference also exceeded the panel with a populated query.
At 250 DIP with a long count the candidate extended beyond the right edge
while the reference stayed inside. Preserve these as separate observations.
Neither platform has passed browser interaction, motion or rendering parity.

## Recheck with Eidos #10 · QUI-547

On 31 December 2026 the same reference executable and unchanged collectors
ran with Aven base `854d1e12` and [Eidos #10](https://github.com/quiddance/eidos/pull/10)
at `2e526b76`. Eidos supplied opt-in single-line label measurement without
native cell padding in [#9](https://github.com/quiddance/eidos/pull/9) and
logical content bounds for plain fields in #10. Both settings apply only
to the presented Mac variant.

In the 1× guest the reference values repeated exactly. The candidate matched
the field and editor bounds, caret, selection and measured ink bounds for
the query, magnifier and all three buttons at both widths. The count's ink
bounds matched horizontally but began at y = 16 instead of 15 at both widths.
The single background sample at width 276 differed slightly. No region
touched the sampling boundary. The existing presentation and accessibility
checks passed including the spoken-only label change and reset.

The Windows experiment kept the native half-DIP panel border outside the
shared grid. At 1× the host measured a 46-DIP inner height and a 48-DIP
outer height. It passed the outer width on each refresh and resized the
Eidos viewport to the measured inner size. Explicit column placement
preserved the gap for the collapsed count. The two hidden runs repeated
all 15 pairs. The original presentation check also passed.

- Empty editor and button frames matched across the five widths. With
  a count, buttons matched at 240, 249, 250 and 360 DIP. At 250 with
  a long count, Close ended at 237 DIP in both panels.
- Short counts left the editor 14 DIP narrower at the four larger widths.
  A long count left it 17 DIP narrower at 240 and 249, and 19 DIP narrower
  at 360. At 144 the candidate also trimmed the short count. The Close
  edge was 147 versus 150 DIP in the detached reference with either count.
- The reference still lacked the attached editor template. These results
  identify layout differences. A live popup, focus, clipping, scale changes
  and high contrast remain unverified.

## Recheck with Eidos #11 · QUI-547

On 31 December 2026 [Eidos #11](https://github.com/quiddance/eidos/pull/11)
at `fd72852c` preserved the native baseline of single-line Mac labels.
Both reference widths repeated in the hidden guest. The count now began
at y = 15 and every measured ink rectangle, field, caret and selection
matched. The 276-point background red sample was 1 versus approximately
0.9969 in SwiftUI. The candidate uses an opaque backing. These measurements
do not establish a match for translucent materials, other scales or motion.
Native presentation and accessibility checks passed.

Following the Eidos team's guidance, the [Windows row](../src/presentation.rs)
now requests maximum content size for both the magnifier and count columns,
leaving the flexible column for the query. The unchanged native presentation
check and all 18 Rust tests passed on Windows ARM64. Two independent runs of
the hidden comparison returned identical data for the 15 pairs.

- The editor, count and three button frames matched in all ten empty and
  short-count pairs. Trimming agreed in all 15. The magnifier's native
  container stretches vertically while the candidate centers the icon.
  Compare the rendered glyph separately.
- With a long count, the candidate assigned 40 or 96 DIP to the text.
  The measured glyph runs occupied about 36.3 or 90.7 DIP. At 240 and
  249 DIP the editor was 3 DIP narrower than the reference, and at 360
  it was 5 DIP narrower. At 144 and 250 the buttons ended 3 DIP farther
  right. At 250 the count also started 2 DIP earlier.
- Referred the constrained text measurement to Eidos. Preserve the
  existing count caps. The detached reference and live-popup limitations
  above still apply.

## Constrained count measurement · QUI-547

On 31 December 2026 the same Aven code from `63ae8aa2` used
[Eidos #12](https://github.com/quiddance/eidos/pull/12) at `011da894`.
The runtime measures ellipsized text under its existing width cap before
allocating an intrinsic column. No consumer offsets or adjusted limits
were needed. Both hidden Windows ARM64 runs produced identical data.

- All 15 pairs agreed at 0.1 DIP precision for the editor, count and
  three button rectangles, the magnifier center and width, and count
  visibility and trimming. Long counts received 37 and 91 DIP under the
  40 and 96 DIP limits. The magnifier boxes still differ in height.
- At 144 DIP with either count, both Close buttons ended at 150 DIP.
  Both panels had a 24 DIP editor inside a 2 DIP frame there and at
  250 DIP with a long count. Matching an overflow does not establish
  that all actions work. Verify clipping and hit targets in a real popup.
  The reference still lacked the attached editor template.
- The Mac guest repeated the #11 geometry, including the slight background
  sample difference. Native presentation checks on both systems, Mac
  accessibility checks, 44 host Rust tests and 18 Windows Rust tests passed.
  The shipping pin and existing E2E inputs remain unchanged.
