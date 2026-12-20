import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import engine  # noqa: E402


class PlatformMediaTests(unittest.TestCase):
    def test_no_bundled_encoders_or_decoders(self):
        root = engine.ROOT / engine.MAC_CHROMIUM
        args = (root / "args.gn").read_text().splitlines()
        for assignment in [
            "proprietary_codecs = true",
            'ffmpeg_branding = "Chromium"',
            "media_use_openh264 = false",
            "enable_ffmpeg_video_decoders = false",
            "enable_widevine = false",
        ]:
            self.assertIn(assignment, args)
        changes = (root / "patches/ffmpeg-adts.patch").read_text()
        self.assertIn("+#define CONFIG_AAC_DEMUXER 1", changes)
        for source in ("aacdec", "apetag", "img2"):
            self.assertIn(f'+      "libavformat/{source}.c",', changes)
        self.assertNotRegex(changes, r"(?m)^\+.*(?:CONFIG_.*_DECODER|libavcodec/)")

    def test_patch_roundtrip_and_unrecognized_edits(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp).resolve()
            repo = work / "src/third_party/ffmpeg"
            repo.mkdir(parents=True)

            def git(*args):
                return subprocess.check_output(["git", *args], cwd=repo)

            git("init", "-q")
            target = repo / "input"
            target.write_text("source\n")
            git("add", "input")
            git("-c", "user.email=test@example.org", "-c", "user.name=test", "commit", "-qm", "input")
            target.write_text("framing\n")
            changes = git("diff", "--full-index")
            folder = work / engine.MAC_CHROMIUM / "patches"
            folder.mkdir(parents=True)
            (folder / "ffmpeg-adts.patch").write_bytes(changes)
            with patch.object(engine, "ROOT", work):
                with self.assertRaises(ValueError):
                    engine.prepare_ffmpeg(work, None)
                target.write_text("source\n")
                receipt = engine.prepare_ffmpeg(work, None)
                state = {"ffmpeg_patch": receipt}
                (work / "prepared.json").write_text(json.dumps(state))
                self.assertEqual(engine.prepare_ffmpeg(work, state), receipt)
                self.assertEqual(target.read_text(), "framing\n")
                target.write_text("local\n")
                with self.assertRaises(ValueError):
                    engine.unpatch_ffmpeg(work)
                self.assertEqual(target.read_text(), "local\n")
                target.write_text("framing\n")
                engine.unpatch_ffmpeg(work)
                self.assertEqual(git("diff", "HEAD"), b"")

    def test_generated_media(self):
        fixtures = engine.ROOT / "tools/fixtures"
        mp4 = (fixtures / "native-media.mp4").read_bytes()
        self.assertIn(b"avc1", mp4)
        self.assertIn(b"mp4a", mp4)
        adts = (fixtures / "native-audio.aac").read_bytes()
        frames = 0
        while adts:
            self.assertGreaterEqual(len(adts), 7)
            self.assertEqual(adts[0], 255)
            self.assertEqual(adts[1] & 0xF6, 0xF0)
            self.assertEqual(adts[2] >> 6, 1)
            length = (adts[3] & 3) << 11 | adts[4] << 3 | adts[5] >> 5
            self.assertGreater(length, 7)
            self.assertLessEqual(length, len(adts))
            adts = adts[length:]
            frames += 1
        self.assertGreater(frames, 80)
