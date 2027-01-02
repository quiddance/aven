#!/bin/bash
# From the browser checkout, after a focused SwiftPM debug build. All writes stay in a disposable fixture.
set -euo pipefail
web=$(cd "${1:?Pass the aven-web checkout path}" && pwd)
cd "$(dirname "$0")/../.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
kit=platforms/macos/Sources/AvenKit
probe=$(mktemp -d "${TMPDIR:-/tmp}/aven-diagnostics.XXXXXXXX")
trap 'rm -rf "$probe"' EXIT
# SwiftPM derives the package identity from the checkout directory.
package=$(python3 - <<'PYTHON'
import json
from pathlib import Path

commands = json.loads(Path(".build/debug/description.json").read_text())["swiftCommands"]
args = next(c["otherArguments"] for c in commands.values() if c["moduleName"] == "AvenCore")
print(args[args.index("-package-name") + 1])
PYTHON
)
swiftc -O -g -emit-library -module-name AvenUI -package-name "$package" -I .build/debug/Modules \
  -module-cache-path .build/ModuleCache -parse-as-library tools/diagnostics/Probe.swift \
  "$kit"/{BrowserDiagnostics,DiagnosticStack,DiagnosticTransport}.swift \
  .build/debug/AvenCore.build/*.swift.o .build/debug/LoricaPreferences.build/*.swift.o -o "$probe/AvenUI.dylib"
swiftc -module-cache-path .build/ModuleCache tools/diagnostics/main.swift -o "$probe/driver"
registration=$(python3 tools/symbolicate_diagnostics.py "$probe/AvenUI.dylib.dSYM" \
  --register dev --binary "$probe/AvenUI.dylib")
bun tools/diagnostics/relay.mjs "$web" "$probe" "$registration"
python3 tools/symbolicate_diagnostics.py "$probe/AvenUI.dylib.dSYM" < "$probe/received.json" > "$probe/frames"
grep -E 'BrowserDiagnostics|RelayProbe' "$probe/frames"
echo 'Private symbolication matched the captured stack.'
