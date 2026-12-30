import hashlib
import io
import json
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path

from tools import desktop_snapshots as snapshots

BLACK = bytes((0, 0, 0, 255))
WHITE = bytes((255, 255, 255, 255))
PIXELS = BLACK + WHITE
CHANGE = BLACK + bytes((255, 255, 254, 255))
REV = "a" * 40


def digest(raw):
    return hashlib.sha256(raw).hexdigest()


class Snapshots(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.required = self.root / "required.json"
        self.output = self.root / "output"
        self.spec = {
            "platform": "macos",
            "frames": [
                dict(
                    id=name,
                    journey="find",
                    input="cmd+f",
                    state=name,
                    os="26",
                    theme="light",
                    contrast="normal",
                    motion="normal",
                    locale="en-US",
                    scale_percent=200,
                    width=2,
                    height=1,
                    format="rgba",
                    renderer="native",
                    capture_api="bitmap",
                    alpha="straight",
                    color_space="srgb",
                    focus="field",
                    selection="none",
                    clock="0",
                )
                for name in ("open", "edit")
            ],
        }
        self.review = ["--issue", "QUI-548", "--reviewer", "driver", "--output", self.output]

    def capture(self, name, first=PIXELS, second=PIXELS, **source):
        directory = self.root / name
        directory.mkdir(exist_ok=True)
        manifest = dict(self.spec, run=name, build="main", revision=REV, frames=[])
        manifest.update(source)
        for frame, raw in zip(self.spec["frames"], (first, second), strict=False):
            (directory / (frame["id"] + ".raw")).write_bytes(raw)
            manifest["frames"].append(dict(frame, sha256=digest(raw)))
        data = json.dumps(manifest).encode()
        (directory / "manifest.json").write_bytes(data)
        return digest(data)

    def pair(self, first=PIXELS, second=PIXELS):
        self.required.write_text(json.dumps(self.spec))
        before = self.capture("main")
        self.after = self.capture("new", first, second)
        self.args = [
            self.required,
            self.root / "main",
            self.root / "new",
            "--baseline-sha256",
            before,
            "--main-revision",
            REV,
        ]

    def invoke(self, expected, *args):
        output = io.StringIO()
        errors = io.StringIO()
        with redirect_stdout(output), redirect_stderr(errors):
            code = snapshots.main(list(map(str, args)))
        self.assertEqual(code, expected, errors.getvalue())
        return json.loads(output.getvalue()) if output.getvalue() else None

    def test_both_platforms_and_read_only_differences(self):
        for platform in ("macos", "windows"):
            self.spec["platform"] = platform
            self.pair()
            self.assertEqual(self.invoke(0, "compare", *self.args)["platform"], platform)
            self.pair(CHANGE, CHANGE)
            files = {p: p.read_bytes() for p in self.root.glob("**/*") if p.is_file()}
            report = self.invoke(1, "compare", *self.args)
            self.assertEqual(report["changed"], ["open", "edit"])
            self.assertEqual(report["frames"]["edit"]["bounding_box"], [1, 0, 2, 1])
            self.assertEqual(files, {p: p.read_bytes() for p in self.root.glob("**/*") if p.is_file()})

    def test_reject_bad_evidence(self):
        self.pair()
        for source in ({"platform": "windows"}, {"run": "main"}, {"extra": 1}):
            self.capture("new", **source)
            self.invoke(2, "compare", *self.args)
        for raw in (BLACK * 2, bytes(8), BLACK):
            self.capture("new", raw)
            self.invoke(2, "compare", *self.args)
        self.pair()
        self.invoke(2, "compare", *self.args[:-1], "b" * 40)
        self.invoke(2, "compare", *self.args[:4], self.after, *self.args[5:])
        path = self.root / "new" / "open.raw"
        path.write_bytes(CHANGE)
        self.invoke(2, "compare", *self.args)
        path.unlink()
        self.invoke(2, "compare", *self.args)
        path.symlink_to(self.root / "main" / "open.raw")
        self.invoke(2, "compare", *self.args)
        path.unlink()
        self.pair()
        (path.parent / "extra.raw").touch()
        self.invoke(2, "compare", *self.args)

    def test_require_independent_coverage(self):
        self.pair()
        for field, value in (("state", "other"), ("id", "edit"), ("os", "25"), ("clock", "2"), ("focus", "other")):
            self.spec["frames"][0][field] = value
            self.capture("new")
            self.invoke(2, "compare", *self.args)
            self.spec = json.loads(self.required.read_text())
        self.spec["frames"].pop()
        self.capture("new")
        self.invoke(2, "compare", *self.args)

    def test_unknown_only_for_diagnostics(self):
        for key in ("motion", "contrast", "selection"):
            original = self.spec["frames"][0][key]
            self.spec["frames"][0][key] = "unknown"
            self.pair()
            self.invoke(2, "compare", *self.args)
            self.assertTrue(self.invoke(3, "compare", *self.args, "--diagnostic")["diagnostic"])
            self.invoke(2, "initialize", *self.args, "--candidate-sha256", self.after, *self.review)
            self.assertFalse(self.output.exists())
            self.spec["frames"][0][key] = original

    def test_unknown_source_and_reviewer(self):
        self.pair()
        for key in ("run", "build"):
            self.capture("new", **{key: "Unknown"})
            self.invoke(2, "compare", *self.args, "--diagnostic")
        self.pair()
        self.review[3] = "unknown"
        self.invoke(2, "initialize", *self.args, "--candidate-sha256", self.after, *self.review)

    def check_fresh(self, report, sources, first):
        options = ["--baseline-sha256", report["proposed_sha256"], "--stable-revision", REV]
        for name in sources:
            self.invoke(2, "compare", self.required, self.output, self.root / name, *options)
        self.capture("fresh", first)
        self.invoke(0, "compare", self.required, self.output, self.root / "fresh", *options)

    def test_initialize_requires_matching_main(self):
        self.pair(CHANGE)
        self.invoke(2, "initialize", *self.args, "--candidate-sha256", self.after, *self.review)
        self.pair()
        args = ["initialize", *self.args, "--candidate-sha256", self.after, *self.review]
        report = self.invoke(0, *args)
        self.check_fresh(report, ("main", "new"), PIXELS)
        self.invoke(2, *args)

    def test_scoped_refresh_requires_stability_and_review(self):
        self.pair(CHANGE)
        args = ["propose", *self.args, "--candidate-sha256", self.after, "--repeat", self.root / "repeat", *self.review]
        self.capture("repeat")
        self.invoke(2, *args, "--changed", "open")
        self.capture("repeat", CHANGE)
        self.invoke(2, *args, "--changed", "edit")
        self.invoke(2, *args, "--changed", "open", "--changed", "edit")
        for name in ("main", "new", "repeat"):
            self.invoke(2, *args[:-1], self.root / name / "nested", "--changed", "open")
            self.assertFalse((self.root / name / "nested").exists())
        report = self.invoke(0, *args, "--changed", "open")
        review = json.loads((self.output / "manifest.json").read_text())["review"]
        self.assertEqual(review["previous_sha256"], self.args[4])
        self.check_fresh(report, ("new", "repeat"), CHANGE)
