# Hidden WinUI toolbar check · QUI-579

The [probe](ToolbarHost.cpp) mounts the Windows toolbar in a hidden WinUI
root at 600 × 100 DIP using platform 2. It checks the same address button
through five revisions. Its Automation Name changes from “example.test”
to “Not secure, example.test” on revision two and back on revision three.
HelpText changes from “Open Location” to “Connection is not secure” and
back. The tooltip stays “example.test”. The sixth revision replaces the
address with “Search or Enter URL…” and removes navigation.

The probe invokes the address, Back, Forward, Stop, Reload and the new
address through native automation peers. It checks exact queued event bytes
including window and token. A zero-byte snapshot clears the controls before the last
callback arrives. The probe checks the delayed bytes and requires the
toolbar to remain empty. It executes no browser commands. This does not
test Swift resolution, screen reader output, visible tooltips or real input.

## Reproduction

Follow the [Settings cross-build](README.md#cross-build) with the matching
combined archive. Use a fresh bounded output at `.local/toolbar-win`,
`ToolbarHost.cpp` and `ToolbarHost.exe`. Before compiling insert

```python
import subprocess

fixtures = root / "tools/eidos-settings-probe/tests/fixtures"
subprocess.run([sys.executable, "-B", source.parent / "toolbar_frames.py", fixtures, out], check=True)
includes.insert(0, out)
```

Use the same isolated ARM64 guest runtime and process checks as Settings.
Run without arguments or visible console. Require exit 0 and this stderr line.

```text
PASS: WinUI toolbar address help, navigation, retention and revocation
```

## Sources

31 December 2026. Aven `b45c8a84` address-view, nav-view, toolbar-view
and WinFixture.h, shared factory `3fffdea7`, Eidos #27 `76758d57` and
the six synthetic toolbar-native-v1.jsonl lines (file SHA-256
`84a2cf4302c202aada18e8916921b298da57bd944c21dc9c58be23381738fb18`).

## Guest evidence · 31 December 2026

Both isolated Windows ARM64 runs passed. Each verified ToolbarHost.exe
and all 53 app-local runtime files, exercised all six frames, emitted the
expected PASS line on stderr and exited with status 0 and empty stdout.
The driver confirmed process exit and retired both guest copies and the
host transfer. This verifies delayed delivery after the clear. Discarding
an expired request before browser execution remains the owner's job.

| Input | SHA-256 |
| --- | --- |
| ToolbarHost.exe from Aven `7086eb7d` | `fed5d7ee4f5857c7a5d3a74c2d05e5d88d45977ac916d985373acbbe8e3aaa2a` |
| Rust archive | `61c83aeda3d062ab56396d4a76d05cca02c48e974dd85369dc18ed3886661fc7` |
