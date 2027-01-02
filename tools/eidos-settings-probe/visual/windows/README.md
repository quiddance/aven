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

Reviewed Aven main `1e654a7df75cfda617b6b91ee2bd684488b9af43` on 2 January
2027 UTC. Verify the reference inputs above against this revision for
the preset build. Use the candidate's exact [desktop Eidos pin](../../../check_desktop_components.py)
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

Pass `--presets` to `frames.py` for all four runs and use the preset main
revision above with `desktop_snapshots.py paired`. The diagnostic covers
the preset grid only. It does not exercise a real profile, the surrounding
editor, the disclosure button, the emoji controls or keyboard navigation.
