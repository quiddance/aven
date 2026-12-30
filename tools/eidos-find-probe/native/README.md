# Native consumers for the shared Find experiment

Use the exact [probe inputs and Rust archives](../README.md) from QUI-510.
These consumers create two roots in one process. Each looks up the same five
automation IDs inside each root, applies independent synthetic snapshots,
checks control state and dispatches native button actions. After one root
closes, the other must keep working. Run the consumers only in the isolated
guests. Neither should activate a window or read browser data.

The fixtures use wide synthetic dimensions to keep the provisional text
buttons visible. The checks cover native control binding and event routing.
They leave the actual Find geometry, native input methods, page focus,
VoiceOver, Narrator, motion and Chromium layers open.

## Build on a Mac

Start at the Aven worktree root with the verified sibling checkout of Eidos
at `c4344fbdeff5697b25dbb7041574ff8ac2db67b7`. Use the two target archives
built with the same inputs. Both examples use the target directory from
the [probe instructions](../README.md).

### AppKit

Run in zsh with the Xcode Swift compiler. Keep the generated module map,
header and Swift module together.

```zsh
set -e
out="$PWD/.local/mac-native"
mkdir -p "$out"
cp ../eidos/include/eidos_ui.h "$out/"
printf 'module EidosBridge { header "eidos_ui.h" export * }\n' > "$out/module.modulemap"
sources=(../eidos/backends/apple/*.swift)
xcrun swiftc -j 4 -Onone -target arm64-apple-macosx13.0 \
  -module-cache-path "$out/cache" -I "$out" \
  -Xfrontend -import-module -Xfrontend EidosBridge \
  -emit-library -static -emit-module -module-name EidosHost \
  -emit-module-path "$out/EidosHost.swiftmodule" \
  ${sources:#*/main.swift} -o "$out/libEidosHost.a"
lib="$PWD/.local/find-target/aarch64-apple-darwin/debug/libaven_find_probe.a"
xcrun swiftc -Onone -target arm64-apple-macosx13.0 \
  -module-cache-path "$out/cache" -I "$out" \
  tools/eidos-find-probe/native/FindHost.swift "$out/libEidosHost.a" "$lib" \
  -framework AppKit -o "$out/FindHost"
```

