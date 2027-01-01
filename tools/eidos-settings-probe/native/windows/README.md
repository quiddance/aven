# Windows Settings host probe · QUI-573

The [workspace probe](workspace.md) uses the same hidden host for Space disclosure, Recent Downloads and the Library.

This standalone fixture creates two Settings roots in one hidden, unactivated
WinUI window. It checks that empty roots populate independently, including a
disabled sibling. It reads each button's visual-tree order, visibility,
enabled state, automation name and selected item status. General has a Back
button in the synthetic detail state. The App Icon selection removes Back.

The fixture invokes button automation peers directly and checks the exact
window, session, revision and action on deferred callbacks. It counts a delayed
Back after replacement and a deferred selection after retirement as stale.
It checks rejection of old, equal and foreign frames, a newer explicit clear,
recovery and continued delivery after sibling disposal. A rejected snapshot
alone does not establish that controls disappeared.

The probe uses fixed English labels and synthetic owners. It does not run
the Swift coordinator, open browser Settings, edit preferences or test search,
layout, physical input, focus, Narrator, or the UI Automation SelectionItem
pattern. Selected state here means WinUI AutomationProperties.ItemStatus.
No product or E2E target includes this consumer.

## Cross-build

Follow the [archive instructions](../../README.md) on the Mac. Use the clean
pinned Eidos sibling and verify the archive digest against the producer before
and after linking. Use the same three SDK environment variables and clean shell
as the [WinUI Find fixture](../../../eidos-find-probe/native/README.md#winui).
From the Aven root, reserve a fresh output directory in the bounded test slot.

```sh
python3 -B - <<'PY'
import os
import sys
from pathlib import Path

root = Path.cwd()
eidos = (root.parent / "eidos").resolve(strict=True)
sys.path.insert(0, str(eidos / "scripts"))
from winui import Arm64

archive = (root / ".local/settings-target/aarch64-pc-windows-msvc/debug/aven_settings_probe.lib").resolve(strict=True)
out = root / ".local/settings-win"
out.mkdir(mode=0o700, parents=True)
os.chdir(out)
os.environ["TMPDIR"] = str(out)
tool = Arm64()
backend = eidos / "backends/windows"
includes = [backend, eidos / "include", eidos / "scripts", root / "tools/eidos-find-probe/native"]
defines = ["EIDOS_HOST_STATIC", "EIDOS_EXTERNAL_HOST"]
source = root / "tools/eidos-settings-probe/native/windows/SettingsHost.cpp"
tool.compile(backend / "main.cpp", out / "backend.obj", includes, defines)
tool.compile(source, out / "client.obj", includes, defines)
tool.link(out / "SettingsHost.exe", [out / "client.obj", out / "backend.obj", archive], console=True)
PY
```

Stage SettingsHost.exe with the same complete ARM64 Windows App SDK 2.6.5
and MSVC runtime as the Find fixture. Check the staged digests and run the
executable without arguments or a console window in the isolated Windows
guest. Require exit 0 and this stderr line after dispatcher shutdown.

```text
PASS: two hidden WinUI Settings roots, names, selection, routing, retirement and recovery
```

Confirm process retirement before removing test copies.

## Sources

On 31 December 2026 the host cross-build used Aven `71d9a2b0` and the matching
read-only Windows archive with SHA-256
`2ed2992cb2852798edac28948ff9b43964dbb0e4d1fa11e01aad7a147e37b169`.
The [Windows fixture data](../../../../platforms/desktop/settings-view/tests/fixtures/navigation-v1.json),
[Settings factory](../../src/lib.rs), [WinUI fixture](../../../eidos-find-probe/native/WinFixture.h)
and [Eidos #26 backend](https://github.com/quiddance/eidos/blob/511fc14368bb1be5459189e08f09a102ff529f39/backends/windows/main.cpp)
supply the expected labels, protocol, lifecycle and accessibility mapping.
Cross-compilation alone does not establish guest behavior.

## Guest verification · 31 December 2026

The hidden Windows ARM64 guest ran the probe from Aven `a667a529`
(executable SHA-256
`eeacb4c781fa3cf5218014bff7cdc3df2c7940c31eabe4accd5e5cd623f0d244`).
The first transport attempt returned 255 with no execution evidence. The
driver confirmed the process and staging slot were clear before retrying.

Two subsequent runs each verified the executable and all 53 app-local runtime
files, printed the expected success line on stderr, left stdout empty and
exited with status 0. The driver confirmed process exit and retired both
guest copies and the host transfer. The host retained the verified executable.
These results cover the synthetic two-root fixture only.
