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

## Paired visual regression · QUI-509

On 31 December 2026 the reference control sources, Mac package and icon
inputs matched `origin/main` at `a3cfd503`. The presented Rust view matched
integration `ade3a38d` with [Eidos #12](https://github.com/quiddance/eidos/pull/12)
at `011da894`. Temporary test hosts collected synthetic frames only. These
were control comparisons, with no Chromium or user profile. Treat every
[unequal pixel result](../../../plans/eidos/trace-comparison.md#rendered-frames--qui-509)
as open until explained and verified. Frame geometry alone missed differences.

### Windows ARM64 · 1×

A hidden XAML root mounted the actual [Find bar](../../../platforms/windows/WinUI/PageFindBar.h)
panel outside its closed popup and the candidate in its native border.
After a check of the combined stack height failed, the diagnostic verified
both borders' sizes separately and used WinUI RenderTargetBitmap on each.
Both editors had a loaded template. Compare each entire 48 DIP tall BGRA
capture with the same requested theme, width and query state. All 12 pairs
differed. Light and dark were distinct images with the same difference
counts. Maximum absolute channel difference was 140 on a scale of 255.

| Count | Changed pixels at 360 DIP | Changed pixels at 240 DIP |
| --- | ---: | ---: |
| Empty | 590 | 424 |
| Short | 503 | 337 |
| Long | 395 | 337 |

The input background reached into the one-DIP border. The three button
glyphs shifted one pixel to the right and down. The candidate kept arrow
ink unchanged when both navigation buttons became disabled. The reference
dimmed them. No other pixels differed, including the magnifier, query,
placeholder and counts. Referred the rendering differences to Eidos.
Verify actual pointer, focus, pressed, disabled, keyboard and high contrast
states in a live popup over Chromium before accepting this surface.

### macOS ARM64 · 1×

The reference rendered the original SwiftUI Find panel over a black
synthetic page in light mode and white in dark mode. The candidate used
the experiment's opaque backing. Each collector sampled the full 40-point
panel with AppKit display caching in sRGB, including the corners.
The first collection stopped on a focus or selection assertion on the
second candidate state. In the paired collection both hosts allowed initial
focus to settle before setting the scene. They checked the key window,
first responder, actual query and selection before and after capture.
Initial selection and the requested checkpoint are separate evidence.

All 20 RGBA pairs differed. Compare empty, matching, absent, unfocused
and selected text in both appearances at 360 and 276 points. The complete
panel differed at 5,922–7,956 pixels in light mode and 1,007–3,505 in
dark mode. The original rounded panel, border and backing are absent from
the flat test host. Differences also occur within the controls. These
captures cannot establish the final appearance of a mounted component.

### Recheck with Eidos #13

On 31 December 2026 the same main controls and the presentation changes
in QUI-509 used [Eidos #13](https://github.com/quiddance/eidos/pull/13)
at `c4344fbd` for the candidate. All 12 Windows reference hashes matched
the first run. With inner border fill, zero button insets and inherited
button color, 11 pairs matched byte for byte. The light 360 DIP short
count case differed at (199, 11) on the top right query curve. One of
172,800 pixels across all cases differed, by at most 10 channel levels.
A repeat produced identical bytes for each side, including that pixel.

The isolated [presentation check](../presentation/FindPresentation.cpp)
initially failed on its old two-child assumption. It now verifies the new
fill, transparent content and outline layers including the inner edge,
hit testing and opacity. The updated probe passed in the hidden guest.
All existing browser E2E files stayed unchanged.

On Mac a second diagnostic mounted the candidate in the original rounded
SwiftUI backing with the same insets and sampled the 40-point panel,
excluding exterior shadow. All reference and candidate captures repeated
exactly between #12 and #13. All 20 pairs still differed. Light appearance
differed at 1,316–3,475 pixels and dark at 279–1,080. In the empty state
the candidate dimmed disabled arrows more than main. Query text and
enabled glyphs also differed in contrast. Main uses Aven vector paths
where the prototype uses an icon font. Sent the differences to Eidos.

These results cover isolated, settled controls at 1×. Keep browser
composition, input, accessibility and intermediate animation frames open.

### Mac template comparison

QUI-547 uses [Eidos #16](https://github.com/quiddance/eidos/pull/16)
only for this opt-in comparison. Keep the default font-based checks on
#13. Build in a separate slot. Compile the AppKit host as above from
the same #16 checkout as Rust, with its matching C header and module
map, targeting macOS 14. From the Aven root run

```sh
set -e
test "$(git -C ../eidos rev-parse HEAD)" = 51130b8ad168589a6e1099be2fe72863c9c02ab7
test -z "$(git -C ../eidos status --porcelain)"
export CARGO_TARGET_DIR="$PWD/.local/templates-target"
probe=tools/eidos-find-probe/Cargo.toml
cargo test --manifest-path "$probe" --locked --offline --features apple-templates
cargo build --manifest-path "$probe" --locked --offline --features apple-templates --target aarch64-apple-darwin --lib
```

Use the reference script's `debug`, `maps`, `src` and `out` variables
and replace its reference link step with the following. Use a dedicated
`.local/templates-native` folder for the #16 AppKit build.

```python
host = Path(".local/templates-native").resolve()
lib = Path(".local/templates-target/aarch64-apple-darwin/debug/libaven_find_probe.a")
objects = [debug / "AvenKit.build" / (name + ".swift.o")
           for name in ["AvenIconCatalog", "resource_bundle_accessor"]]
exe = out / "FindCandidateTemplates"
subprocess.run([
    "xcrun", "swiftc", "-target", "arm64-apple-macosx14.0", "-Onone", "-swift-version", "5",
    "-D", "AVEN_FIND_APPLE_TEMPLATES", "-package-name", "aven", "-parse-as-library",
    "-I", debug / "Modules", "-I", host, "-module-cache-path", host / "cache", *maps,
    src / "FindCandidate.swift", src / "FindInk.swift", src / "FindTemplates.swift",
    "platforms/macos/Sources/AvenUI/AvenIcon.swift", *objects,
    host / "libEidosHost.a", lib, "-framework", "AppKit", "-framework", "CoreText", "-o", exe,
], check=True)
subprocess.run(["codesign", "--verify", "--strict", exe], check=True)
```

Stage the candidate with the reference's `Aven_AvenKit.bundle` as well
as the font and license. Use `--guest-candidate` as above. The registry
requires the same four [Aven icons](../../../platforms/macos/Sources/AvenUI/AvenIcon.swift)
as PageFindBar. Check that the button provides the accessible name
and enabled state and that each image remains decorative. Check that the magnifier
stays out of the accessible tree and keyboard navigation. Keep this geometry check separate from the
temporary mounted SwiftUI capture, which includes the rounded backing.

#### Observations on 31 December 2026

The main `a3cfd503` reference hashes matched the previous 20 Mac
captures throughout. The first #14 run used template buttons and native
label colors with a font magnifier. The repeat linked the final button
helper and reproduced both sides byte for byte. Replacing the standalone
magnifier with the Aven template reduced the maximum absolute difference
in that region from 98 to 2 channel levels. These measurements use the
same main sampling rectangles in each run.

| Region | #13 pixels | #14 buttons only | #14 all artwork | All artwork max channel difference |
| --- | ---: | ---: | ---: | ---: |
| Magnifier | 3,380 | 3,296 | 1,714 | 2 |
| Query | 10,653 | 3,001 | 2,635 | 53 |
| Count | 1,591 | 1,505 | 1,505 | 2 |
| Previous | 3,620 | 1,478 | 1,478 | 1 |
| Next | 3,948 | 1,320 | 1,320 | 1 |
| Close | 2,272 | 60 | 60 | 1 |
| Outside sampled controls | 10,338 | 4,734 | 3,464 | 2 |
| Full panel | 35,802 | 15,394 | 12,176 | 53 |

All 20 pairs still differed. Every absolute difference above 2 was in
the selected query in four frames. Maximum differences were 53 in light
and 24 in dark appearance. No tolerance was applied. The mounted host
checked original template data, labels, enabled buttons and disabled
arrows against the actual query. It also checked decorative treatment,
keyboard exclusion and opacity of the magnifier.

The separate plain AppKit geometry host failed its first #14 template
check. A diagnostic with explicit frame alignment, pending events drained
and a per-property failure reason isolated the accessible image cell
at 360 points. The view itself was ignored but the unignored children
of the window still exposed its cell. Reported the difference to Eidos.

#### Accessibility recheck

With #15 at `d7e25c40` the same template check passed in the plain
AppKit host at both widths. It verified the view and cell are absent
from the window's unignored accessibility children, plus artwork,
opacity, keyboard exclusion and button labels. Removed the extra frame
assignments and event delays from the diagnostic. The Eidos host already
sets its root size. The mounted comparison passed all 20 state checks and
every reference and candidate pixel buffer matched its own #14 result.
The editor, query, caret and six-unit selection matched the reference
in the standalone geometry comparison. Its approximate magnifier ink
measured 13 × 13 against 14 × 14 in the reference at both widths.
Keep this separate from the mounted measurements. Screen reader
navigation, full browser behavior and rendered parity remain open.

#### Selected query text

On 31 December 2026 the active AppKit field editor in #15 supplied an
opaque selected foreground, black in light appearance and white in dark.
The original SwiftUI field at main `a3cfd503` inherited the text foreground.
Both hosts agreed on the selection background, typing attributes,
editor colors, font descriptors, storage and attributed text runs.
Collecting these properties after each selected 360-point capture left
all 40 reference and candidate buffers unchanged.

The #16 comparison opts in to `macos_inherit_selection_foreground`
only on the Mac template query. The same field editor moved from Find
to an ordinary field and back after capture in both appearances. The
ordinary field recovered the selection foreground and Find inherited
the text color again. The measured attributes now matched main. The
standalone geometry and decorative accessibility checks also passed.

All reference hashes stayed unchanged. Only the four selected-query
candidate buffers changed from #15. Full-panel differences dropped
from 12,176 to 10,678 pixels out of 254,400. The maximum absolute channel
difference fell from 53 to 2. All 20 pairs still differ. Preserve these
results without rounding, masking or accepting a threshold.
