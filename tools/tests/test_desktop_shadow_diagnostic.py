"""Synthetic input checks for the pinned shadow diagnostic."""

import hashlib
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from tools import desktop_shadow_diagnostic as shadow


class ShadowTests(unittest.TestCase):
    def test_changed_manifest_and_raw(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            name = "ref1/original"
            directory = root / name
            directory.mkdir(parents=True)
            frame = dict(id="sample", width=1, height=1, format="rgba", sha256="0" * 64)
            raw = json.dumps({"frames": [frame]}).encode()
            (directory / "manifest.json").write_bytes(raw)
            (directory / "sample.raw").write_bytes(bytes(4))
            with self.assertRaisesRegex(ValueError, "unexpected shadow"):
                list(shadow.frames(root, name))
            with patch.dict(shadow.PINS, {name: hashlib.sha256(raw).hexdigest()}):
                with self.assertRaisesRegex(ValueError, "checksum"):
                    list(shadow.frames(root, name))

    def test_context(self):
        sample = [({"width": 100}, bytes(400))] * 20
        for changed in (sample[:-1], [({"width": 101}, bytes(404))] * 20):
            with patch.object(shadow, "frames", side_effect=[sample, sample, sample, changed]):
                with self.assertRaises(ValueError):
                    shadow.analyze(None)

    def test_signed(self):
        self.assertEqual(shadow.delta(bytes(4), bytes([2, 2, 2, 0])), -2)
        for right in (bytes([0, 0, 0, 1]), bytes([0, 2, 0, 1])):
            with self.assertRaises(ValueError):
                shadow.delta(bytes([1, 1, 1, 1]) if right[1] else bytes(4), right)

    def test_positions(self):
        def row(red):
            data = bytearray(100 * 4)
            data[55 * 4 : 56 * 4] = bytes([red] * 3 + [255])
            return [({"width": 100}, data)] * 20

        with patch.object(shadow, "frames", side_effect=[row(255), row(254), row(255), row(255)]):
            result = shadow.analyze(None)
        self.assertEqual(result["gap_rgba"], {"ffffffff fefefeff ffffffff ffffffff": 20})
        self.assertEqual(result["totals"]["disappeared"], 20)
