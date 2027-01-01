# Windows Profiles header capture · QUI-764

[Capture.cpp](Capture.cpp) is a hidden, synthetic raster collector. It reads
only its own WinUI grid with `RenderTargetBitmap`. Run each side in a fresh
process inside the isolated Windows ARM64 guest with the same runtime,
normal contrast and 100% scaling. Keep stdout binary and stderr separate.
It never opens the menu or picker, requests focus, activates a window or
loads a browser profile. [WinFixture.h](../../../eidos-find-probe/native/WinFixture.h)
supplies the visibility and activation checks, dispatcher and watchdog.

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