Use [the hidden Tart guest](../../../docs/CHROMIUM_UPDATES.md#run-smoke-tests-off-your-desktop).
Verify the copy's signature and digest, then run `FindHost` in the guest's
Aqua session. Require exit 0 and the AppKit success line. Preconditions must
remain enabled. This consumer creates no window. It also checks that closing
a root discards a pending intent before the next run-loop turn.

### WinUI

Use the host LLVM bin directory, extracted MSVC SDK root and pinned WinUI
providers in `EIDOS_LLVM_BIN`, `EIDOS_MSVC_ROOT` and
`EIDOS_WINUI_PROVIDERS`. Use the same ARM64 toolchain as the
[Eidos cross-builder](https://github.com/quiddance/eidos/blob/c4344fbdeff5697b25dbb7041574ff8ac2db67b7/scripts/winui.py).
Run this from a clean shell without global compiler, linker or SDK flags.

```sh
python3 -B - <<'PY'
from pathlib import Path
import sys

eidos = Path("../eidos").resolve()
sys.path.insert(0, str(eidos / "scripts"))
from winui import Arm64

tool = Arm64()
out = Path(".local/win-native").resolve()
out.mkdir(parents=True, exist_ok=True)
back = eidos / "backends/windows"
includes = [back, eidos / "include", eidos / "scripts"]
defines = ["EIDOS_HOST_STATIC", "EIDOS_EXTERNAL_HOST"]
source = Path("tools/eidos-find-probe/native/find_host.cpp").resolve()
archive = Path(".local/find-target/aarch64-pc-windows-msvc/debug/aven_find_probe.lib").resolve()
tool.compile(back / "main.cpp", out / "backend.obj", includes, defines)
tool.compile(source, out / "client.obj", includes, defines)
tool.link(out / "FindHost.exe", [out / "client.obj", out / "backend.obj", archive], console=True)
PY
```

Stage the executable with the matching ARM64 Windows App SDK 2.6.5
runtime in a disposable guest directory. Include the dependencies listed
in the application manifest, XAML and DirectComposition components,
`Microsoft.UI.Xaml.Controls.pri`, en-US XAML and Phone MUI files, and the
matching app-local MSVC runtime. Verify input digests. Run `FindHost.exe` without a console window in the guest. The WinUI
window must stay hidden. The fixture invokes automation peers directly and
limits its own lifetime to 15 seconds. Require exit 0 and the WinUI success
line. Confirm process retirement before deleting either guest's test copies.

## Initial verification

On 30 December 2026 the AppKit consumer passed in the hidden Apple silicon
guest. The first Windows ARM64 stage with a partial runtime failed during
dispatch. A diagnostic build reported `0x80040111`. With all 53 runtime files
the checks reached their success line, but forced process exit failed with
`0xC0000409`. The final consumer closes its window, requests explicit WinUI
shutdown and verifies completion after the dispatcher returns. That build
passed and exited 0. Those initial runs used Eidos draft #4 at `aa890416`. The commands above now target draft #13. Neither
consumer exercises Chromium or proves the application's shutdown behavior.

## Sources

Based on Aven's Find probe at `a9c93b4b` and Eidos's
[AppKit example](https://github.com/quiddance/eidos/blob/c4344fbdeff5697b25dbb7041574ff8ac2db67b7/scripts/EmbeddedCheck.swift)
and [WinUI example](https://github.com/quiddance/eidos/blob/c4344fbdeff5697b25dbb7041574ff8ac2db67b7/scripts/check-windows-embedded.cpp),
reviewed on 30 December 2026. The checks use synthetic controls in Aven's
[AppKit](FindHost.swift) and [WinUI](find_host.cpp) consumers.

The unchanged WinUI consumer and all eight Rust tests passed on Windows
ARM64 against draft #5. The Mac host built both targets. A guest transport
error occurred before one Windows launch. Confirmed the test process and
staging directory were absent before dispatching it. This check still leaves
live WinUI selection, IME handling and accessibility traversal open.

## Queued actions across documents

For the [windowless AppKit check](FindIntent.swift) with
[query revisions](../README.md#optional-query-revisions), use the AppKit
commands above with a clean [Eidos #16](https://github.com/quiddance/eidos/pull/16)
checkout at `51130b8ad168589a6e1099be2fe72863c9c02ab7` instead of #13.
Build the default Rust probe against that same checkout. Target
`arm64-apple-macosx14.0` for both Swift commands, replace `FindHost.swift`
with `FindIntent.swift` and name the output `FindIntent`. Verify with
`codesign --verify --strict "$out/FindIntent"` and compare the SHA-256
before and after transfer. In the isolated guest only, run
`./FindIntent --guest-intent`. Require exit 0 and both success lines.

On 31 December 2026 the host build at Aven base `046209d8` reused the
matching #16 EidosHost module, header and static library. The signed
executable had SHA-256
`84b63e7350489100d2f3e1e596c6241cc02caca5eba43c285aa64fbbaaf76c14`.
This records compilation and signature verification only.

The check retains the generation-only sequence below. It then changes
only the query revision from UInt64 maximum minus one to maximum, then
only the generation across the same boundary. Each replacement must keep
the same root, Next button and editor while showing the replacement text.
[EidosHost](https://github.com/quiddance/eidos/blob/51130b8ad168589a6e1099be2fe72863c9c02ab7/backends/apple/EidosHost.swift#L1102-L1107)
queues a copy on the main thread. Before draining, require no callback.
After draining, require exactly the previous click's original tags, then
a fresh click with exactly the current tags. The comparison is a fixture
assertion for one sender. It does not route browser commands, identify
other roots, or prove delivery after shutdown.

On 31 December 2026, with Aven base `07cbaa63` and Eidos `524012f7`, the
AppKit guest queued Next on generation 1, changed the document and field
before draining the queue, rejected the delayed action, then accepted Next
from generation 2. Both clicks used the same native button.

A temporary hidden WinUI consumer at the same revisions invoked Next via
the button automation peer, confirmed the native click, switched to generation
2 on the same editor and rejected the delivered generation 1 payload.
Close carried generation 2. Disposing the root after one more Next click
suppressed that delivery through a sibling callback and a low-priority
dispatcher turn. Filtering stale generations is the receiving host's job.
Neither check used physical input or a real page.

On 31 December 2026 the signed AppKit receiver built at Aven `046209d8`
against clean Eidos #16 passed both checks in the isolated guest. It
rejected old clicks after a same-document query replacement and a
document change. It accepted the new clicks, including at the maximum
unsigned 64-bit revision and generation. The executable SHA-256 was
`84b63e7350489100d2f3e1e596c6241cc02caca5eba43c285aa64fbbaaf76c14`.

### WinUI delayed delivery · QUI-511

Run the [WinUI commands](#winui) with the clean Eidos #16 revision above
for the backend, headers and default-feature Rust archive. Build the archive
on macOS with the same Windows ARM64 SDK and linker as the native host.

```sh
CARGO_TARGET_DIR="$PWD/.local/find-target" cargo build --offline --locked \
  --lib --target aarch64-pc-windows-msvc --manifest-path tools/eidos-find-probe/Cargo.toml
```

Require both success lines from [FindHost](find_host.cpp) in the isolated
Windows guest. After the two-root checks, the surviving root exercises the
same three transitions as [FindIntent.swift](FindIntent.swift). A native
Click must occur exactly once before replacement. The callback must still
be pending after applying the new query to the same editor and Next button.
On the next low-priority dispatcher turn, the fixture requires delivery
with the old tags and counts it as stale. It then invokes Next again and
requires one accepted action carrying the current tags. The fixture compares
the entire serialized action, including key order and decimal number tokens,
so adjacent unsigned 64-bit values stay distinct. These assertions cover
one synthetic receiver. Browser command routing and real input remain open.

On 31 December 2026 the hidden Windows ARM64 guest passed both sequences
at Aven base `6a2a599e` with Eidos #16. Three stale and three current actions
arrived on the surviving root. The process exited with status 0 without
activating the window. Executable SHA-256
`fd3e20271e2faaed6735a54009b61f6b3b695584411131fc5d7ec4fb90835ca0`.
