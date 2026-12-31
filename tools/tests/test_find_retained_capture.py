"""Validate the retained Find journey without a Windows host."""

import hashlib
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

PACK = Path(__file__).parents[1] / "eidos-find-probe/visual/windows/collect.py"
ENV = b"2814751490713579 en-US normal normal 100"
STEPS = (
    ("light", "seed", "snapshot"),
    ("dark", "retain", "change-theme"),
    ("dark", "wait", "none"),
    ("light", "retain", "change-theme"),
    ("light", "wait", "none"),
    ("light", "clear", "snapshot"),
    ("light", "restore", "snapshot"),
)


def pixels(index):
    return bytes((index, 0, 0, 255)) + bytes((3, 4, 5, 255)) * (360 * 48 - 1)


def stream(role, steps=STEPS):
    return b"".join(
        ENV + f" {role} {theme} {state} 360 48\n".encode() + pixels(index)
        for index, (theme, state, _) in enumerate(steps)
    )


class FindRetainedTests(unittest.TestCase):
    def invoke(self, role, data, *, reject=False):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        source, output = root / "stream", root / "out"
        source.write_bytes(data)
        command = [sys.executable, "-B", PACK, role, source, output, "--setup", "retained"]
        path = output
        if role != "plan":
            path = output / "manifest.json"
            command.extend(["--revision", "a" * 40, "--build", "b" * 64, "--run", role])
        result = subprocess.run(command, capture_output=True, timeout=10)
        if reject:
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(path.exists())
            return
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(path.read_bytes())["frames"], output

    def test_round_trip(self):
        plan, _ = self.invoke("plan", ENV + b"\n")
        for frame, (theme, state, action) in zip(plan, STEPS, strict=True):
            self.assertEqual(frame["id"], f"retained-{theme}-{state}-360")
            self.assertEqual((frame["theme"], frame["state"], frame["input"]), (theme, state, action))
            self.assertEqual((frame["width"], frame["height"]), (360, 48))
            self.assertEqual(frame["clock"], "dispatch-10ms-layout-2x-commit-100ms")
        for role in ("main", "candidate"):
            frames, output = self.invoke(role, stream("retained-" + role))
            for index, (frame, expected) in enumerate(zip(frames, plan, strict=True)):
                raw = pixels(index)
                self.assertEqual((output / (frame["id"] + ".raw")).read_bytes(), raw)
                self.assertEqual(frame, dict(expected, sha256=hashlib.sha256(raw).hexdigest()))

    def test_rejects_other_journeys(self):
        for name, data in {
            "skip wait": stream("retained-main", STEPS[:2] + STEPS[3:]),
            "reorder": stream("retained-main", STEPS[:1] + STEPS[2:3] + STEPS[1:2] + STEPS[3:]),
            "early clear": stream("retained-main", STEPS[:3] + STEPS[5:] + STEPS[3:]),
            "wrong side": stream("retained-candidate"),
            "other setup": stream("fresh-main"),
            "truncated": stream("retained-main")[:-1],
            "extra": stream("retained-main") + b"x",
        }.items():
            with self.subTest(name=name):
                self.invoke("main", data, reject=True)
