# Windows Profiles header and icon preset captures

[Capture.cpp](Capture.cpp) is a hidden, synthetic raster collector. It reads
only its own WinUI grid with `RenderTargetBitmap`. Run each side in a fresh
process inside the isolated Windows ARM64 guest with the same runtime,
normal contrast and 100% scaling. Keep stdout binary and stderr separate.
It never opens the menu or picker, requests focus, activates a window or
loads a browser profile. [WinFixture.h](../../../eidos-find-probe/native/WinFixture.h)
supplies the visibility and activation checks, dispatcher and watchdog.
The default build collects the QUI-764 header. The separate
[QUI-792 preset build](#icon-preset-viewport--qui-792) uses the same guards.

## Reference and scope

Reviewed Aven main `430a586276f1b90307ed8b6689ffbeac2e9a637b` and the
candidate base `c5f8a3cd` on 1 January 2027 UTC. Verify all reference inputs
against that main commit before compiling, including WinUI, its Chromium
bridge headers, desktop icons and prototype headers, and the font assets.
The reference instantiates [ProfileSettings](../../../../platforms/windows/WinUI/ProfileSettings.h)
with a read-only synthetic callback, calls `Refresh`, and mounts its real
`header()`. The supplied ComboBox has the configuration from
[SettingsWindow](../../../../platforms/windows/WinUI/SettingsWindow.h)
`MakeProfilePicker` and `Build`. Production `UpdateSettingsProfileOptions`
builds the items, including the default icon. The candidate supplies the
[shared picker](../../../../platforms/desktop/settings-view/src/profile_picker.rs)
through the embedded Eidos backend. It currently supplies label-only
options. Both sides use Aven’s `SettingsBackground()`. This isolates the
header from the sidebar, page margins, real Settings window and browser.
It cannot establish popup, keyboard, accessibility or live Settings parity.

## Host build inputs

Use the macOS cross-build route and guard checks from the
[Find collector](../../../eidos-find-probe/visual/windows/build.py), with
Eidos `b27be02597a8a21a4121d8069963acea2cf392b8`. Use the fixed scratch
slot allocated for this task. Compile Eidos `backends/windows/main.cpp`
and this collector with `winui.Arm64.compile`, `EIDOS_HOST_STATIC` and
`EIDOS_EXTERNAL_HOST`. Include the verified Aven `platforms/windows/WinUI`,
`tools/eidos-find-probe/native`,
and Eidos `backends/windows`, `include` and `scripts`. The adjacent
`../ProfileCapture.h` must
declare the C factory `aven_profile_capture_create(platform,width,height)`.
Use `Arm64.link` with both objects, the matching synthetic ARM64 static library
and `console=True`. Record hashes of the inputs and executable. Stage only
the collector, app-local runtime, matching controls PRI and AvenIcons.ttf
with its license. The collector checks the default glyph in the staged file.
No Chromium build, AvenCore DLL or font installation is needed.

## Output

Both captures include the same 20-unit section spacing above and below the
176-unit viewport. The outer width includes the Settings header margins of
24 and 26, preserving a 560 or 460 unit content width and all edge pixels. Preserve overdraw and compare the entire background.

Use `--main` and `--candidate`. Each writes eight frames in this order.

1. Light then dark.
2. Within each theme, 610 then 510 logical units wide, always 216 high.
3. Within each size, Work (index 0, two Spaces) then Personal (index 1,
   zero Spaces). The same header receives both selections via synthetic
   snapshots. The candidate receives the single ASCII byte `0` or `1`.

Each frame starts with an ASCII line terminated by LF.

```text
OSVERSION LANGUAGE normal MOTION 100 SIDE THEME INDEX WIDTH 216
```

MOTION is `normal` or `reduced`, SIDE is `main` or `candidate` and THEME
is `light` or `dark`. Exactly WIDTH × 216 × 4 packed premultiplied BGRA
bytes follow immediately, without a trailing separator. Require matching
environment fields across both streams, the exact sequence and lengths,
EOF, exit code zero and `PASS: hidden WinUI Profiles capture` on stderr.
Discard partial or inconsistent runs. Compare unmodified frames and
record observed differences before drawing any parity conclusions.

After checking the exit status and PASS marker for all four runs, use
[frames.py](frames.py) to validate and package their original streams.
Use different basenames for the runs. Supply the recorded hashes from the
guest and the revision that built the executable. Run with Python 3.13+.

    python3 frames.py NEW_DIR --build EXE_SHA256 --candidate-revision FULL_SHA \
      --ref1 MAIN_PATH SHA256 --cand1 CANDIDATE_PATH SHA256 \
      --ref2 MAIN_REPEAT_PATH SHA256 --cand2 CANDIDATE_REPEAT_PATH SHA256

Then run [desktop_snapshots.py paired](../../../desktop_snapshots.py)
with the generated required.json, ref1, cand1, ref2 and cand2, the printed
ref1 manifest hash and both pinned revisions. The shared executable digest
is expected. The two modes mount different controls.

## Icon preset viewport · QUI-792

Use Aven main `48abdcf50f0ff49f33fb8b2fcd38b3270ad49a22` for new captures.
The Armour catalog supersedes the artwork reviewed at `4c7d4e1c`.
Verify the clean candidate against the exact new main before building.
Require no differences in `platforms/windows/WinUI`, `platforms/windows/chromium/*.h`,
`platforms/desktop/prototype`, `platforms/desktop/icons` and `assets/icons`.
Record both revisions with the executable and input digests. Use the candidate's exact [desktop Eidos pin](../../../check_desktop_components.py)
and define `AVEN_PRESET_CAPTURE` when compiling `Capture.cpp`. Keep
`--main` and `--candidate` as the two executable modes.

The reference creates the real [IconPicker](../../../../platforms/windows/WinUI/IconPicker.h)
with a synthetic catalog key. It removes only the sibling emoji and reset
footer from the exposed StackPanel before mounting. The preset viewport,
selection, artwork and loaded handler remain intact. The candidate uses
`aven_preset_capture_create(2, width, 190)` and one ASCII snapshot byte.
Both sides mount fresh controls for every selection. Each side reveals
its own selection without forcing the scroll offsets to match.

Use the same wire format and environment checks as the header build.
Require exit code zero and `PASS: hidden WinUI preset capture` on stderr.
Collect eight frames in light then dark, each at 462 then 410 units wide,
with Circle (byte `0`, preset 0) then Person (byte `1`, preset 32).
The full 216-unit raster includes 25 units on either side of the 412 or
360 unit viewport and 13 above and below. The collector checks all catalog
glyphs, one selected and fully visible tile, and nonuniform pixels inside
that tile. This last check rejects blank artwork. It does not prove correct
rendering. Compare every original pixel, including the margins and scrollbar.

For the four fresh streams add
`--presets --preset-reference 48abdcf50f0ff49f33fb8b2fcd38b3270ad49a22`
to the `frames.py` command above. Use that same reference with
`desktop_snapshots.py paired --main-revision` and the actual distinct
candidate revision. The raw streams carry no source revision. Verify the
build receipt and stream digests before packaging. For historical
`1e654a7d` streams retain the original `--presets` invocation. Never assign
the new reference to historical captures. For pre-Armour presets use
`--preset-reference 4c7d4e1cc79047bea07133dc43fdff39b64df176`.

For **every fresh New Tab, regular tab, Downloads and footer capture** below,
include `--sidebar-reference 48abdcf50f0ff49f33fb8b2fcd38b3270ad49a22`
in the `frames.py` invocation after checking the source receipt. Leaving
it out preserves the original `271a93bc` stream identity. The raw pixels
cannot establish the revision. Keep the build receipt with each stream.

The diagnostic covers
the preset grid only. It does not exercise a real profile, the surrounding
editor, the disclosure button, the emoji controls or keyboard navigation.

## Resting New Tab row · QUI-832

Use main `48abdcf50f0ff49f33fb8b2fcd38b3270ad49a22` and a distinct
candidate. Verify the same source and font inputs as the preset comparison.
Compile [Capture.cpp](Capture.cpp) with `AVEN_NEW_TAB_CAPTURE` only as the
collector mode and the candidate’s pinned Eidos. The reference uses
[SidebarStyle::NewTabButton](../../../../platforms/windows/WinUI/SidebarStyle.h).
The candidate uses [the shared row](../../../../platforms/desktop/sidebar-view/src/new_tab.rs)
via `aven_new_tab_capture_create(2, width)`. Both use the opaque untinted
surface from [BrowserBackground](../../../../platforms/windows/WinUI/BrowserBackground.h).

Run `--main` and `--candidate` twice each with the same hidden guest guards.
Require exit zero and `PASS: hidden WinUI New Tab capture` on stderr for
every run. Each stream contains four complete BGRA rows at index 0,
300 then 244 wide in light mode, then the same widths in dark mode.
The height field and raster height are both 36. Keep every pixel.

Add `--new-tab` to the four-stream `frames.py` command above. Use the
same main revision with `desktop_snapshots.py paired`. Each run contains
`light-300-resting.raw`, `light-244-resting.raw`, `dark-300-resting.raw`
and `dark-244-resting.raw` alongside its manifest. This checks the resting
row only, excluding hover, focus, shortcut help and command execution.

## Settled regular tab · QUI-839

Use the same verified main `48abdcf50f0ff49f33fb8b2fcd38b3270ad49a22`,
opaque background, guarded guest and four-run procedure as New Tab.
Compile with only `AVEN_REGULAR_TAB_CAPTURE` as the collector mode.
The existing friend seam in [SidebarSpaces](../../../../platforms/windows/WinUI/SidebarSpaces.h)
creates its real noninteractive regular row and refreshes it without
animation. The native row takes a title and icon, with no URL field.
For Example at `https://example.test/`, leave the icon empty and provide
no saved or live favicon. Preserve the native globe and the transparent
Close button. The candidate mounts `aven_regular_tab_capture_create(2, width, index)`.

Require exit zero and `PASS: hidden WinUI regular tab capture` for each
stream. Keep all twelve 37-high rows in order, light then dark, 300 then
244 wide within each theme, then inactive (0), active (1) and inactive
in the tab selection (2) at each width. Use `frames.py --regular-tab`
with the same four-stream arguments and compare the full rasters.
These captures exclude hover, keyboard focus, Quick View and interaction.

## Empty Library Downloads panel · QUI-859

Use the verified main `48abdcf50f0ff49f33fb8b2fcd38b3270ad49a22` and
a candidate including the shared empty Downloads probe and the search
placeholder ellipsis. Follow the same host cross-build, font verification
and hidden guest procedure as QUI-839. Define only
`AVEN_EMPTY_DOWNLOADS_CAPTURE` as the collector mode. Keep the relative
path to [DownloadProbe.h](../../native/DownloadProbe.h) intact.

The reference mounts the actual [LibraryView](../../../../platforms/windows/WinUI/LibraryView.h)
Downloads panel with the empty search prompt, filter and settled empty
results. The owner remains alive during rendering. The sibling rail and
preview are outside the panel. No Library opening, focus request or browser
service is involved. The candidate uses `aven_download_empty_probe_create`
for Windows and the fixed `empty` snapshot. Both panels use the same opaque
untinted background.

Run `--main` and `--candidate` twice each. Require exit zero and
`PASS: hidden WinUI empty Downloads capture` on stderr for every stream.
Each must contain two fresh 420 × 400 panels at index 0, light then dark.
Add `--empty-downloads` to the four-stream `frames.py` command above for
`light-420-empty.raw` and `dark-420-empty.raw`. Compare all pixels with
`desktop_snapshots.py paired`. This comparison covers the idle empty panel
only, excluding interaction, populated results and transfers.

## Regular sidebar footer · QUI-871

Use verified main `48abdcf50f0ff49f33fb8b2fcd38b3270ad49a22` and the
QUI-839 cross-build and hidden guest procedure. Define only
`AVEN_FOOTER_CAPTURE` as the collector mode. Include
`../FooterCapture.h` from the candidate and link its matching
`aven_footer_capture_create(2, state)` fixture. No snapshot is needed.
The native reference uses [SidebarSpaces](../../../../platforms/windows/WinUI/SidebarSpaces.h)
with two synthetic Spaces and the idle [DownloadViews](../../../../platforms/windows/WinUI/DownloadViews.h)
button. Both owners live until the unmount. There are no transfers,
browser, popup, scrolling or input in these captures.

Run `--main` and `--candidate` twice each and require exit zero and
`PASS: hidden WinUI footer capture` on stderr. Keep all eight fresh
320 × 52 rasters at 100% scale, light then dark. Both surfaces include
the [AvenView](../../../../platforms/windows/WinUI/AvenView.h) footer
Border with its 52-unit minimum height. Center the original 44-unit
candidate within that row. The reference keeps its native 36-unit grid
and 8-unit bottom margin. All four buttons start at y = 8. Keep the full
reserved area, including any visible overflow within it. In each theme, states
0 through 3 are left Work, left Home, right Work and right Home. The
dock side changes the outer actions. The selected Space changes in place
between the two positions in the middle. Pass `--footer` to the four-stream
`frames.py` command above and compare every pixel via
`desktop_snapshots.py paired`. Both collectors require the idle Books FontIcon at 19 DIPs.
The candidate also checks that it cannot receive focus or pointer input.
