# QUI-508 · Historical Windows fixture diagnostic

On 30 December 2026, all **12 source checks passed** once against 13 archived files from `7c029ea424a04be1c28da551207d1f97ec35f676` (QUI-363). Python 3.9.6 reported 0.023 s, exit 0, no failures, errors or skips. Download hover passed 1 test covering eight helper pins. Tab drag passed 11 tests including the in-memory fixture handler and binding checks. The temporary directory was removed and its absence verified.

The two Python tests, hover runner and tab drag leaf match the bytes at reference `298ad26080085946c9f5ad8f188fbbea3ff894d0`. **The four original failed subchecks remain failed.** The hover runner pins older Linux seed support (changed in `12a62728`), Windows feature helpers (`de6ea531`) and the library server (`78f69648`). Tab drag also pins that older feature helper. Historical consistency explains the failures without establishing current Windows behavior. Preserve the newer ownership, empty-Space and native file acceptance coverage. No Windows executable, browser, physical gesture or VM was exercised.

Additional static comparisons at the reference found four stale helper pins in `pinned_command_bar.ps1` (main, fixtureModule, featureSource, caseServer). Each of `pinned_command_bar_motion.ps1`, `pinned_live_resize.ps1` and `pinned_titlebar.ps1` mismatches those four plus inputSource and childFixture. No checksum or assertion was changed.

## Blocked current-source runs

The maintainer confirmed on 30 December 2026 that every E2E file must stay byte-identical, including the helper pins. Record these blockers against the current reference. The historical source checks below provide no substitute for a browser run.

| Witness | Status on the reference |
| --- | --- |
| Download hover | Blocked by three helper mismatches. The source test failed three subchecks. |
| Physical tab drag | Blocked by the feature helper mismatch and missing qualified dispatch. The source test failed one subcheck. |
| Command bar | Blocked by four mismatches found during static review. |
| Command bar motion, live resize and titlebar | Each blocked by six mismatches found during static review. |

These findings concern the listed witnesses. A helper used by another route does not establish that the route runs the same preflight. Require evidence for each [dispatch path](baselines.md#dispatch-gaps).

## Reproduction from the repository root

```sh
python3 -B - <<'PY'
from pathlib import Path
import io, subprocess, sys, tarfile, tempfile

rev = "7c029ea424a04be1c28da551207d1f97ec35f676"
windows = "platforms/windows/Tests/"
tests = ["download_hover_fixture_test.py", "tab_window_drag_e2e_test.py"]
helpers = [
    "pinned_download_hover.ps1", "pinned_smoke.ps1", "pinned_input.cs",
    "pinned_private_native.cs", "pinned_features.ps1", "pinned_command_bar.ps1",
    "pinned_library_fixture.py", "pinned_child_fixture.py",
    "pinned_tab_window_drag.ps1", "window_capture.cpp",
]
paths = [windows + name for name in tests + helpers] + ["platforms/linux/Tests/pinned_smoke.py"]
archive = subprocess.check_output(["git", "archive", "--format=tar", rev, "--", *paths])
with tempfile.TemporaryDirectory(prefix="qui508-fixtures-") as temp:
    root = Path(temp)
    with tarfile.open(fileobj=io.BytesIO(archive)) as tar:
        for name in paths:
            assert tar.getmember(name).isfile()
            data = tar.extractfile(name).read()
            assert data == subprocess.check_output(["git", "show", rev + ":" + name])
            target = root / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
    subprocess.run([sys.executable, "-I", "-B", "-m", "unittest", "discover",
                    "-s", windows, "-p", "*_test.py", "-v"], cwd=root, check=True)
assert not root.exists()
PY
```
