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
including window and token. A zero-byte snapshot revokes the final action
before delivery. The probe checks the delayed bytes and requires the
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
