"""Browser identity must follow GRIT names, not unstable numeric IDs."""

import gzip
import struct
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parents[1]))
import macos_branding as branding


def png(size, payload):
    return b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR" + struct.pack(">II", size, size) + payload


class MacBrandingTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.directory = Path(temp.name)
        self.index = self.directory / "test.pak.info"
        self.slots = {"IDR_PRODUCT_LOGO_32": "icon-32", "IDR_PRODUCT_LOGO_SVG": "svg-256"}
        self.index.write_text("IDR_PRODUCT_LOGO_32,79,test\nIDR_OTHER,5,test\nIDR_PRODUCT_LOGO_SVG,11,test\n")
        self.original = {79: png(32, b"upstream"), 5: b"unrelated", 11: gzip.compress(b"<svg/>")}
        (self.directory / "icon-32.png").write_bytes(png(32, b"Fold"))
        (self.directory / "icon-256.png").write_bytes(png(256, b"Fold"))

    def replaced(self):
        names = branding.resource_ids(self.index, self.slots)
        return branding.branded_pack(self.original, names, self.slots, self.directory)

    def test_preserves_non_branding_and_replaces_compressed_art(self):
        updated = self.replaced()
        self.assertEqual(updated[79], png(32, b"Fold"))
        self.assertEqual(updated[5], self.original[5])
        self.assertIn(b"data:image/png;base64,", gzip.decompress(updated[11]))
        self.assertEqual(set(self.original.values()).intersection(updated.values()), {b"unrelated"})

    def test_fails_closed_on_new_or_missing_product_resources(self):
        for text in ("IDR_PRODUCT_LOGO_32,9,test\n", self.index.read_text() + "IDR_PRODUCT_LOGO_NEW,42,test\n"):
            with self.subTest(text=text), self.assertRaisesRegex(ValueError, "changed browser branding"):
                self.index.write_text(text)
                self.replaced()

    def test_unexpected_alias_and_wrong_dimensions_are_rejected(self):
        self.original[5] = self.original[79]
        with self.assertRaisesRegex(ValueError, "artwork remains"):
            self.replaced()
        self.original[79] = png(16, b"unexpected")
        with self.assertRaisesRegex(ValueError, "PNG dimensions"):
            self.replaced()

    def test_shared_shortcuts_and_retina_icons_have_explicit_renditions(self):
        self.assertEqual(branding.PACKS["chrome_200_percent"]["IDR_PRODUCT_FAVICON"], "icon-32")
        self.assertEqual(branding.PACKS["chrome_200_percent"]["IDR_PRODUCT_LOGO_WHITE"], "name-32-2-dark")
        self.assertEqual(branding.UNSCALED["IDR_STATUS_TRAY_ICON"], "tray")
        self.assertEqual(branding.UNSCALED["IDR_PRODUCT_LOGO_64_SHORTCUTS"], branding.UNSCALED["IDR_PRODUCT_LOGO_64"])
