"""Synthetic WinUI Profiles, icon preset and sidebar row streams. No guest or browser required."""

import hashlib
import importlib.util
import io
import json
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path

from tools import desktop_snapshots

SOURCE = Path(__file__).parents[1] / "eidos-settings-probe/visual/windows/frames.py"
SPEC = importlib.util.spec_from_file_location("profile_windows_frames", SOURCE)
frames = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(frames)
MAIN = "430a586276f1b90307ed8b6689ffbeac2e9a637b"
SIDEBAR_MAIN = "271a93bcce72dc4c88e16e425e9b67bd0f35a495"
ARMOUR_MAIN = "48abdcf50f0ff49f33fb8b2fcd38b3270ad49a22"
HEAD = "c" * 40
BUILD = "b" * 64


def digest(raw):
    return hashlib.sha256(raw).hexdigest()


def stream(role, widths, height, indexes):
    raw = bytearray()
    for theme in ("light", "dark"):
        for width in widths:
            for index in indexes:
                raw.extend(
                    f"2814751490713611 en-US normal normal 100 {role} {theme} {index} {width} {height}\n".encode()
                )
                raw.extend(bytes([index, role == "candidate", theme == "dark", 255]))
                raw.extend(b"\xff" * (width * height * 4 - 4))
    return bytes(raw)


