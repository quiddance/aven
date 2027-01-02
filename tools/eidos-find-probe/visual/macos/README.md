# Mac Find panel snapshots · QUI-548

[FindCapture.swift](FindCapture.swift) builds two standalone test executables.
The reference mounts main's [PageFindBar](../../../../platforms/macos/Sources/AvenUI/PageFindBar.swift)
with the [geometry fixture](../../geometry/README.md), a disposable store,
no engine and a uniquely named pasteboard. The candidate calls
`aven_find_presented_create` in one combined Rust archive. It mounts the
AppKit root in the same ordinary-page SwiftUI chrome and checks root bounds,
template images, labels, enabled states and the decorative magnifier.
Neither executable starts Aven or changes a shipping dependency.

## Projected input on Eidos #61 · QUI-755

Use the [projected configuration](../../../../plans/eidos/mac-find-projected.md#public-mac-field-candidate--qui-755)
at `f5a4bf3bf48de78ecbab3ba01a651f9bea5aad5f` with `--eidos 61`.
For the identical source tree at the merge commit `ce3c7a2b74a62684559bd1bfd017007b98723668`,
select `--eidos 61-merged`.
Add `macos-swiftui-count` to the four ordinary features below. Use
the matching Swift module, header and combined archive. Build without
`EIDOS_COMPOSITION_PROBE`, omit `--template-probe` and leave
`AVEN_TEMPLATE_MODE` unset. Preserve the two original plans and repeats.

## Ordinary AppKit host on merged Eidos #58 · QUI-751

For the current shared [Find view](../../../../platforms/desktop/find-ui/src/presentation.rs)
use a clean sibling Eidos checkout at
`b27be02597a8a21a4121d8069963acea2cf392b8` throughout the host build
below, including the header and Swift module. Pass `--eidos 58` to the
linker and use the four Cargo features shown below. Build without
`EIDOS_COMPOSITION_PROBE`, omit `--template-probe` and leave
`AVEN_TEMPLATE_MODE` unset. Use a separate clean `--reference-root`
at fetched main and its own Swift scratch directory for `--reference`.

Run the fresh and retained plans separately in the hidden guest with
graphics, clipboard and audio sharing disabled. Both collectors use
structured counts and measured overflow. The candidate mounts
`FindView` with desktop appearance in the synthetic host. This exercises
the ordinary control and count rendering. The [projected input comparison](../../../../plans/eidos/mac-find-projected.md)
used a separate SDK and the optional SwiftUI count feature. Keep its
receipts separate. Neither comparison exercises a live browser route.

## Host build

Use an Apple silicon Mac with Xcode. Fetch and verify main independently.
Record the intended candidate revision and build inputs before linking.
Unless a section specifies another SDK, use clean, pinned Eidos #22 `7fc24b92ad237326e1a0b33d902c48df57fe4ee2`
beside the Aven worktree for **all** steps here, including those adapted
from earlier probes. Keep the existing production pin.

1. Follow the [reference build](../../geometry/README.md#build-on-apple-silicon)
   through the Custos and AvenUI builds under the shared build lock.
   Check out Custos `b0ffc57d7b1a659e912b1fc13515b89aa83adf62`.
   Retain the debug SwiftPM modules, objects and bundle together with
   the release Custos archive. Verify those inputs came from the specified
   main sources. When the draft changes Core, build the reference in a separate
   clean checkout at fetched main. Pass its path as `--reference-root` alongside
   the existing `--reference` scratch directory. The linker checks the reference
   revision, Swift source paths and object inventory. Rebuild in a clean slot
   and retain the build receipt because SwiftPM metadata cannot attest object
   contents. Without this option, candidate Core must still match main.
   The Mac product UI and icon inputs must match main in either mode.
2. Build just the AppKit module and static library using the
   [native host commands](../../native/README.md#appkit) with the #22
   header, a dedicated `.local/templates-native` output and macOS 14 target.
3. From the candidate root build the [combined archive](../../combined/README.md)
   with the Mac submit-selection feature under the same build policy. Check the
   Swift module, header and both archive hashes against the producer's
   receipt. Supply the reviewed archive digests as `HOST_SHA` and `RUST_SHA`.
   Set `MODULE_SHA` to the reviewed SHA-256 of `EidosHost.swiftmodule`.
   Check the Cargo build receipt for both `apple-submit-selection` and
   `apple-templates`. The link step checks the inputs by digest. It cannot
   infer the feature set from the static library.

```sh
export CARGO_TARGET_DIR="$PWD/.local/templates-target"
cargo build --offline --locked --target aarch64-apple-darwin \
  --manifest-path tools/eidos-find-probe/combined/Cargo.toml \
  --lib --features aven-find-probe/apple-submit-selection,aven-find-probe/button-feedback,aven-find-probe/windows-accelerator,localized-counts
python3 -B tools/eidos-find-probe/visual/macos/build.py \
  --eidos 22 --module-sha256 "$MODULE_SHA" \
  --main "$MAIN" --reference .local/reference --host .local/templates-native \
  --archive "$CARGO_TARGET_DIR/aarch64-apple-darwin/debug/libaven_combined_probe.a" \
  --host-sha256 "$HOST_SHA" --archive-sha256 "$RUST_SHA"
```

For the [QUI-597 count comparison](../../../../plans/eidos/mac-find-count.md),
use clean Eidos #38 `a05d7fe4ac248bbb7b75df258b34cb55c494c232` for
every step above and pass `--eidos 38` for both builds. Keep the four
listed Cargo features for the control. Append `,macos-swiftui-count`
only for the second build. The flag uses the Eidos #38 label API.
Both builds retain structured counts and measured overflow.

For historical Eidos pins, use the matching Aven revision. The current
probe manifest needs #22 for dependency resolution even with grouping off.
To reproduce the feedback and accessibility run at Aven `9f56ca1e`,
use [Eidos #19](https://github.com/quiddance/eidos/pull/19)
`8a215e3765edc891d9aa940d61c5ac086b488829` for all artifacts.
Pass `--eidos 19` to the linker and use the following Cargo feature list
on both platforms. Keep the same module, header and digest checks.

```sh
--features aven-find-probe/apple-submit-selection,aven-find-probe/button-feedback,aven-find-probe/windows-accelerator
```

For the historical #16 recipe use the clean sibling revision
`51130b8ad168589a6e1099be2fe72863c9c02ab7` throughout. Rebuild the
AppKit module with its matching header, pass
`--features aven-find-probe/apple-templates` to Cargo and omit both
`--eidos 17` and `--module-sha256`. The linker defaults to #16 so the
original command still works. Keep separate verified receipts for each
backend and never mix their modules or archives.

[build.py](build.py) takes the shared and worktree locks for linking.
It requires empty executable slots in `.local/visual-mac`. It stamps
`FindReference` with verified main and `FindMounted` with candidate HEAD.
Keep the signed executable hashes, harness source hashes and resource
digests with the private run receipt. Verify signatures and hashes again
after staging. A linker warning for the Custos SQLite object built for
macOS 26.5 limits qualification to a compatible guest.

## Guest capture

Run only in the [hidden Mac guest](../../../../docs/CHROMIUM_UPDATES.md#run-smoke-tests-off-your-desktop)
with an unlocked, disposable synthetic session and isolated home, preferences
and temporary storage. Stage both executables with the reference's
`Aven_AvenKit.bundle`, [AvenIcons.ttf](../../../../assets/icons/AvenIcons.ttf)
and [license](../../../../assets/icons/LICENSE). Keep the evidence directory
private and outside any checkout. Never run these commands on the host.

```sh
set -e
./FindReference --guest-required "$EVIDENCE/required.json"
# Review and pin the plan and environment before capturing.
./FindReference --guest-capture "$EVIDENCE/main" main-1
./FindMounted --guest-capture "$EVIDENCE/candidate" mounted-1
./FindMounted --guest-capture "$EVIDENCE/candidate-repeat" mounted-2
./FindReference --guest-capture "$EVIDENCE/main-repeat" main-2
```

Use fresh run IDs and destinations. Retain console logs outside the frame
directories. Require exit 0 and 20 frames from each capture. A failure leaves
partial output for diagnosis and no complete manifest. Review the first main manifest and
pin its SHA-256 independently before running the [paired checker](../../../../plans/eidos/desktop-snapshots.md)
on the host. Set `TOOL` to the absolute path to `tools/desktop_snapshots.py`
and use the two reviewed revisions from the build receipt.

```sh
cd "$EVIDENCE"
python3 "$TOOL" paired required.json main candidate \
  --main-repeat main-repeat --candidate-repeat candidate-repeat \
  --main-revision "$MAIN" --candidate-revision "$CANDIDATE" \
  --baseline-sha256 "$PIN" > paired-report.json
```

Check the executable identities against the receipt. Inspect `main_repeat`
and `candidate_repeat` before interpreting `frames` and `repeat_cross`.
Exit 0 requires all four comparisons to match. Exit 1 reports differences
even when only a repeat changed. Exit 2 blocks invalid evidence. Keep
the original files and report for review. This step never promotes a baseline.

## What each frame establishes

[Frames.swift](Frames.swift) declares a separate expectation list before
capture. Five synthetic states cover empty, matching, no match, unfocused
and fully selected text at 360 and 276 points in light and dark appearances.
The input is direct mounting and selection setup. No shortcut or browser
journey is implied. Each run samples the effective appearance, OS version,
locale, system contrast and reduced motion preferences, backing scale, first
responder and UTF-16 selection. Each panel is 40 points tall in a 100-point
content view 24 points wider than the panel. The crop includes rounded corners
and outline. Shadow outside the panel is excluded.

The controlled static checkpoint `selection-plus-120ms` waits three main
queue turns, lays out the panel and waits 120 ms after selection setup.
The measured elapsed time immediately before each native cache display is
logged separately. Scheduling jitter is possible. This does not measure
transition timing. Both sides read the panel alone as packed top-left,
straight-alpha sRGB RGBA8 and hash the raw bytes and executable. Compare
unmodified bytes, including any caret. Keep motion, web focus, the full
browser journey, Windows and E2E evidence separate.

Provenance on 31 December 2026 includes Aven main `a3cfd503`, candidate
`022034f4`, the earlier [Mac template comparison](../../geometry/README.md#mac-template-comparison)
and the Eidos #16 public AppKit host. The mounted wrapper follows
[FolioEidosSurface](../../../../platforms/macos/Sources/AvenUI/FolioEidosSurface.swift).

## Hidden guest evidence · 31 December 2026

On macOS 26.6.2 at 100% scale with locale `en-US`, normal contrast and
normal motion, the guest ran reference, candidate, candidate repeat and
reference repeat in that order. The reference manifest SHA-256 was
`cd69588ab6534c22b47e5593c1c03308cbff5ac567cc40ab3eb9d5624b954ea1`.
The strict reference repeat comparison exited 0. Both candidate runs
produced identical frame metadata and hashes.

Both comparisons against main exited 1. Each differed at 10,678 of
254,400 pixels across all 20 panels, with a maximum channel delta of 2
on the 8-bit scale. No threshold was applied and no baseline was promoted.
The reference linker warned that the Custos SQLite object targeted
macOS 26.5 above the declared 14.0 minimum. The guest run establishes
compatibility only for the tested system.

## Where the differences occur · QUI-547

On 31 December 2026 a read-only comparison verified the raw frame hashes
from both runs of each build above. These counts include every changed
pixel. Each RGB channel changed by the same signed amount at a given pixel.
The absolute difference was one level at 10,460 pixels and two at 218.
Alpha always matched.

| Appearance and panel width | Empty | Matching | Absent | Unfocused | Selected |
| --- | ---: | ---: | ---: | ---: | ---: |
| Light 360 | 659 | 971 | 980 | 1,036 | 927 |
| Light 276 | 659 | 1,093 | 1,119 | 1,142 | 1,053 |
| Dark 360 | 21 | 96 | 107 | 154 | 139 |
| Dark 276 | 21 | 96 | 107 | 154 | 144 |

At 1×, the rightmost 108 pixels accounted for 5,318 of 9,639 light
differences and none of the 1,039 dark differences. For each state,
right-aligning the two widths gave identical positions and signed deltas
in this strip. It includes both arrows, Close and the spaces between them.
The two nine-point gaps alone contained 1,700 light differences
(`[width-78, width-69)` and `[width-45, width-36)`, rows 8 through 31).
Across the entire light panel, 6,024 changes occurred on opaque white
reference pixels. The outermost 12 columns on either side matched in all
frames. Columns 112 through 197 matched in every 360-point frame.

A separate scratch AppKit control at Aven base `4c7e98a8` used the same
panel bounds, themes, backgrounds and pixel conversion. It varied an empty
`NSViewRepresentable`, the outer shadow and an explicit `compositingGroup`
before the shadow. All 32 configurations repeated exactly in reverse order.
Adding the empty native view changed zero pixels in all 16 comparisons.
Toggling shadow changed 172 pixels per dark panel. With shadow present,
toggling grouping changed 20 pixels per dark panel. Both effects stayed
outside the rectangle inset by 12 points. Neither changed the light panels.
The signed diagnostic SHA-256 was
`b60c2f650f7f7ff81c80252897f581e06944608f21556d3f2d4ef3785f76fe8e`.

The empty embedding alone did not reproduce the measured differences.
This control omits the actual text, buttons and their compositing layers.
It cannot establish a cause for the populated panels or justify a tolerance.

### Populated shadow control

A second isolated diagnostic at `3daecf04` used scratch copies of the
SwiftUI and mounted fixtures. The SwiftUI copy used main's PageFindBar
with a selectable shadow modifier. The mounted copy used the same Eidos
#16 host and the standalone template archive with identical Find sources.
The initial transfer failed before unpacking nested folders. The fresh
guest run supplied eight manifests and 160 raw frames. After validating
the manifest fields and hashes, all 40 original-mode frames matched the
official reference and candidate bytes respectively.

| Modifier on both sides | Light differences | Dark differences | Maximum channel delta |
| --- | ---: | ---: | ---: |
| Original shadow | 9,639 | 1,039 | 2 |
| No shadow | 952 | 632 | 2 |
| Group before shadow | 952 | 632 | 2 |
| Group without shadow | 952 | 632 | 2 |

All three alternate modes had identical **signed difference maps**.
Of the original differences, 9,198 disappeared and 104 new ones appeared.
The remaining 1,584 all fell in these half-open rectangles at 1×, using
the upper left as origin and W for panel width.

| Region | x | y | Changed pixels |
| --- | --- | --- | ---: |
| Magnifier | [12, 28) | [12, 28) | 230 |
| Query | [33, 113) | [10, 30) | 368 |
| Count | [W−162, W−108) | [6, 34) | 986 |

No differences remained in the trailing 108 columns under those variants.
The populated panel's shadow compositing affects the discrepancy. These
regions alone cannot distinguish rasterization from color conversion.
Grouping before the shadow also changed 76,447 pixels of the SwiftUI
reference itself. None of these modified pairs qualifies as an acceptance
comparison. The original 10,678-pixel failure stands.

The signed scratch executables had SHA-256
`651e2095506999152ece0d03e5e8e10ccbb8aac373a1de1a938cf0353d8f828f`
for SwiftUI and
`d45e6f0f27be28234ac1364e36a786fb0d2e8d11193fa552a91a6875d5fe10a5`
for the mounted host.

## Common submit-selection build · QUI-548 and QUI-511

On 31 December 2026 the hidden guest ran the four captures with main
`a3cfd503`, candidate `212064e7` and the [same combined configuration as
Windows](../../combined/Windows.md#combined-selection-build-and-paired-snapshots--qui-511)
using Eidos #17. The reference manifest had SHA-256
`65e4ee0b218bcdf3c30e608e90e03cdd9dbb6ed738d8c268887c142cc3719d79`.
All 80 Mac buffers matched their corresponding #16 captures byte for
byte. The paired checker exited 1. Both builds repeated exactly, yet
both comparisons still differed on all 20 panels at 10,678 pixels
in total, by at most two levels per channel. These are static states.
Use the [input checks](../../README.md#opt-in-mac-selection-on-submit--qui-543)
to verify the change after Return.

## Feedback and accelerator replay

On 31 December 2026 the isolated Mac guest replayed all 20 states
twice per implementation against main `a3cfd503`. The combined candidate
at `9f56ca1e` used the #19 settings above. The previous and current
references matched across every frame and both implementations were
individually stable. Each cross comparison still changed 10,678 pixels
across all 20 frames with maximum channel difference 2. The strict
[paired checker](../../../../plans/eidos/desktop-snapshots.md) exited 1.
Verified all exported channel deltas against the report. These static
frames omit pointer transitions. No baseline update.

## Mounted button regression

Build from [Eidos #20](https://github.com/quiddance/eidos/pull/20)
`1db4784a8feb49b4a06c4e00b42d91aaba71ae8a` with the same Cargo features
as #19 above. Pass `--eidos 20` and the reviewed matching Swift module,
host and archive digests. In the isolated Mac guest only, use the same
staging and disposable environment as the paired collectors.

```sh
./FindMounted --guest-button-check "$EVIDENCE/new-check"
```

[PressCheck](PressCheck.swift) sends in-process AppKit events after
verifying the key window, Find Next receiver, bounds and enabled state.
It samples highlight and model layer alpha during native button tracking.
It must see no action while pressed, one on release inside, none on
cancellation outside, one after returning inside and none while disabled.
Each gesture has a five-second watchdog. Keep the process exit status and
log. The two setup bitmaps lack a comparison manifest and cannot be
used as paired evidence.

On 31 December 2026 the original synthetic click in a 360 pt light panel
changed 544 pixels on main in the pressed sample. Eidos #18 highlighted
without setting the layer background. Both sides activated once on
release when enabled. The click regression still failed on #19 with alpha
0 instead of 36. After Eidos fixed tracking, #20 passed twice including
drag cancellation and reentry. The additional directed movement check
observed hover alpha 20 and exit alpha 0. It verifies the installed
receiver, without proving physical tracking, tooltip display or the
composited animation. In two separate ordinary capture runs, all #20
frame hashes matched #19 on each side, including the standing cross
differences. No pixel tolerance was added.

## Magnifier opacity diagnostic · QUI-548

On 31 December 2026 a separate ARM64 guest run kept the original shadow
and varied the SwiftUI reference alone. Starting from `b7301222`, a scratch
build applied 0.8 opacity to the magnifier view instead of its foreground
color. The mounted Aven panel at `399de71c` and Eidos #20 at `1db4784a`
stayed unchanged. All four 20-frame sequences used the standard synthetic
states. Both sides repeated exactly and the mounted output matched the
original candidate byte for byte.

| Region at 1× | Original differences | Diagnostic differences |
| --- | ---: | ---: |
| Magnifier, x [12, 28) and y [12, 28) | 846 | 652 |
| Count, x [W−162, W−108) and y [6, 34) | 1505 | 1505 |
| Rest of panel | 8327 | 8793 |
| Total | 10678 | 10950 |

The icon region improved by 194 pixels while the whole panel changed
at 272 more pixels than before. Keep the original reference. The result
does not isolate text rendering or establish a missing Eidos capability.
The 230-pixel magnifier result above came from a different shadow setup.

The diagnostic executable had SHA-256
`e46e0078698e3ce7cc42f309314afcfba7c1c6492cbaa0e28b4cea31979b146d`.
Its first manifest had SHA-256
`5effefa74592577aeae52a5da468467c56c982a57582cd78414e241271755c24`.
Neither is an acceptance baseline.

## Retained panel sequence · QUI-548

In a separate fresh guest evidence directory, follow the same four-run
procedure, pinning and paired comparison above. Use
`--guest-retained-required` instead of `--guest-required` and
`--guest-retained-capture` instead of `--guest-capture` on both sides.
Expect 20 frames per run under the separate `find-retained` journey.
Keep the original fresh mounts and their baseline separate.

Each appearance and width gets one window and one editor. In order, the
fixture mounts an empty query, sets `alpha` with 1 of 2, updates that
query to 123456789 of 987654321, clears it and sets `absent` with 0 of 0.
Previous and Next must be disabled at mount and after clearing, enabled
for every nonempty query. Close stays enabled. The reference checks the
store and page, requires different panel bytes for short and long counts
with the same query, and requires identical initial and cleared panels.
A changed panel alone cannot establish the rendered count text. The
candidate checks the mounted count and native buttons. Every
update must leave the same editor focused with the expected text before
the collector sets the caret to zero for the existing static checkpoint.
The manifest records the observed selection and focus. Programmatic
updates do not establish typing, automatic selection or animation behavior.

The 31 December 2026 fixture uses Aven `fb8e375e`, the count cases in
[Windows Capture.cpp](../windows/Capture.cpp), the accessibility traversal
in [FindReference.swift](../../geometry/FindReference.swift) and the
[Mac Find behavior](../../../../docs/UI_BEHAVIOR.md). Implementation lives
in [FindCapture.swift](FindCapture.swift) and [Frames.swift](Frames.swift).

Run the separate reference accessibility check with
`FindReference --guest-retained-ax NEW-DIRECTORY` in the same isolated
guest. It requires all three SwiftUI button labels, enabled states and
the spoken match count at 360 points in light appearance. The hidden
guest exposed only the hosting group on 31 December 2026. This check
remains blocked. Visual results cannot establish accessibility parity.

For a separate strict reference diagnostic, run
`FindReference --guest-retained-cold-check NEW-DIRECTORY` in the guest.
It writes 20 raw panels each under `retained/` and `cold/`, without a
paired manifest. Each cold panel mounts directly at the corresponding
state. Every differing panel logs its changed pixel count and half-open
bounding box in top-left pixel coordinates. Any difference fails the
command after all comparisons. An earlier check found a difference at
the long count in light appearance at 276 points. The cause is unverified.
Keep this diagnostic separate from retained-to-retained comparisons.

## US English count fixture · QUI-548

For the 31 December 2026 fixture based on Aven `eb238d85`, use
[Eidos #22](https://github.com/quiddance/eidos/pull/22)
`7fc24b92ad237326e1a0b33d902c48df57fe4ee2` throughout. Build the
[combined archive](../../combined/Cargo.toml) with the #20 features
above plus `localized-counts`. Check the producer receipt for that
feature and pass `--eidos 22` and all three reviewed digests to
[build.py](build.py). Both #22 and #23 define
`AVEN_FIND_STRUCTURED_COUNT` in both executables. Both require the
guest's current BCP 47 locale to be `en-US`, including for plan creation.

Run the same fresh and retained comparisons. For each nonempty query the
mounted collector sends a count object with locale `en-US`, current match
and total as integers. It omits `spoken_count`. Empty queries still send
two empty strings. [FindCapture.swift](FindCapture.swift) checks the
visible field against fixed expectations of `1 of 2`, `0 of 0` and
`123,456,789 of 987,654,321`. The native cell's accessibility label must
prefix the same text with `Match `. This checks the mounted cell directly.
The separate SwiftUI accessibility check remains necessary. Older builds
continue to receive preformatted strings.

## Close with a grouped count · QUI-548

In the same isolated guest, run the #22 mounted collector separately with
`FindMounted --guest-close-check NEW-DIRECTORY`. It keeps one editor
through initial, short and long counts at each width (360 and 276 points)
and appearance (light and dark). After validating the grouped long count,
it requires the entire Close button to be visible inside the panel. The
[tracking check](PressCheck.swift) hit-tests the center of the measured
button bounds and sends in-process AppKit mouse events. It requires a
highlight and no action while held, then exactly one `find.close` on
release. A five-second watchdog bounds each gesture. Keep the exit
status and logs. The 12 setup frames lack a paired manifest. This check
does not move the physical pointer or establish browser dismissal.

The ordinary [Aven Find bar](../../../../platforms/macos/Sources/AvenUI/PageFindBar.swift)
at main `b7301222` and the 31 December 2026 grouped replay at
`426af005` establish the behavior for this experiment. When content
overflows at 276 points, main keeps its trailing actions visible while
the candidate loses Close. The Mac [row](../../src/presentation.rs)
uses Eidos end alignment. The headless test uses injected measurements
to check each action as the count grows and clears. The native check
above separately verifies the actual target and release action.
Keep the original panel crop and compare its leading edge too.

## Measured panel overflow · QUI-548

For the 31 December 2026 experiment based on Aven `ae8f8342`, use
[Eidos #23](https://github.com/quiddance/eidos/pull/23)
`71ee9d56a4edcd00efeef97f460e1d7d46510f74` throughout. Follow the #22
build with the same features and new reviewed digests. Pass `--eidos 23`
to [build.py](build.py) to enable `AVEN_FIND_HORIZONTAL_OVERFLOW`.
Run the fresh and retained comparisons plus the separate Close check.
The #22 option keeps its original fixed-width panel.

[FindCapture.swift](FindCapture.swift) follows the
[Eidos host measurement guide](https://github.com/quiddance/eidos/blob/71ee9d56a4edcd00efeef97f460e1d7d46510f74/docs/native-integration.md#check-whether-a-row-fits).
After each mounted snapshot, the collector lays out at the original crop
size and reads both horizontal overflow distances. Only the grouped long
count at 276 points should require extra space on the left. Right overflow
fails the check. The host lays out again at the measured expanded width
when needed. SwiftUI applies that width before the background, outline
and shadow, keeping the trailing edge fixed. Clearing restores the
original width. The collector checks both native frames and requires zero
remaining overflow before and after capture. The window and comparison
crop stay fixed, so the leading part can fall outside the captured area.

### Mounted gap isolation · QUI-548

Use the verified #23 collector and the same disposable hidden guest as
above. Only in the guest, run `FindMounted --guest-gap-check NEW-DIRECTORY`
twice into fresh destinations. This separate diagnostic requires 1× scale.
It writes four ordinary empty-panel RGBA files and four JSON reports,
without generating a paired manifest. Compare the full-frame hashes with
the corresponding pinned fresh captures before interpreting any samples.
Never substitute these outputs for required comparisons.

[GapCheck](GapCheck.swift) samples two adjacent center scan lines (19 and
20) at x = width − 74 and width − 41, inside the two gaps verified against
the mounted buttons. The normal AppKit composite uses straight sRGB RGBA.
The isolated host layer renders into cleared premultiplied sRGB RGBA.
Check the alpha channel first. A nonzero pixel count elsewhere confirms
the layer rendered content. The report lists view geometry, opacity,
layer backgrounds where present and color spaces without text or class names.

After the full capture, the check hides visible children of the common
button row, then hides the host root inside its existing container. It
rechecks the crop and button frames and restores visibility before teardown.
These controls preserve a mounted hierarchy. Neither constructs a new
empty Eidos application. Hiding the field can change focus. Layer drawing
and AppKit view caching are different rendering paths, so these observations
alone cannot establish a cause or justify a tolerance.

**Observation on 31 December 2026.** Two runs of Aven `aa84dd61` with
Eidos #23 and the pinned Custos above used the hidden macOS 26.6.2 guest
at 1×. The window and cached bitmaps reported Apple Virtual. Each full
panel matched the corresponding `116b689f` fresh candidate byte for byte.
Both passes produced identical reports. The main samples below come
from the verified `8c70288d` reference of that paired run.

At 276 and 360 points both center scan lines gave the same results.
Values are straight sRGB. All panel samples had alpha 255.

| Appearance and gap | Main | Mounted | Row children hidden | Host hidden |
| --- | --- | --- | --- | --- |
| Light Previous–Next | #ffffff | #ffffff | #ffffff | #ffffff |
| Light Next–Close | #ffffff | #fefefe | #ffffff | #ffffff |
| Dark, both gaps | #282828 | #282828 | #282828 | #282828 |

Each isolated full host layer returned transparent black at all four
samples. At each width 621 pixels elsewhere had nonzero alpha in light
appearance and 668 in dark. Hiding the row children left zero nontransparent
pixels in both cases. All 27 inspected views had backing layers with no
background color set. Both the host and row were nonopaque at opacity 1.
The light Next–Close difference depends on child visibility in these
captures. Direct layer rendering found no paint at that gap. These results
do not isolate an individual child or explain the composite difference.
All required comparisons remain unchanged.
