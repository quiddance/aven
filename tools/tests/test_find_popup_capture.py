"""Exercise the two opt-in WinUI popup plans with synthetic full-panel byte streams."""

import hashlib
import json
import runpy
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

DIRECTORY = Path(__file__).parents[1] / "eidos-find-probe/visual/windows"
COLLECT = runpy.run_path(str(DIRECTORY / "collect.py"))["collect"]
ENV = b"2814751490713579 en-US normal normal 100"
STEPS = {
    "popup": (("light", "seed", "snapshot"), ("dark", "retain", "change-theme"), ("light", "retain", "change-theme")),
    "popup-query": (("light", "empty", "snapshot"), ("dark", "seed", "snapshot")),
}


class FindPopupTests(unittest.TestCase):
    def capture(self, setup, command, data):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        source = root / "input"
        source.write_bytes(data)
        output = root / "output"
        args = SimpleNamespace(
            command=command, setup=setup, stream=source, output=output, revision="a" * 40, build="b" * 64, run=command
        )
        COLLECT(args)
        manifest = output if command == "plan" else output / "manifest.json"
        return json.loads(manifest.read_bytes())["frames"], output

    def test_watchdog_encloses_window_hooks(self):
        with tempfile.TemporaryDirectory() as output:
            subprocess.run(
                [
                    sys.executable,
                    "-B",
                    "-c",
                    "import attached, pathlib, sys; attached.generate(pathlib.Path(sys.argv[1]))",
                    output,
                ],
                cwd=DIRECTORY,
                check=True,
                timeout=10,
            )
            source = (Path(output) / "Attached.cpp").read_text()
        self.assertEqual(source.count("HiddenWindows guard;"), 1)
        self.assertIn("OwnedFixtureWatchdog::fail(1);", source)
        self.assertNotIn("std::_Exit(", source)
        self.assertIn("  OwnedFixtureWatchdog watchdog;\n  HiddenWindows guard;\n  try {", source)

    def test_attached_build_requires_separate_watchdog_revision(self):
        build = runpy.run_path(str(DIRECTORY / "build.py"))["build"]
        for attached, eidos in ((True, "43"), (False, "54")):
            with self.assertRaisesRegex(SystemExit, "requires --eidos 54"):
                build(SimpleNamespace(attached=attached, eidos=eidos))

    def test_exact_popup_streams(self):
        for setup, steps in STEPS.items():
            plan, _ = self.capture(setup, "plan", ENV + b"\n")
            for frame, (theme, state, action) in zip(plan, steps, strict=True):
                self.assertEqual(frame["id"], f"{setup}-{theme}-{state}-360")
                self.assertEqual((frame["theme"], frame["state"], frame["input"]), (theme, state, action))
                self.assertEqual(frame["clock"], "dispatch-10ms-layout-2x-commit-100ms")
            for role in ("main", "candidate"):
                pixels = [bytes((n, 2, 3, 255)) * (360 * 48) for n in range(len(steps))]
                records = [
                    ENV + f" {setup}-{role} {theme} {state} 360 48\n".encode() + raw
                    for (theme, state, _), raw in zip(steps, pixels, strict=True)
                ]
                stream = b"".join(records)
                frames, output = self.capture(setup, role, stream)
                for frame, expected, raw in zip(frames, plan, pixels, strict=True):
                    self.assertEqual(frame, dict(expected, sha256=hashlib.sha256(raw).hexdigest()))
                    self.assertEqual((output / (frame["id"] + ".raw")).read_bytes(), raw)
                for invalid in (
                    stream[:-1],
                    stream + b"x",
                    b"".join(reversed(records)),
                    stream.replace(setup.encode(), b"retained"),
                ):
                    with self.assertRaises(ValueError):
                        self.capture(setup, role, invalid)