class ProfileFrames(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.output = self.root / "new"
        self.prepare((610, 510))

    def prepare(self, widths, height=216, indexes=(0, 1)):
        self.args = [str(self.output), "--build", BUILD, "--candidate-revision", HEAD]
        for name in ("ref1", "cand1", "ref2", "cand2"):
            path = self.root / f"{name}.bgra"
            data = stream("main" if name.startswith("ref") else "candidate", widths, height, indexes)
            path.write_bytes(data)
            self.args.extend(["--" + name, str(path), digest(data)])

    def reject(self, args):
        with redirect_stderr(io.StringIO()), self.assertRaises(SystemExit) as error:
            frames.main(args)
        self.assertEqual(error.exception.code, 2)
        self.assertFalse(self.output.exists())

    def test_paired_preserves_bytes_and_independent_repeat_identity(self):
        self.check_pair(MAIN, [610, 610, 510, 510] * 2)

    def test_presets_require_opt_in_and_match_full_main_rasters(self):
        self.reject([*self.args, "--presets"])
        self.prepare((462, 410))
        self.reject(self.args)
        self.args.append("--presets")
        spec = self.check_pair("1e654a7df75cfda617b6b91ee2bd684488b9af43", [462, 462, 410, 410] * 2)
        self.assertEqual(
            [(f["journey"], f["input"], f["state"], f["selection"]) for f in spec["frames"]],
            [("icon-presets", "mount-0", "circle", "preset-0"), ("icon-presets", "mount-1", "person", "preset-32")] * 4,
        )

    def test_current_preset_reference_is_explicit_and_distinct(self):
        baseline = ARMOUR_MAIN
        self.reject([*self.args, "--preset-reference", baseline])
        self.prepare((462, 410))
        self.args.extend(["--presets", "--preset-reference", baseline])
        self.reject([*self.args[:-1], "f" * 40])
        self.reject([*self.args[:4], baseline, *self.args[5:]])
        self.check_pair(baseline, [462, 462, 410, 410] * 2)

    def test_pre_armour_preset_reference_remains_available(self):
        baseline = "4c7d4e1cc79047bea07133dc43fdff39b64df176"
        self.prepare((462, 410))
        self.args.extend(["--presets", "--preset-reference", baseline])
        self.check_pair(baseline, [462, 462, 410, 410] * 2)

    def test_armour_sidebar_reference_is_explicit_and_scoped(self):
        option = ["--sidebar-reference", ARMOUR_MAIN]
        self.reject([*self.args, *option])
        self.prepare((462, 410))
        self.reject([*self.args, "--presets", *option])
        self.prepare((320,), 52, (0, 1, 2, 3))
        self.args.extend(["--footer", *option])
        self.reject([*self.args[:-1], "f" * 40])
        self.reject([*self.args[:4], ARMOUR_MAIN, *self.args[5:]])
        self.check_pair(ARMOUR_MAIN, [320] * 8)

    def test_new_tab_requires_four_complete_unpadded_resting_rows(self):
        baseline = SIDEBAR_MAIN
        self.reject([*self.args, "--new-tab"])
        for widths, height, indexes in [((244, 300), 36, (0,)), ((300, 244), 37, (0,)), ((300, 244), 36, (0, 1))]:
            self.prepare(widths, height, indexes)
            self.reject([*self.args, "--new-tab"])
        self.prepare((300, 244), 36, (0,))
        self.reject(self.args)
        self.args.append("--new-tab")
        self.reject([*self.args, "--presets"])
        self.reject([*self.args, "--preset-reference", frames.PRESET_MAIN])
        self.reject([*self.args[:4], baseline, *self.args[5:]])
        spec = self.check_pair(baseline, [300, 244] * 2)
        self.assertEqual(
            [f["id"] for f in spec["frames"]],
            ["light-300-resting", "light-244-resting", "dark-300-resting", "dark-244-resting"],
        )
        for item in spec["frames"]:
            self.assertEqual(item["height"], 36)
            self.assertEqual(
                (item["journey"], item["input"], item["state"], item["selection"]),
                ("sidebar-new-tab", "mount-0", "resting", "none"),
            )

    def test_footer_requires_both_dock_sides_and_full_reserved_height(self):
        for height, indexes in [(44, (0, 1, 2, 3)), (52, (0, 1)), (52, (0, 1, 3, 2))]:
            self.prepare((320,), height, indexes)
            self.reject([*self.args, "--footer"])
        self.prepare((320,), 52, (0, 1, 2, 3))
        self.args.append("--footer")
        self.reject([*self.args[:4], SIDEBAR_MAIN, *self.args[5:]])
        spec = self.check_pair(SIDEBAR_MAIN, [320] * 8)
        self.assertEqual(
            [(f["height"], f["journey"], f["state"], f["selection"]) for f in spec["frames"]],
            [
                (52, "sidebar-footer", f"{side}-{space}", space)
                for side in ("left", "right")
                for space in ("work", "home")
            ]
            * 2,
        )

    def test_regular_tab_requires_all_twelve_ordered_full_rows(self):
        baseline = SIDEBAR_MAIN
        for height, indexes in [(36, (0, 1, 2)), (37, (0, 1)), (37, (0, 2, 1))]:
            self.prepare((300, 244), height, indexes)
            self.reject([*self.args, "--regular-tab"])
        self.prepare((300, 244), 37, (0, 1, 2))
        self.reject(self.args)
        self.args.append("--regular-tab")
        self.reject([*self.args, "--new-tab"])
        self.reject([*self.args, "--presets"])
        self.reject([*self.args[:4], baseline, *self.args[5:]])
        spec = self.check_pair(baseline, [300, 300, 300, 244, 244, 244] * 2)
        self.assertEqual(
            [(f["id"], f["height"], f["journey"], f["input"], f["selection"]) for f in spec["frames"]],
            [
                (f"{theme}-{width}-{state}", 37, "sidebar-regular-tab", f"mount-{index}", selection)
                for theme in ("light", "dark")
                for width in (300, 244)
                for index, (state, selection) in enumerate(
                    (("inactive", "none"), ("active", "none"), ("selected", "selected"))
                )
            ],
        )

    def check_pair(self, revision, widths):
        with redirect_stdout(io.StringIO()):
            frames.main(self.args)
        baseline = self.output / "ref1"
        required = self.output / "required.json"
        spec = json.loads(required.read_bytes())
        self.assertEqual([f["width"] for f in spec["frames"]], widths)
        self.assertEqual(spec["frames"][0]["os"], "10.0.26300.10251")
        for path in self.root.glob("*.bgra"):
            self.assertEqual(digest(path.read_bytes()), self.args[self.args.index(str(path)) + 1])
            capture = self.output / path.stem
            data = json.loads((capture / "manifest.json").read_bytes())
            self.assertEqual(data["run"], path.name)
            self.assertEqual(data["build"], BUILD)
            with path.open("rb") as source:
                for frame in data["frames"]:
                    source.readline()
                    self.assertEqual(
                        (capture / (frame["id"] + ".raw")).read_bytes(),
                        source.read(frame["width"] * frame["height"] * 4),
                    )
        command = [
            "paired",
            required,
            baseline,
            self.output / "cand1",
            "--baseline-sha256",
            digest((baseline / "manifest.json").read_bytes()),
            "--main-revision",
            revision,
            "--candidate-revision",
            HEAD,
            "--main-repeat",
            self.output / "ref2",
            "--candidate-repeat",
            self.output / "cand2",
        ]
        with redirect_stdout(io.StringIO()) as stdout:
            status = desktop_snapshots.main([str(arg) for arg in command])
        self.assertEqual(status, 1)
        report = json.loads(stdout.getvalue())
        self.assertEqual(report["main_repeat"]["changed"], [])
        self.assertEqual(report["candidate_repeat"]["changed"], [])
        self.assertEqual(len(report["changed"]), len(widths))
        self.assertEqual(report["repeat_cross"]["changed"], report["changed"])
        return spec

    def test_rejects_malformed_last_capture_before_writing(self):
        path = self.root / "cand2.bgra"
        good = path.read_bytes()
        prefix = good[: -510 * 216 * 4]
        for bad in (
            good[:-1],
            good + b"x",
            good.replace(b"candidate", b"main"),
            good.replace(b"dark 1 510 216", b"dark 0 510 216"),
            good.replace(b"610 216\n", b"610 216\r\n"),
            good.replace(b"510 216", b"510 215"),
            good.replace(b"normal 100", b"reduced 100", 1),
            good.replace(b"en-US", b"en-GB"),
            good.replace(b"100 ", b"125 "),
            prefix + b"\xff" * (510 * 216 * 4),
            prefix + b"\x01\x00\x00\x00" + bytes(510 * 216 * 4 - 4),
        ):
            path.write_bytes(bad)
            self.reject([*self.args[:-1], digest(bad)])

    def test_no_reuse_or_overwrite(self):
        self.reject([*self.args[:-1], "0" * 64])
        self.reject([*self.args[:-2], *self.args[9:11]])
        self.reject([*self.args[:2], "bad", *self.args[3:]])
        self.reject([*self.args[:4], HEAD[:-1], *self.args[5:]])
        self.output.mkdir()
        marker = self.output / "required.json"
        marker.write_bytes(b"keep")
        with redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
            frames.main(self.args)
        self.assertEqual(list(self.output.iterdir()), [marker])
        self.assertEqual(marker.read_bytes(), b"keep")
