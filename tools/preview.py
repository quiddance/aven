#!/usr/bin/env python3
"""Build the explicitly engine-free native interface preview."""

import os
import plistlib
import shutil
import subprocess
from pathlib import Path

import build_sessions
from engine import AVEN_VERSION, build_canvas, build_custos, stage_swift_resources

root = Path(__file__).resolve().parents[1]
build = root / ".local/swift-build"
os.environ["PATH"] = build_sessions.managed_path()
build_custos()
build_canvas()
subprocess.run(["swift", "build", "--scratch-path", str(build), "--product", "AvenPreview"], cwd=root, check=True)
binary = Path(
    subprocess.check_output(
        ["swift", "build", "--scratch-path", str(build), "--show-bin-path"], cwd=root, text=True
    ).strip()
)
app = root / ".local/AvenPreview.app"
contents = app / "Contents"
(contents / "MacOS").mkdir(parents=True, exist_ok=True)
(contents / "Resources").mkdir(exist_ok=True)
shutil.copy2(root / "assets/aven-icon/fold/ivory.icns", contents / "Resources/app.icns")
stage_swift_resources(binary, app)
temporary = contents / "MacOS/.AvenPreview-next"
shutil.copy2(binary / "AvenPreview", temporary)
os.replace(temporary, contents / "MacOS/AvenPreview")
with (contents / "Info.plist").open("wb") as stream:
    plistlib.dump(
        {
            "CFBundleExecutable": "AvenPreview",
            "CFBundleIdentifier": "dev.aven.preview",
            "CFBundleName": "Aven Preview",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": AVEN_VERSION,
            "CFBundleVersion": AVEN_VERSION,
            "NSHumanReadableCopyright": "Copyright © 2026 Quiddance, LLC. All rights reserved.",
            "AvenDevelopmentBuild": True,
            "CFBundleIconFile": "app.icns",
            "LSMinimumSystemVersion": "14.0",
            "NSHighResolutionCapable": True,
        },
        stream,
    )
print(app)
