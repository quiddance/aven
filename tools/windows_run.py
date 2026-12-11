#!/usr/bin/env python3
"""Open the installed Windows Aven browser without building or replacing it."""

import argparse
import platform
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LAUNCHER = ROOT / "platforms/windows/run.ps1"
PRLCTL = Path("/Applications/Parallels Desktop.app/Contents/MacOS/prlctl")
VM = "add74ad3-519a-4a1f-b94c-0e9c200637d1"
SHARED_LAUNCHER = r"\\Mac\AvenSource\platforms\windows\run.ps1"


def command(system):
    if not LAUNCHER.is_file():
        raise RuntimeError(f"Windows launcher is missing: {LAUNCHER}")
    powershell = ["powershell.exe", "-NoLogo", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File"]
    if system == "Darwin":
        if not PRLCTL.is_file():
            raise RuntimeError("Parallels Desktop is required to open the configured Windows VM")
        return [str(PRLCTL), "exec", VM, "--current-user", *powershell, SHARED_LAUNCHER]
    if system == "Windows":
        return [*powershell, str(LAUNCHER)]
    raise RuntimeError("Run this command on macOS with the configured Windows VM, or directly on Windows")


def main(argv=None):
    argparse.ArgumentParser(description=__doc__).parse_args(argv)
    try:
        return subprocess.run(command(platform.system()), check=False, timeout=30).returncode
    except subprocess.TimeoutExpired as error:
        raise RuntimeError(
            "The Windows launch request timed out. Aven may already be running; no browser shutdown or retry was requested."
        ) from error


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, RuntimeError) as error:
        print(f"Could not open Aven: {error}", file=sys.stderr)
        sys.exit(1)
