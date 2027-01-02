"""Stage an isolated copy of the Aven build guard. Does not edit shell or agent configuration."""

import argparse
import json
import os
import shlex
import subprocess
import sys
import tempfile
from pathlib import Path

import build_guard
import build_sessions as sessions

FILES = (
    "build_sessions",
    "build_guard",
    "chromium_host",
    "chromium_metadata",
    "linux_run",
    "refresh_chromium",
    "engine",
    "release_plan",
    "release_flow",
)
HOME = Path.home() / ".local/share/aven-build-guard"


def stage(root, destination, revision):
    """Never source an agent worktree or dynamically evaluate the invoked command."""
    common = sessions.common(root)
    destination.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    sessions.identity(destination.parent)
    sessions.require(not os.path.lexists(destination), "Destination exists. Inspect the existing installation first.")
    with tempfile.TemporaryDirectory(dir=destination.parent) as folder:
        temp = Path(folder)
        (temp / "tools").mkdir()
        (temp / "bin").mkdir()
        (temp / "checkout").write_text(str(common) + "\n")
        (temp / "revision").write_text(revision + "\n")
        adapters = {name for group in build_guard.ADAPTERS.values() for name in group}
        for file in ["tools/build_guard.zsh", *(f"tools/{name}.py" for name in FILES), *sorted(adapters)]:
            (temp / file).parent.mkdir(exist_ok=True)
            data = subprocess.check_output(["git", "-C", root, "show", f"{revision}:{file}"])
            (temp / file).write_bytes(data)
        for name in (*build_guard.TOOLS, "aven-build", "hook"):
            tool = temp / ("hook" if name == "hook" else f"bin/{name}")
            argv = [sys.executable, "-I", "-B", "-S", str(destination / "tools/build_guard.py"), name]
            tool.write_text("#!/bin/sh\nexec " + shlex.join(argv) + ' "$@"\n')
            tool.chmod(0o700)
        command = {"type": "command", "command": shlex.quote(str(destination / "hook")), "timeout": 5}
        config = {"hooks": {"PreToolUse": [{"matcher": "Bash", "hooks": [command]}]}}
        (temp / "hooks.json").write_text(json.dumps(config, indent=2) + "\n")
        temp.rename(destination)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--revision", required=True, help="Exact reviewed commit present on fetched origin/main")
    args = parser.parse_args()
    root = sessions.ROOT
    if len(args.revision) != 40 or any(c not in "0123456789abcdef" for c in args.revision):
        parser.error("Expected an exact commit")
    subprocess.run(["git", "-C", root, "merge-base", "--is-ancestor", args.revision, "origin/main"], check=True)
    stage(root, HOME, args.revision)
    print(f"Staged {args.revision} in {HOME}. See docs/BUILD_SESSIONS.md for activation.")


if __name__ == "__main__":
    main()
