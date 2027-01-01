"""Link synthetic Chromium contexts to the actual SDK on the build host."""

import functools
import os
import subprocess
import sys
from pathlib import Path

import links_settings_test

ROOT = Path(__file__).resolve().parents[3] / "chromium/adblock"


@functools.cache
def sdk():
    return Path(subprocess.check_output([sys.executable, ROOT / "sdk.py"], text=True).strip())


def compile_run(test, fixture, headers=None):
    subprocess.run(["cargo", "build", "--locked"], cwd=ROOT, check=True)
    target = Path(os.environ.get("CARGO_TARGET_DIR", "target"))
    output = ROOT / target / "debug"
    library = output / ("libaven_adblock.dylib" if sys.platform == "darwin" else "libaven_adblock.so")
    inputs = dict(headers or {})
    for name in ("lorica_sdk.h", "lorica_request.h", "cosmetic_renderer.h"):
        inputs[name] = (sdk() / name).read_text()
    links_settings_test.LinksSettingsTests.compile_run(
        test, fixture, inputs, [str(library), "-Wl,-rpath," + str(output)]
    )
