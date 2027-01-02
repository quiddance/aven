# Profiles header comparison · macOS · QUI-764

Capture the full header viewport at 560 × 112 and 460 × 112 points, light and
dark. Each pair uses two fresh mounts, first Work (index 0, two Spaces), then
Personal (index 1, no Spaces). Both reference profiles use the default icon. The Eidos picker shows text only.
The window
owns focus. Neither menu opens. These frames cover only the resting header.

## Reference and candidate

Reviewed on 1 January 2027 using Aven's own Mac sources at
430a586276f1b90307ed8b6689ffbeac2e9a637b. The pinned snapshot stays fixed
when main moves. The [linker](build.py) generates a temporary SwiftUI view
from [ProfileSettings.swift](../../../../platforms/macos/Sources/AvenUI/ProfileSettings.swift).
It keeps lines 1–9, 11–14, 31–34 and 145–176, including the header's original
horizontal inset and the complete profileControls declaration. The helper
adds imports, a distinct type name, an initializer for the selection, closing
braces and a trap for removal. The SHA-256 of the controls including their
final newline is b3af939bc71d05eb25068f3286b450541d2040d46504b4f71686616558fd9f2f.

The reference links the actual SettingsGroup and settingsSurface from
[SettingsWindow.swift](../../../../platforms/macos/Sources/AvenUI/SettingsWindow.swift)
and [SpaceIcon](../../../../platforms/macos/Sources/AvenUI/SpaceSettings.swift).
It inherits the Settings tint and bordered button style. AvenStore gets a
synthetic mirror, disposable state directory and isolated pasteboard. The
engine and download monitor stay off.

The mounted executable uses [ProfileCapture.h](../ProfileCapture.h) with
platform 1, the viewport size in points and one ASCII index per fresh root.
Both roots get the same top-leading viewport and window background. The
candidate supplies its own header insets, controls and surface. There is no
image adjustment, alignment correction, crop or mask.

## Link on the host

Use the [Find reference build](../../../eidos-find-probe/visual/macos/README.md)
with a clean checkout of the pinned snapshot, its matching SwiftPM debug
objects and release Custos archive. Use the Apple EidosHost and
[Settings probe](../../README.md) archive built from the reviewed candidate
and clean sibling Eidos b27be02597a8a21a4121d8069963acea2cf392b8.
Take the three digests below from the reviewed build receipt. The script
checks the reference source and object inventory, SDK header, Swift module
and static libraries. It cannot prove object provenance by itself.

    python3 -B tools/eidos-settings-probe/visual/macos/build.py \
      --reference-root "$MAIN_CHECKOUT" --reference "$REFERENCE_SCRATCH" \
      --host "$HOST" --archive "$ARCHIVE" --host-sha256 "$HOST_SHA" \
      --module-sha256 "$MODULE_SHA" --archive-sha256 "$ARCHIVE_SHA"

The bounded output slot is .local/visual-profile-mac. The script acquires
the shared operation lock and refuses to replace either executable. Retain
the printed source revisions and executable digests.

## Capture in the disposable guest

