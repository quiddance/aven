"""End-to-end CLI checks using invented, two-pixel frames on both platforms."""

import hashlib
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

CLI = Path(__file__).parents[1] / "desktop_snapshot_suite.py"
MAIN = "a" * 40
ORIGINAL = bytes.fromhex("101010ff 808080ff")
CHANGED = bytes.fromhex("101010ff 808081ff")


def digest(data):
    return hashlib.sha256(data).hexdigest()


def write_json(path, obj):
    data = json.dumps(obj).encode()
    path.write_bytes(data)
    return digest(data)


class DesktopSnapshotSuiteTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.directory = Path(temp.name)
        self.plan = self.directory / "plan.json"
        self.mac = self.group("macos", "mac-find", "b" * 40)
        self.win = self.group("windows", "win-find", "c" * 40)
        self.groups = [self.mac, self.win]

    def group(self, platform, name, revision):
        folder = self.directory / name
        folder.mkdir()
        frame = dict(
            id="open",
            journey="find",
            input="shortcut",
            state="empty",
            os="26" if platform == "macos" else "11",
            theme="light",
            contrast="normal",
            motion="normal",
            locale="en-US",
            scale_percent=100,
            width=2,
            height=1,
            format="rgba",
            renderer="native",
            capture_api="bitmap",
            alpha="straight",
            color_space="srgb",
            focus="field",
            selection="none",
            clock="0ms",
        )
        required = folder / "required.json"
        pin = write_json(required, dict(platform=platform, frames=[frame]))
        group = dict(
            name=name,
            platform=platform,
            required=f"{name}/required.json",
            required_sha256=pin,
            candidate_revision=revision,
        )
        for role in ("baseline", "main_repeat", "candidate", "candidate_repeat"):
            directory = folder / role
            directory.mkdir()
            group[role] = f"{name}/{role}"
            self.write_capture(directory, role, platform, revision, frame)
        group["baseline_sha256"] = digest((folder / "baseline/manifest.json").read_bytes())
        return group

    @staticmethod
    def write_capture(directory, role, platform, revision, frame):
        (directory / "open.raw").write_bytes(ORIGINAL)
        manifest = dict(
            platform=platform,
            frames=[dict(frame, sha256=digest(ORIGINAL))],
            run=directory.parent.name + "-" + role.replace("_", "-"),
            build="shared-host",
            revision=revision if role.startswith("candidate") else MAIN,
        )
        write_json(directory / "manifest.json", manifest)

    def change(self, group, role, **edits):
        folder = self.directory / group[role]
        path = folder / "manifest.json"
        manifest = json.loads(path.read_bytes())
        if not edits:
            (folder / "open.raw").write_bytes(CHANGED)
            manifest["frames"][0]["sha256"] = digest(CHANGED)
        manifest.update(edits)
        write_json(path, manifest)

    def invoke(self, expected, *, main=MAIN, plan_pin=None, raw=None):
        if raw is not None:
            self.plan.write_bytes(raw)
        else:
            write_json(self.plan, {"groups": self.groups})
        before = self.inventory()
        command = [
            sys.executable,
            "-B",
            CLI,
            self.plan,
            "--main-revision",
            main,
            "--plan-sha256",
            plan_pin or digest(self.plan.read_bytes()),
        ]
        result = subprocess.run(command, capture_output=True, timeout=15)
        self.assertEqual(before, self.inventory())
        self.assertEqual(result.returncode, expected, (result.stderr, result.stdout[:500]))
        if expected != 2:
            self.assertFalse(result.stderr)
        return json.loads(result.stdout) if result.stdout else None

    def inventory(self):
        return {p: p.read_bytes() if p.is_file() else None for p in self.directory.rglob("*")}

    def test_both_platforms_and_multiple_groups_with_distinct_candidates(self):
        self.groups.append(self.group("windows", "win-library", "d" * 40))
        result = self.invoke(0)
        self.assertEqual(result["main_revision"], MAIN)
        self.assertEqual([g["name"] for g in result["groups"]], [g["name"] for g in self.groups])
        for group in result["groups"]:
            self.assertEqual(group["status"], "pass")

    def test_cross_and_repeat_differences_are_independent(self):
        self.change(self.mac, "candidate")
        self.change(self.mac, "candidate_repeat")
        self.change(self.win, "main_repeat")
        first, second = self.invoke(1)["groups"]
        self.assertEqual([first["status"], second["status"]], ["changed", "changed"])
        for pair in ("cross", "repeat_cross"):
            self.assertEqual(first["summary"][pair], {"changed_frames": 1, "changed_pixels": 1})
        self.assertEqual(first["summary"]["candidate_repeat"]["changed_pixels"], 0)
        self.assertEqual(second["summary"]["cross"]["changed_pixels"], 0)
        self.assertEqual(second["summary"]["main_repeat"]["changed_pixels"], 1)
        self.assertEqual(second["summary"]["repeat_cross"]["changed_frames"], 1)

    def test_invalid_group_does_not_hide_other_platform_diff(self):
        (self.directory / self.mac["candidate"] / "open.raw").unlink()
        self.change(self.win, "candidate_repeat")
        results = self.invoke(2)["groups"]
        self.assertEqual([g["status"] for g in results], ["invalid", "changed"])
        self.assertEqual(results[1]["summary"]["candidate_repeat"]["changed_pixels"], 1)

    def test_independent_pins_and_revisions(self):
        self.invoke(2, main="e" * 40)
        for key in ("required_sha256", "baseline_sha256", "candidate_revision"):
            with self.subTest(key=key):
                original = self.win[key]
                self.win[key] = "f" * len(original)
                self.invoke(2)
                self.win[key] = original

    def test_missing_platform_and_pinned_group_omission(self):
        self.groups.append(self.group("macos", "mac-sidebar", "b" * 40))
        pin = write_json(self.plan, {"groups": self.groups})
        self.groups.pop()
        self.invoke(2, plan_pin=pin)
        self.groups.pop()
        self.invoke(2)

    def test_duplicate_keys_and_case_collisions(self):
        raw = json.dumps(self.groups)
        self.invoke(2, raw=('{"groups":[],"groups":' + raw + "}").encode())
        self.win["name"] = self.mac["name"].upper()
        self.invoke(2)

    def test_platform_substitution_and_reused_runs(self):
        self.mac["platform"], self.win["platform"] = "windows", "macos"
        self.invoke(2)
        self.mac["platform"], self.win["platform"] = "macos", "windows"
        self.change(self.win, "candidate_repeat", run="mac-find-candidate")
        self.invoke(2)
