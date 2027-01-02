"""Reject new unregistered local compiler entry points in the CI plan."""

import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

# These adapters own the lifecycle of each invocation. Count matched commands
# so adding a raw build to an existing adapter also requires an explicit review.
REGISTERED = {
    # Disposable sessions and native tests with a dependent link step.
    "tools/build_sessions.py": 3,
    "tools/check_desktop_components.py": 4,
    "tools/eidos-find-probe/browser/mac.py": 3,
    "tools/build_modules.py": 3,
    "tools/folio-eidos/build.sh": 1,
    "tools/folio-eidos/check.sh": 5,
    "tools/folio_build.py": 2,
    "platforms/windows/Tests/lorica_test_host.py": 1,
    # Retained products, cross-builds and isolated distribution workers.
    "platforms/desktop/build.py": 2,
    "platforms/desktop/build_windows_adblock.py": 1,
    "tools/engine.py": 15,
    "tools/macos_run.py": 2,
    "tools/preview.py": 2,
    "tools/ci_swift.py": 3,
    "tools/linux_engine_client.py": 2,
    "tools/relink_macos.py": 2,
    "tools/windows_folio.py": 1,
    "tools/windows_custos.py": 1,
    "tools/intel_ci.py": 1,
}
COMMAND = re.compile(
    r"""(?<![\w.-])(?:cargo(?:\.exe)?["')]?(?:\s*,\s*(?:f?["']\+[^,\n]+,\s*)?["']|\s+(?:\+\S+\s+)?)"""
    r"""(?:build|test|check|clippy|run|rustc|bench|doc|install|clean|b|t|c|r)\b"""
    r"""|swift["']?(?:\s*,\s*["']|\s+)(?:build|test|run|package)\b"""
    r"""|gn["']?(?:\s*,\s*["']|\s+)gen\b"""
    r"""|(?:autoninja|ninja|siso|gclient)["']?(?:\s*,\s*["']|\s+)(?:-C|sync|ninja|chrome)\b)"""
)
EXTENSIONS = {".py", ".sh", ".zsh", ".bash", ".ps1", ".cmd", ".bat", ".js", ".mjs", ".ts", ".rb", ".mk", ".command"}


def inventory():
    paths = subprocess.check_output(["git", "ls-files", "-z"], cwd=ROOT, text=True)
    for name in paths.split("\0"):
        path = Path(name)
        if path.name not in ("Makefile", "Justfile") and path.suffix not in EXTENSIONS:
            continue
        if name.startswith("tools/tests/") or name == "tools/check_build_policy.py":
            continue
        if (ROOT / path).is_symlink():
            raise ValueError(f"Review linked script before execution: {path}")
        data = (ROOT / path).read_text()
        count = len(COMMAND.findall(data))
        if count:
            yield name, count


def main():
    new = False
    for name, count in inventory():
        if count > REGISTERED.get(name, 0):
            print(f"{name}: {count} compiler calls. Route through a managed adapter and review its registration.")
            new = True
    return int(new)


if __name__ == "__main__":
    sys.exit(main())
