"""Synthetic streams for the Windows Find packager. No native host is required."""

import hashlib
import json
import subprocess
import sys
import tempfile
import unittest
from itertools import product
from pathlib import Path

PACK = Path(__file__).parents[1] / "eidos-find-probe/visual/windows/collect.py"
ENV = b"2814751490713579 en-US normal normal 100"
THEMES = ("light", "dark")
INITIAL = list(product(THEMES, ("empty",), (250, 249, 240, 360)))
LEGACY = list(product(THEMES, ("short", "long", "empty"), (360, 240, 249, 250)))


def pixels(index, width):
    return bytes((index, 1, 2, 255)) + bytes((3, 4, 5, 255)) * (width * 48 - 1)


def stream(role, cases):
    return b"".join(
        ENV + f" {role} {theme} {state} {width} 48\n".encode() + pixels(index, width)
        for index, (theme, state, width) in enumerate(cases)
    )


class FindInitialCaptureTests(unittest.TestCase):
    def invoke(self, command, setup, data, *, reject=False):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        source, output = root / "input.bin", root / "output"
        source.write_bytes(data)
        args = [sys.executable, "-B", PACK, command, source, output, "--setup", setup]
        manifest = output
        if command != "plan":
            args.extend(["--revision", "a" * 40, "--build", "b" * 64, "--run", command])
            manifest = output / "manifest.json"
        result = subprocess.run(args, capture_output=True, timeout=10)
        if reject:
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(manifest.exists())
            return
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(manifest.read_bytes()), output

    def check_setup(self, setup, cases, prefix):
        plan, _ = self.invoke("plan", setup, ENV + b"\n")
        self.assertEqual(plan["platform"], "windows")
        self.assertEqual(
            [frame["id"] for frame in plan["frames"]],
            [f"{setup}-{theme}-{state}-{width}" for theme, state, width in cases],
        )
        for command in ("main", "candidate"):
            manifest, output = self.invoke(command, setup, stream(prefix + command, cases))
            self.assertEqual(manifest["run"], command)
            self.assertEqual(manifest["platform"], "windows")
            for index, (frame, expected, case) in enumerate(
                zip(manifest["frames"], plan["frames"], cases, strict=True)
            ):
                theme, state, width = case
                self.assertEqual((frame["theme"], frame["state"], frame["width"]), (theme, state, width))
                self.assertEqual((frame["height"], frame["format"], frame["focus"]), (48, "bgra", "none"))
                raw = pixels(index, width)
                self.assertEqual((output / (frame["id"] + ".raw")).read_bytes(), raw)
                self.assertEqual(frame, dict(expected, sha256=hashlib.sha256(raw).hexdigest()))

    def test_initial_empty(self):
        self.check_setup("initial", INITIAL, "initial-")

    def test_prior_setups(self):
        self.check_setup("fresh", LEGACY, "fresh-")
        self.check_setup("mounted", LEGACY, "")

    def test_invalid_initial_stream_never_publishes_manifest(self):
        good = stream("initial-main", INITIAL)
        for failure, data in {
            "wrong setup": stream("fresh-main", INITIAL),
            "wrong side": stream("initial-candidate", INITIAL),
            "reordered": stream("initial-main", [INITIAL[1], INITIAL[0], *INITIAL[2:]]),
            "trailing": good + b"x",
            "truncated": good[:-1],
        }.items():
            with self.subTest(failure=failure):
                self.invoke("main", "initial", data, reject=True)
