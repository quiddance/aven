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

    def check_fresh(self, report, sources, first, revision=REV):
        options = ["--baseline-sha256", report["proposed_sha256"], "--stable-revision", revision]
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

    def test_propose_cannot_skip_initialization(self):
        self.pair(CHANGE)
        self.capture("repeat", CHANGE)
        options = ["--candidate-sha256", self.after, "--repeat", self.root / "repeat", "--changed", "open"]
        for flag in ("--main-revision", "--stable-revision"):
            self.invoke(2, "propose", *self.args[:-2], flag, REV, *options, *self.review)
            self.assertFalse(self.output.exists())

    def test_scoped_refresh_requires_stability_and_review(self):
        self.pair()
        stable = self.root / "stable-v1"
        initial = self.invoke(0, "initialize", *self.args, "--candidate-sha256", self.after, *self.review[:-1], stable)
        pin = initial["proposed_sha256"]
        original = {path: path.read_bytes() for path in stable.iterdir()}
        self.assertEqual(pin, digest(original[stable / "manifest.json"]))
        fresh = self.capture("fresh-main")
        for flag in ("--main-revision", "--stable-revision"):
            self.invoke(
                2,
                "initialize",
                self.required,
                stable,
                self.root / "fresh-main",
                "--baseline-sha256",
                pin,
                flag,
                REV,
                "--candidate-sha256",
                fresh,
                *self.review,
            )
            self.assertFalse(self.output.exists())
        revision = "b" * 40

        def refresh(expected, *changes, predecessor=pin, base_revision=REV, run="candidate", output=None):
            candidate_pin = self.capture("candidate", CHANGE, revision=revision, run=run)
            report = self.invoke(
                expected,
                "propose",
                self.required,
                stable,
                self.root / "candidate",
                "--baseline-sha256",
                predecessor,
                "--stable-revision",
                base_revision,
                "--candidate-sha256",
                candidate_pin,
                "--repeat",
                self.root / "repeat",
                *self.review[:-1],
                output or self.output,
                *[arg for change in changes for arg in ("--changed", change)],
            )
            self.assertEqual(original, {path: path.read_bytes() for path in stable.iterdir()})
            if expected == 2:
                self.assertFalse((output or self.output).exists())
            return report

        self.capture("repeat", revision=revision)
        refresh(2, "open")
        for contributor in ("main", "new"):
            self.capture("repeat", CHANGE, revision=revision)
            refresh(2, "open", run=contributor)
            self.capture("repeat", CHANGE, revision=revision, run=contributor)
            refresh(2, "open")
        self.capture("repeat", CHANGE, revision=revision)
        refresh(2, "open", predecessor=initial["baseline_sha256"])
        refresh(2, "open", base_revision=revision)
        refresh(2, "edit")
        refresh(2, "open", "edit")
        for directory in (stable, self.root / "candidate", self.root / "repeat"):
            refresh(2, "open", output=directory / "nested")
        report = refresh(0, "open")
        manifest = json.loads((self.output / "manifest.json").read_bytes())
        self.assertEqual(manifest["review"]["previous_sha256"], pin)
        self.assertEqual(manifest["review"]["changed"], ["open"])
        self.assertEqual(manifest["revision"], revision)
        self.check_fresh(report, ("candidate", "repeat"), CHANGE, revision)

    def paired_args(self):
        self.pair()
        self.capture("main-repeat")
        self.capture("new-repeat")
        return [
            "paired",
            *self.args,
            "--main-repeat",
            self.root / "main-repeat",
            "--candidate-repeat",
            self.root / "new-repeat",
            "--candidate-revision",
            REV,
        ]

    def test_paired_same_executable_and_independent_revisions(self):
        for platform in ("macos", "windows"):
            self.spec["platform"] = platform
            args = self.paired_args()
            report = self.invoke(0, *args)
            self.assertFalse(report["diagnostic"])
            for key in ("main_repeat", "candidate_repeat", "repeat_cross"):
                self.assertEqual(report[key]["changed"], [])
            rev = "b" * 40
            self.capture("new", CHANGE, build="test", revision=rev)
            sha = self.capture("new-repeat", CHANGE, build="test", revision=rev)
            self.invoke(2, *args)
            report = self.invoke(1, *args[:-1], rev)
            self.assertEqual(report["changed"], ["open"])
            self.assertEqual(report["repeat_cross"]["changed"], ["open"])
            self.assertEqual(report["candidate_repeat"]["sha256"], sha)
            self.assertEqual(report["candidate_repeat"]["run"], "new-repeat")
            self.assertEqual(report["main_repeat"]["changed"], [])
            self.assertEqual(report["candidate_repeat"]["changed"], [])

    def test_paired_instability_even_if_cross_comparisons_match(self):
        args = self.paired_args()
        self.capture("main-repeat", PIXELS, CHANGE)
        report = self.invoke(1, *args)
        self.assertEqual(report["repeat_cross"]["changed"], ["edit"])
        self.assertEqual(report["candidate_repeat"]["changed"], [])
        self.capture("new-repeat", PIXELS, CHANGE)
        files = {p: p.read_bytes() for p in self.root.rglob("*") if p.is_file()}
        report = self.invoke(1, *args)
        self.assertEqual(report["changed"], [])
        self.assertEqual(report["repeat_cross"]["changed"], [])
        for role in ("main_repeat", "candidate_repeat"):
            self.assertEqual(report[role]["changed"], ["edit"])
            self.assertEqual(report[role]["frames"]["edit"]["changed_pixels"], 1)
        self.assertEqual(files, {p: p.read_bytes() for p in self.root.rglob("*") if p.is_file()})

    def test_paired_invalid_repeat(self):
        for name in ("main-repeat", "new-repeat"):
            args = self.paired_args()
            other = "new-repeat" if name == "main-repeat" else "main-repeat"
            for source in ({"build": "other"}, {"revision": "b" * 40}, {"run": "main"}, {"run": "new"}, {"run": other}):
                self.capture(name, **source)
                self.invoke(2, *args)
            self.capture(name, PIXELS, BLACK * 2)
            self.invoke(2, *args)
            self.capture(name)
            (self.root / name / "edit.raw").write_bytes(CHANGE)
            self.invoke(2, *args)
            self.spec["frames"].reverse()
            self.capture(name)
            self.invoke(2, *args)
            self.spec["frames"].reverse()

    def test_paired_requires_strict_main_and_no_output(self):
        args = self.paired_args()
        for option in (["--diagnostic"], ["--stable-revision", REV], ["--output", self.output]):
            self.invoke(2, *args, *option)
        self.assertFalse(self.output.exists())
        self.invoke(2, *args[:-2])
        self.invoke(2, *args[:5], "0" * 64, *args[6:])
        self.spec["frames"][0]["contrast"] = "unknown"
        self.invoke(2, *self.paired_args())

    def canonical_evidence_paths(self):
        # macOS temporary roots may use a system symlink.
        self.root = self.root.resolve()
        self.required = self.root / "required.json"
        self.output = self.root / "evidence"

    def test_compare_private_raw_evidence(self):
        self.canonical_evidence_paths()
        self.spec["frames"][0]["format"] = "bgra"
        modified = bytes((1, 2, 3, 250, 250, 248, 245, 128))
        self.pair(modified)
        args = ["compare", *self.args, "--evidence", self.output]
        report = self.invoke(1, *args)
        self.assertEqual(report, json.loads((self.output / "report.json").read_bytes()))
        self.assertEqual(report["ordered_frames"], self.spec["frames"])
        self.assertEqual(report["candidate_sha256"], self.after)
        self.assertEqual(report["changed"], ["open"])
        for key, after, delta in (
            ("open", modified, bytes((1, 2, 3, 5, 5, 7, 10, 127))),
            ("edit", PIXELS, bytes(8)),
        ):
            result = report["frames"][key]
            files = result["evidence"]
            for role, raw, checksum in (
                ("before", PIXELS, result["reference_sha256"]),
                ("after", after, result["candidate_sha256"]),
                ("delta", delta, files["delta_sha256"]),
            ):
                self.assertEqual((self.output / files[role]).read_bytes(), raw)
                self.assertEqual(checksum, digest(raw))
        self.assertFalse(self.output.stat().st_mode & 0o077)
        for path in self.output.iterdir():
            self.assertFalse(path.stat().st_mode & 0o077)
        original = {path: path.read_bytes() for path in self.output.iterdir()}
        self.invoke(2, *args)
        self.assertEqual(original, {path: path.read_bytes() for path in self.output.iterdir()})

    def test_paired_evidence_maps_every_comparison(self):
        self.canonical_evidence_paths()
        args = self.paired_args()
        alpha = BLACK + bytes((255, 255, 255, 2))
        self.capture("main-repeat", alpha)
        self.capture("new-repeat", CHANGE)
        report = self.invoke(1, *args, "--evidence", self.output)
        self.assertEqual(report, json.loads((self.output / "report.json").read_bytes()))
        self.assertFalse(report["changed"])
        for comparison, before, after in (
            (report, PIXELS, PIXELS),
            (report["main_repeat"], PIXELS, alpha),
            (report["candidate_repeat"], PIXELS, CHANGE),
            (report["repeat_cross"], alpha, CHANGE),
        ):
            for key, left, right in (("open", before, after), ("edit", PIXELS, PIXELS)):
                files = comparison["frames"][key]["evidence"]
                self.assertEqual((self.output / files["before"]).read_bytes(), left)
                self.assertEqual((self.output / files["after"]).read_bytes(), right)
                delta = bytes(abs(a - b) for a, b in zip(left, right, strict=True))
                self.assertEqual((self.output / files["delta"]).read_bytes(), delta)
                self.assertEqual(files["delta_sha256"], digest(delta))
        self.assertEqual(len(list(self.output.iterdir())), 17)

    def test_no_partial_evidence_for_invalid_inputs(self):
        self.canonical_evidence_paths()
        args = self.paired_args()
        self.capture("new-repeat", PIXELS, BLACK * 2)
        self.invoke(2, *args, "--evidence", self.output)
        self.assertFalse(self.output.exists())
        self.pair(CHANGE)
        self.invoke(2, "compare", *self.args[:-1], "b" * 40, "--evidence", self.output)
        self.assertFalse(self.output.exists())
        self.invoke(2, "compare", *self.args, "--diagnostic", "--evidence", self.root / "missing" / "child")
        self.invoke(3, "compare", *self.args, "--diagnostic", "--evidence", self.output)
        self.assertTrue(json.loads((self.output / "report.json").read_bytes())["diagnostic"])

    def test_evidence_rejects_nesting_and_aliases(self):
        self.canonical_evidence_paths()
        args = self.paired_args()
        for capture in ("main", "new", "main-repeat", "new-repeat"):
            nested = self.root / capture / "nested"
            self.invoke(2, *args, "--evidence", nested)
            self.assertFalse(nested.exists())
        alias = self.root / "alias"
        alias.symlink_to(self.root, target_is_directory=True)
        self.invoke(2, *args, "--evidence", alias / "evidence")
        self.invoke(2, *args, "--evidence", self.root / "main" / ".." / "evidence")
        self.invoke(2, *args[:2], alias / "main", *args[3:], "--evidence", self.output)
        self.assertFalse(self.output.exists())
        (self.root / "alias.raw").hardlink_to(self.root / "main" / "open.raw")
        self.invoke(2, *args, "--evidence", self.output)
        self.assertFalse(self.output.exists())

    def test_equal_evidence_and_comparison_scope(self):
        self.canonical_evidence_paths()
        args = self.paired_args()
        for command in ("initialize", "propose"):
            self.invoke(
                2, command, *self.args, "--candidate-sha256", self.after, *self.review, "--evidence", self.output
            )
            self.assertFalse(self.output.exists())
        self.output.symlink_to(self.root / "missing")
        self.invoke(2, *args, "--evidence", self.output)
        self.assertFalse((self.root / "missing").exists())
        self.output.unlink()
        report = self.invoke(0, *args, "--evidence", self.output)
        self.assertEqual(report["changed"], [])
        self.assertEqual((self.output / report["frames"]["open"]["evidence"]["delta"]).read_bytes(), bytes(8))
