import json
import re
import runpy
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "tools/eidos-settings-probe/native/windows/search_frames.py"
FIXTURES = ROOT / "platforms/desktop/settings-view/tests/fixtures"
emit = runpy.run_path(str(SOURCE))["emit"]


class SettingsSearchFramesTests(unittest.TestCase):
    def test_embedded_bytes_match_the_shared_search_owner(self):
        frames = (FIXTURES / "search-v1.jsonl").read_bytes().splitlines()
        self.assertEqual(len(frames), 5)
        self.assertEqual(json.loads(frames[0])["rows"], ["Aven Armour  ·  Privacy", "Site exceptions  ·  Privacy"])
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory)
            emit(FIXTURES, output)
            header = (output / "SearchFrames.h").read_text(encoding="ascii")
            rows = header.splitlines()[1:-1]
            self.assertEqual([bytes(int(o, 8) for o in re.findall(r"\\([0-7]{3})", row)) for row in rows], frames)

    def test_changed_frame_is_rejected_before_writing(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory)
            data = (FIXTURES / "search-v1.jsonl").read_bytes()
            (output / "search-v1.jsonl").write_bytes(data.replace(b"Aven Armour", b"Content blocking"))
            with self.assertRaisesRegex(ValueError, "unexpected Settings search fixture"):
                emit(output, output)
            self.assertFalse((output / "SearchFrames.h").exists())
