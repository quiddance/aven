"""Private HTML export checks using the suite's invented two-pixel frames."""

import base64
import hashlib
import io
import json
import re
import unittest
import zlib
from contextlib import redirect_stdout
from unittest.mock import patch

from tools import desktop_snapshot_report as report
from tools import desktop_snapshot_suite as suite
from tools.tests import test_desktop_snapshot_journey as journeys
from tools.tests import test_desktop_snapshot_suite as fixtures


def pixels(url):
    prefix, data = url.split(",", 1)
    assert prefix == "data:image/png;base64"
    png = base64.b64decode(data, validate=True)
    assert png[:8] == b"\x89PNG\r\n\x1a\n"
    return zlib.decompress(png[png.index(b"IDAT") + 4 :])


class ReportTests(unittest.TestCase):
    def setUp(self):
        self.case = fixtures.DesktopSnapshotSuiteTests()
        self.addCleanup(self.case.doCleanups)
        self.case.setUp()
        self.root = self.case.directory.resolve()
        folder = self.root / "private-reports"
        folder.mkdir(mode=0o700)
        self.output = folder / "preview.html"

    def invoke(self, expected, path=None, pin=None):
        digest = fixtures.write_json(self.case.plan, {"groups": self.case.groups})
        args = [
            str(self.case.plan.resolve()),
            "--main-revision",
            fixtures.MAIN,
            "--plan-sha256",
            pin or digest,
            "--html",
            str(path or self.output),
        ]
        stream = io.StringIO()
        with redirect_stdout(stream):
            self.assertEqual(suite.main(args), expected, stream.getvalue()[:300])
        self.assertNotIn("data:image", stream.getvalue())
        self.assertNotIn(str(self.root), stream.getvalue())
        return json.loads(stream.getvalue())

    def test_private_equal_report_and_no_overwrite(self):
        self.invoke(0)
        self.assertEqual(self.output.stat().st_mode & 0o777, 0o600)
        before = self.output.read_bytes()
        self.invoke(2)
        self.assertEqual(before, self.output.read_bytes())

    def test_trace_difference_without_pixel_changes(self):
        journeys.link(self.case, self.case.mac)
        path = self.root / self.case.mac["journey"]["candidate_repeat"]
        trace = json.loads(path.read_bytes())
        trace["checkpoints"][1]["ax"] = ["field", "unexpected-control"]
        digest = fixtures.write_json(path, trace)
        result = self.invoke(1)
        html = self.output.read_text()
        self.assertNotIn("unexpected-control", html)
        payload = html.split('<script type="application/json" id="data">')[1].split("</script>")[0]
        mac, windows = json.loads(payload)["groups"]
        self.assertEqual(mac["status"], "changed")
        self.assertTrue(all(pair["changed_pixels"] == 0 for pair in mac["summary"].values()))
        self.assertEqual(mac["journey"], result["groups"][0]["journey"])
        self.assertEqual(mac["journey"]["candidate_repeat_sha256"], digest)
        self.assertEqual(mac["journey"]["comparisons"]["repeat_cross"], "checkpoint 2 changed ax")
        self.assertEqual(mac["journey"]["comparisons"]["candidate_repeat"], "checkpoint 2 changed ax")
        self.assertNotIn("journey", windows)

    def test_all_comparisons_and_self_contained_template(self):
        self.case.change(self.case.mac, "candidate")
        self.case.change(self.case.win, "candidate_repeat")
        result = self.invoke(1)
        html = self.output.read_text()
        self.assertNotIn(str(self.root), html)
        self.assertNotIn("required.json", html)
        self.assertNotIn(report.PLACEHOLDER, html)
        for tag in ("script", "style"):
            (content,) = re.findall(f"<{tag}>(.*?)</{tag}>", html, re.S)
            digest = base64.b64encode(hashlib.sha256(content.encode()).digest()).decode()
            self.assertIn(f"'sha256-{digest}'", html)
        self.assertIn("default-src 'none'", html)
        self.assertIn("img-src data:", html)
        payload = html.split('<script type="application/json" id="data">')[1].split("</script>")[0]
        data = json.loads(payload)
        self.assertEqual(len(data["groups"]), 2)
        for group, expected in zip(data["groups"], result["groups"], strict=True):
            images = group.pop("images")["open"]
            self.assertEqual(group.pop("metadata")[0]["id"], "open")
            self.assertEqual(group, expected)
            self.assertEqual(len(images), 8)
            for role in suite.CAPTURES:
                changed = role == ("candidate" if group["platform"] == "macos" else "candidate_repeat")
                self.assertEqual(pixels(images[role]), b"\0" + (fixtures.CHANGED if changed else fixtures.ORIGINAL))
            for pair, counts in group["summary"].items():
                mask = pixels(images[pair + "_delta"])
                self.assertEqual(mask.count(bytes.fromhex("ff504aff")), counts["changed_pixels"])

    def test_premultiplied_bgra(self):
        frame = dict(format="bgra", alpha="premultiplied", width=2, height=1)
        url = report.preview(frame, bytes.fromhex("10204080 123456ff"))
        self.assertEqual(pixels(url), bytes.fromhex("00 80402080 563412ff"))

    def test_alpha_only_change_counts_in_mask(self):
        raw = bytes.fromhex("101010ff 808080fe")
        directory = self.root / self.case.win["candidate"]
        manifest = json.loads((directory / "manifest.json").read_bytes())
        manifest["frames"][0]["sha256"] = fixtures.digest(raw)
        fixtures.write_json(directory / "manifest.json", manifest)
        (directory / "open.raw").write_bytes(raw)
        self.invoke(1)
        html = self.output.read_text()
        payload = html.split('<script type="application/json" id="data">')[1].split("</script>")[0]
        mask = json.loads(payload)["groups"][1]["images"]["open"]["cross_delta"]
        self.assertEqual(pixels(mask), bytes.fromhex("00 131923ff ff504aff"))

    def test_bad_plan_or_capture(self):
        self.invoke(2, pin="c" * 64)
        self.assertFalse(self.output.exists())
        (self.root / self.case.win["candidate"] / "open.raw").unlink()
        self.invoke(2)
        self.assertFalse(self.output.exists())

    def test_unsafe_destinations(self):
        capture = self.root / self.case.mac["candidate"]
        capture.chmod(0o700)
        alias = self.root / "alias"
        alias.symlink_to(self.output.parent)
        for directory in (capture, alias):
            path = directory / self.output.name
            self.invoke(2, path)
            self.assertFalse(path.exists())
        other = self.root / "other.html"
        self.output.symlink_to(other)
        self.invoke(2)
        self.assertFalse(other.exists())
        self.output.unlink()
        self.output.parent.chmod(0o755)
        self.invoke(2)
        self.assertFalse(self.output.exists())

    def test_limits_and_changed_input_after_validation(self):
        for limit in ("MAX_RAW", "MAX_PAYLOAD"):
            with patch.object(report, limit, 1):
                self.invoke(2)
                self.assertFalse(self.output.exists())
        export = report.export

        def changed(*args):
            (self.root / self.case.mac["main_repeat"] / "open.raw").write_bytes(fixtures.CHANGED)
            export(*args)

        with patch.object(report, "export", changed):
            self.invoke(2)
        self.assertFalse(self.output.exists())