Use the [hidden Mac guest](../../../../docs/CHROMIUM_UPDATES.md#run-smoke-tests-off-your-desktop)
with isolated home, preferences and temporary storage. Disable graphics,
audio and clipboard sharing. Stage the verified executables alongside the
reference Aven_AvenKit.bundle, AvenIcons.ttf and LICENSE. Only a VirtualMac
with en-US locale may enter the collector. Use fresh destinations in a
private evidence directory outside the checkouts. Run these commands only
inside the guest.

    ./ProfileReference --guest-required "$EVIDENCE/required.json"
    ./ProfileReference --guest-capture "$EVIDENCE/main" main-1
    ./ProfileMounted --guest-capture "$EVIDENCE/candidate" mounted-1
    ./ProfileMounted --guest-capture "$EVIDENCE/candidate-repeat" mounted-2
    ./ProfileReference --guest-capture "$EVIDENCE/main-repeat" main-2

[Frames.swift](Frames.swift) records straight-alpha sRGB RGBA8 from
cacheDisplay after a 250 ms settling interval. Require eight frames per run.
Verify the environment, executable hashes and frame contents. Independently
pin the first reference manifest SHA-256 before comparing all four sets
on the host with [desktop_snapshots.py](../../../desktop_snapshots.py).

    cd "$EVIDENCE"
    python3 "$TOOL" paired required.json main candidate \
      --main-repeat main-repeat --candidate-repeat candidate-repeat \
      --main-revision "$MAIN" --candidate-revision "$CANDIDATE" \
      --baseline-sha256 "$PIN" > paired-report.json

Inspect both repeat comparisons before attributing any difference to the
candidate. An incomplete capture, missing input or unstable repeat cannot
establish parity. This procedure does not verify full Settings layout,
keyboard interaction, VoiceOver or live profile changes.

## Space preset grid · QUI-792

Use the same host command with `--presets`. This passes `-D PRESETS` to both
collectors and writes ProfileReference and ProfileMounted in the separate,
bounded `.local/visual-preset-mac` slot. The original header mode still
requires Eidos #58. Preset mode requires a clean Eidos
`920cb43701b89963f67cf692dbbeda907c3195fc` or a clean origin/main with
identical tree `f05cc8b3b5be54616e9a634f3cfa2a97d941ad2c`.
Supply the matching Settings probe archive with `aven_preset_capture_create`
and the matching Apple host module, archive and header.

For this mode use a clean `--reference-root` at Aven main
`48abdcf50f0ff49f33fb8b2fcd38b3270ad49a22` for the Swift build, generated
reference view, manifest and comparator. Build the AvenUI target from that checkout in a supervised session with
automatic dependency resolution disabled. Link and stage the captures before the session exits.
Use a fresh Swift scratch directory and the verified release Custos archive
at `$REFERENCE_SCRATCH/cargo/release/libcustos.a`. Preserve the separate link
and build receipts, including the Swift description, modules and resource
bundle hashes. The historical preset evidence remains at `1e654a7d` with
objects built from `430a5862`. Never reuse those objects or restamp captures
for this comparison.

The new manifest requires LoricaPreferences. The linker checks
`Package.resolved`, the clean `swift/checkouts/lorica` checkout at
`144896ff7fdbbe112af0459f66498be76d86002c`, and the complete tracked
`sdk/swift` source set against the SwiftPM command and object inventory.
It records the linked Lorica object digests. Keep the candidate distinct
and verify the common preset catalog and artwork against the reference.
No Chromium build, browser or store is involved in preset mode.

First-party source review on 2 January 2027 used Aven's
[SpaceIconPicker.swift](../../../../platforms/macos/Sources/AvenUI/SpaceIconPicker.swift)
at the reference source revision. Its SHA-256 is
`c0a02e98f0c56dc71115d515f854ad8c37676a14cac4693fc174523193943f2e`.
Lines 16–51 including the Icon caption, six-column grid, button style,
selection treatment and initial centered scroll have SHA-256
`9d18b814517d0f34205db5dde077bcfa59a042111f61ecfe2e0e67b32cf3dfd5`.
The temporary type gets a distinct name and testable import. Only the
Divider and EmojiField lines are omitted. The candidate uses the shared
preset grid with the same 84 Aven templates, registered through the
[AppKit probe pattern](../../native/SpaceCreationHost.swift).

Follow the guest and paired comparison steps above using fresh evidence
destinations and the preset source revision. Both executables need the
verified Aven_AvenKit.bundle. Preset mode uses templates instead of the
header font. Every run mounts eight independent viewports at 412 × 230
and 360 × 230 points, in light and dark appearances. Snapshot byte `0`
selects Circle (preset 0) and `1` selects Person (preset 32). Keep the
entire viewport including any unused space. No scroll adjustment, scaling
correction or cropping applies. Inspect repeated results before drawing
conclusions about selection, spacing or scrolling. No emoji entry, keyboard
navigation or enclosing sheet is exercised.

The reference guest exposed no SwiftUI buttons to in-process accessibility
inspection. The collector instead uses the actual AppKit scroll clip and
document conversion, including the live scroll offset. The pinned grid has
six equal columns, 6-point gaps and fourteen 34-point rows. Check that the
entire expected tile is visible before and after caching. In the unchanged
bitmap, sample nine positions along each straight horizontal border. Require
at least seven on each edge with sRGB channel spread above 0.22 within one
point of the stroke center. Only the expected fully visible tile may pass.
This distinguishes the picker's 70% accent stroke from its neutral controls
in the synthetic guest. A low-chroma accent or missing scroll geometry
can fail the check. Keep the diagnostic and treat that run as incomplete.
The candidate still requires a unique enabled, selected AppKit button with
the expected accessibility label and full bounds visible in its scroll clip.

## Resting New Tab row · QUI-832

Pass `--new-tab` to [build.py](build.py) with the reference and host paths,
the probe archive and their digests as for presets. The outputs go in
`.local/visual-new-tab-mac`. The reference uses the original SwiftUI
[button label](../../../../platforms/macos/Sources/AvenUI/TabSidebar.swift)
and [row style](../../../../platforms/macos/Sources/AvenUI/SidebarStyle.swift)
with a trap in place of the action. The collector excludes tooltip and
geometry reporting. The build verifies the row and style source hashes.
Use fresh reference objects from `48abdcf5` and verify the icon bundle
and artwork against that checkout. Neither Lorica
nor Chromium participates. The mounted executable uses the sidebar's
[New Tab control](../../../../platforms/desktop/sidebar-view/src/new_tab.rs).

Stage the same resource bundle and licensed icon font as for presets.
In the isolated Mac guest use the existing `--guest-required` and
`--guest-capture` protocol with four fresh processes, alternating reference,
candidate, candidate and reference. Require `PASS captured 4 synthetic New Tab frames`
for each capture. Collect 300 and 244 point widths in light then dark
appearance, height 36. Require a fully visible, opaque viewport, separate
glyph and title contrast, window focus and the pointer outside. Compare
all pixels with [the paired checker](../../../../plans/eidos/desktop-snapshots.md).
These checks exclude hover, keyboard activation, tooltips and motion.

## Regular tab rows · QUI-839

Pass `--regular-tab` to [build.py](build.py), with the same paths
and binary digests as for New Tab. Use a clean checkout at main
`48abdcf50f0ff49f33fb8b2fcd38b3270ad49a22` with its own Swift
objects and Lorica `144896ff7fdbbe112af0459f66498be76d86002c`.
The builder checks the full
[TabSidebar.swift](../../../../platforms/macos/Sources/AvenUI/TabSidebar.swift)
and the original label and close button source before linking. The
reference uses a disposable in-memory workspace without an engine.
Both synthetic tabs start with a visit date so AvenStore need not fill
missing values during startup. Require exact tab equality and verify
the active and selection states independently.

Use the binaries in `.local/visual-regular-tab-mac`. Include the matching
Aven_AvenKit.bundle and licensed icon font. In the hidden guest use the
same fresh-process sequence as New Tab. Expect twelve 37-point rows,
light then dark, 300 then 244 points wide per theme, each with Example
inactive, active and inactive in the tab selection, in that order.
Require `PASS captured 12 synthetic regular tab frames` four times and
verify all 53 files including the required matrix, four manifests and
48 raw frames. Compare the entire row and require stable repeats.

## Page loading badge · QUI-849

Pass `--loading` to [build.py](build.py) with the same pinned reference,
objects, host and archive checks as Regular tab rows. The source checks
cover [PageLoadingIndicator.swift](../../../../platforms/macos/Sources/AvenUI/PageLoadingIndicator.swift)
and the [pane placement](../../../../platforms/macos/Sources/AvenUI/SplitBoard.swift)
on main. The reference instantiates the original PageStatusControls
with an empty accessory. The [other side](../../src/loading_capture.rs)
retains a single Eidos loading ring for the duration of the capture.
Neither side opens a browser or performs navigation.

Use the binaries in `.local/visual-loading-mac` with the same bundled
resources and hidden guest protocol. Expect a 320 by 180 pane with
20% and 85% progress in light and dark appearance. Both sides use a
black pane in light appearance and a white pane in dark appearance.
Mid-gray reference samples shifted under the guest color profile.
The checks require a solid pane, visible badge and distinct arc coverage.
Compare the entire original viewport. Require four
`PASS captured 4 synthetic loading frames` results, four manifests,
the required matrix and sixteen raw captures across both repeats.
Do not accept a static capture as evidence of animation or input.

## Empty Downloads body · QUI-859

Use the host build command above with `--empty-downloads`. Supply the
clean main checkout at `48abdcf50f0ff49f33fb8b2fcd38b3270ad49a22`, its
verified AvenUI debug objects, release Custos archive and pinned
LoricaPreferences `144896ff7fdbbe112af0459f66498be76d86002c`. Use the
same clean Eidos #65 tree as the preset check. Verify the candidate
Settings probe archive exports `aven_download_empty_probe_create`.
The bounded output slot is `.local/visual-empty-downloads-mac` with
`ProfileReference` and `ProfileMounted`.

First-party source review on 2 January 2027 used main
[LibraryView.swift](../../../../platforms/macos/Sources/AvenUI/LibraryView.swift)
and [DownloadViews.swift](../../../../platforms/macos/Sources/AvenUI/DownloadViews.swift).
The builder verifies both files and forms a temporary reference from
LibraryView lines 81–91, 96–98 and 104–116. Those bytes have SHA-256
`248ff15af841d6c2c069b165855589b7698acea4f7b7cf60996d470284009c73`.
The wrapper fixes the section to Downloads, retaining the original layout,
prompt, search field, Filter menu and real DownloadList. It excludes the
section switch, other cases and outer navigation rail. Original sources
remain untouched. The reference uses a new synthetic Work profile, unique
pasteboard, temporary state and empty download index per frame, with no
engine or download file watcher. The store can still reconcile its empty
index asynchronously. The collector checks for an empty query, no rows,
no failure, no selection, no previews or pages before and after capture.

Use the disposable guest procedure above. Stage the verified
`Aven_AvenKit.bundle` for both programs and `AvenIcons.ttf` and `LICENSE`
for the candidate. The candidate receives the [empty snapshot](../../src/download_filter.rs)
with the shared search field, a compact 16-point Filter template and a bold
48-point empty icon. It requires the Mac prompt and accessible name
`Search Downloads…`. No editor or menu interaction is performed.

Each independent run produces two 420 × 400 point viewports,
`light-420-empty.raw` and `dark-420-empty.raw`, and one manifest.
Use the same reference, candidate, candidate repeat and reference repeat
sequence and strict paired comparison above. Require the
`PASS captured 2 empty Downloads body frames` message per run.
Both sides check window focus, pointer exclusion, visible controls or
scroll viewport, opaque output and separate header and empty content ink.
All pixels remain in the comparison, including unused space and any layout
differences. This covers the resting Downloads body only. Populated rows,
loading, menus, search editing and the complete Library remain outside it.

## Regular sidebar footer · QUI-871

Use the regular tab build inputs and replace `--regular-tab` with `--footer`.
The output slot is `.local/visual-footer-mac` with the same `ProfileReference`
and `ProfileMounted` binaries. Use the isolated guest procedure and repeat
sequence above. Supply the verified AvenKit bundle to both executables and
AvenIcons.ttf plus its LICENSE to the candidate. The candidate preflights
the 84 Space presets, Books and plus before registering native templates.
It checks the image, tint and accessibility of each mounted icon.

The original footer review used `271a93bc` on 2 January 2027. Use `48abdcf50f0ff49f33fb8b2fcd38b3270ad49a22` for new comparisons.
The reference uses the hash-checked [AvenView](../../../../platforms/macos/Sources/AvenUI/AvenView.swift)
displayed Space helper, footer, Downloads button and regular Create New menu
with the original SidebarFooter, DownloadButton and SpaceIcon. It excludes
the tab-only branch. The harness supplies idle state and rejects selection
and editing requests. It uses temporary synthetic storage, a unique pasteboard,
no engine, no active downloads and no file monitor. The candidate mounts
[FooterView](../../src/footer.rs) with the same two Spaces.

Each run writes eight complete opaque 320 × 44 frames at 1×, ordered light
then dark, each with left-work, left-home, right-work and right-home states.
For example, the first raw frame is `light-320-left-work.raw`. Check
`PASS captured 8 synthetic sidebar footer frames` and the manifest. The
collector requires visible ink in all four control regions, checks selection
and docking, and saves every pixel without masking. This covers resting
appearance only. Pointer, keyboard, menus, transfers and scrolling are outside
this comparison.
