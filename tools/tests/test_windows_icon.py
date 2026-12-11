"""Check the bundled variants and the existing native-resize packaging format."""

import importlib.util
import struct
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("windows_icon", ROOT / "tools/windows_icon.py")
ICON = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(ICON)


class WindowsIconTest(unittest.TestCase):
    def test_all_bundled_variants_keep_own_master_and_nine_correct_png_sizes(self):
        for name in ("ivory", "cobalt", "midnight", "ember"):
            with self.subTest(name=name):
                folder = ROOT / "platforms/windows/Assets/AvenIcons"
                self.assertEqual(
                    (folder / f"{name}.png").read_bytes(), (ROOT / f"assets/aven-icon/fold/{name}.png").read_bytes()
                )
                data = (folder / f"{name}.ico").read_bytes()
                self.assertEqual(struct.unpack_from("<HHH", data), (0, 1, len(ICON.SIZES)))
                previous_end = 6 + 16 * len(ICON.SIZES)
                for index, size in enumerate(ICON.SIZES):
                    width, height, colors, reserved, planes, bits, length, offset = struct.unpack_from(
                        "<BBBBHHII", data, 6 + 16 * index
                    )
                    self.assertEqual(
                        (width or 256, height or 256, colors, reserved, planes, bits), (size, size, 0, 0, 1, 32)
                    )
                    self.assertEqual(offset, previous_end)
                    image = data[offset : offset + length]
                    self.assertEqual(image[:8], b"\x89PNG\r\n\x1a\n")
                    self.assertEqual(struct.unpack_from(">II", image, 16), (size, size))
                    previous_end = offset + length
                self.assertEqual(previous_end, len(data))

    def test_missing_master_and_missing_resize_tool_refuse_before_creating_output(self):
        with tempfile.TemporaryDirectory(prefix="aven-icon-tool-") as temporary:
            root = Path(temporary)
            output = root / "out/Aven.ico"
            with patch.object(ICON.shutil, "which", return_value=None), self.assertRaises(ValueError):
                ICON.write_ico(root / "missing.png", output)
            self.assertFalse(output.parent.exists())
            with patch.object(ICON.shutil, "which", return_value="sips"), self.assertRaises(ValueError):
                ICON.write_ico(root / "missing.png", output)
            self.assertFalse(output.parent.exists())


if __name__ == "__main__":
    unittest.main()
