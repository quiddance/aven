import hashlib
import io
import json
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path

from tools import compare_desktop_pixels as pixels

BLACK = bytes((0, 0, 0, 255))
WHITE = bytes((255, 255, 255, 255))
FRAME = BLACK * 5 + WHITE


class PixelTests(unittest.TestCase):
    def test_exact_match(self):
        for fmt in ("rgba", "bgra"):
            digest = hashlib.sha256(FRAME).hexdigest()
            self.assertEqual(
                pixels.compare(FRAME, FRAME, 3, 2, fmt),
                {
                    "reference_sha256": digest,
                    "candidate_sha256": digest,
                    "changed_pixels": 0,
                    "total_pixels": 6,
                    "max_channel_delta": 0,
                    "bounding_box": None,
                },
            )

    def test_single_channel_at_last_pixel(self):
        for channel in range(4):
            other = bytearray(FRAME)
            other[-4 + channel] -= 1
            result = pixels.compare(FRAME, bytes(other), 3, 2, "bgra")
            self.assertEqual(result["changed_pixels"], 1)
            self.assertEqual(result["max_channel_delta"], 1)
            self.assertEqual(result["bounding_box"], [2, 1, 3, 2])

    def test_sparse_changes_count_pixels_once(self):
        other = BLACK + WHITE + BLACK * 3 + bytes((0, 30, 240, 0))
        result = pixels.compare(FRAME, other, 3, 2, "rgba")
        self.assertEqual(result["changed_pixels"], 2)
        self.assertEqual(result["max_channel_delta"], 255)
        self.assertEqual(result["bounding_box"], [1, 0, 3, 2])
        self.assertEqual(result["candidate_sha256"], hashlib.sha256(other).hexdigest())

    def test_bad_frames_on_either_side_or_both(self):
        transparent = bytes((1, 2, 3, 0)) + bytes(20)
        for bad in (b"", FRAME[:-1], FRAME + b"x", BLACK * 6, WHITE * 6, transparent, "x" * 24):
            for pair in ((bad, FRAME), (FRAME, bad), (bad, bad)):
                with self.assertRaises(ValueError):
                    pixels.compare(*pair, 3, 2, "rgba")

    def test_invalid_geometry_or_format(self):
        for bad in (0, -1, True, 1.5, "3", pixels.MAX_EDGE + 1):
            for dimensions in ((bad, 1), (1, bad)):
                with self.assertRaises(ValueError):
                    pixels.frame_size(*dimensions, "rgba")
        self.assertEqual(pixels.frame_size(4096, 4096, "bgra"), 4 * pixels.MAX_PIXELS)
        with self.assertRaises(ValueError):
            pixels.frame_size(4096, 4097, "rgba")
        with self.assertRaises(ValueError):
            pixels.compare(FRAME, FRAME, 3, 2, "rgb")

    def invoke(self, argv, status):
        out, err = io.StringIO(), io.StringIO()
        with redirect_stdout(out), redirect_stderr(err):
            self.assertEqual(pixels.main(argv), status)
        if status == 2:
            self.assertEqual(out.getvalue(), "")
            self.assertTrue(err.getvalue())
            self.assertNotIn("PRIVATE", err.getvalue())
            return None
        self.assertEqual(err.getvalue(), "")
        return json.loads(out.getvalue())

    def test_cli(self):
        with tempfile.TemporaryDirectory() as directory:
            first = Path(directory) / "PRIVATE-reference"
            second = Path(directory) / "PRIVATE-candidate"
            argv = [str(first), str(second), "--width", "3", "--height", "2", "--format", "rgba"]
            first.write_bytes(FRAME)
            self.invoke(argv, 2)
            for bad in (b"PRIVATE", FRAME + b"PRIVATE", BLACK * 6):
                second.write_bytes(bad)
                self.invoke(argv, 2)
            second.write_bytes(FRAME)
            self.assertEqual(self.invoke(argv, 0), pixels.compare(FRAME, FRAME, 3, 2, "rgba"))
            second.write_bytes(WHITE + FRAME[4:])
            self.assertEqual(self.invoke(argv, 1)["bounding_box"], [0, 0, 1, 1])
            for bad_args in ([], argv[:-1], argv[:-1] + ["PRIVATE"], argv + ["--PRIVATE"], argv[:3] + ["0"] + argv[4:]):
                self.invoke(bad_args, 2)


if __name__ == "__main__":
    unittest.main()
