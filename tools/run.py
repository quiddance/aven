#!/usr/bin/env python3
"""Run a local development app with its own browser data directory."""

import os
import sys
from pathlib import Path

root = Path(__file__).resolve().parents[1]
app = Path(sys.argv[1]).resolve()
executable = app / "Contents/MacOS/Aven"
arguments = sys.argv[2:]
if any(argument.split("=", 1)[0] == "--aven-enable-widevine" for argument in arguments):
    raise SystemExit("Widevine is unavailable until licensed provisioning is configured.")
os.environ.setdefault("AVEN_WORKSPACE_PATH", str(root / ".local/aven-workspace.json"))
os.execv(
    executable,
    [
        str(executable),
        "--no-first-run",
        "--no-default-browser-check",
        "--no-startup-window",
        "--disable-sync",
        "--disable-background-networking",
        "--disable-features=OptimizationGuideModelDownloading,OnDeviceModel",
        f"--user-data-dir={root / '.local/aven-data'}",
        *arguments,
        "about:blank",
    ],
)
