import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import engine  # noqa: E402
import platform_codecs  # noqa: E402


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
        changes = (engine.ROOT / engine.FFMPEG_ADTS).read_text()
        for change in changes.split("diff --git ")[1:]:
            with self.subTest(file=change.splitlines()[0]):
                self.assertRegex(change, r"(?m)^\+.*Aven.*[0-9]+ December 2026")
        self.assertIn("+#define CONFIG_AAC_DEMUXER 1", changes)
        for source in ("aacdec", "apetag", "img2"):
            self.assertIn(f'+      "libavformat/{source}.c",', changes)
        self.assertNotRegex(changes, r"(?m)^\+.*(?:CONFIG_.*_DECODER|libavcodec/)")

    def test_windows_args_fail_closed_for_stale_or_overridden_profiles(self):
        source = (engine.ROOT / "platforms/windows/args.gn").read_text()
        for arch in ("arm64", "x64"):
            args = source.replace('target_cpu = "arm64"', f'target_cpu = "{arch}"')
            platform_codecs.check_windows_args(args, arch)
            for assignment in (
                "enable_widevine = false",
                "bundle_widevine_cdm = false",
                "media_use_openh264 = false",
                "rtc_use_h264 = false",
                "enable_ffmpeg_video_decoders = false",
                'ffmpeg_branding = "Chromium"',
                "proprietary_codecs = true",
            ):
                with self.subTest(arch=arch, flag=assignment), self.assertRaises(ValueError):
                    platform_codecs.check_windows_args(args.replace(assignment, "# " + assignment), arch)
            for extra in ('ffmpeg_branding = "Chrome"', "enable_widevine = true", "rtc_use_h264 = true"):
                with self.subTest(extra=extra), self.assertRaises(ValueError):
                    platform_codecs.check_windows_args(args + extra, arch)
            changes = (engine.ROOT / engine.FFMPEG_ADTS).read_text()
            self.assertIn(f"+++ b/chromium/config/Chromium/win/{arch}/config_components.h", changes)
            self.assertIn(f"+++ b/chromium/config/Chromium/win/{arch}/libavformat/demuxer_list.c", changes)

    def test_windows_args_require_standalone_literals(self):
        args = (engine.ROOT / "platforms/windows/args.gn").read_text()
        platform_codecs.check_windows_args(args.replace("rtc_use_h264 = false", "  rtc_use_h264=false # off"), "arm64")
        platform_codecs.check_windows_args(args + 'label = "{not a scope}" # {\n', "arm64")
        cpu = 'target_cpu = "arm64"'
        for scope in ("if (false)", "scope ="):
            with self.assertRaises(ValueError):
                platform_codecs.check_windows_args(args.replace(cpu, scope + " {\n" + cpu + "\n}"), "arm64")
        with self.assertRaises(ValueError):
            platform_codecs.check_windows_args(args + 'import("//local/settings.gni")\n', "arm64")
        for key, suffix in (
            ("enable_widevine = false", " || true"),
            ("rtc_use_h264 = false", " || true # misleading literal"),
            ("rtc_use_h264 = false", " # continued\n\n || true"),
            ("media_use_openh264 = false", "== false"),
            ("proprietary_codecs = true", " && false"),
            ('ffmpeg_branding = "Chromium"', ' + "Extra"'),
            ("enable_widevine = false", "\nif (true) { enable_widevine = true }"),
            ("enable_widevine = false", '\nlabel = "#value" enable_widevine = true'),
        ):
            with self.subTest(key=key, suffix=suffix), self.assertRaisesRegex(ValueError, "literal"):
                platform_codecs.check_windows_args(args.replace(key, key + suffix), "arm64")

    @unittest.skipUnless(shutil.which("c++"), "C++20 compiler required")
    def test_shared_adts_offset_handles_raw_ordinary_crc_and_invalid_frames(self):
        changes = (engine.ROOT / engine.PLATFORM_CODECS).read_text()
        body = changes.split("+constexpr std::optional<size_t> AacAccessUnitOffset(", 1)[1].split("\n+}", 1)[0]
        self.assertTrue(all(line.startswith("+") for line in body.splitlines()[1:]))
        source = (
            """
#include <cstdint>
#include <optional>
#include <span>
namespace base { using std::span; }
using std::size_t;
constexpr std::optional<size_t> AacAccessUnitOffset("""
            + body.replace("\n+", "\n")
            + """
}
constexpr uint8_t raw[] = {0x01, 0x42};
constexpr uint8_t sync_only[] = {0xff, 0xf1, 0x50, 0x80, 0x01, 0x60, 0, 0};
constexpr uint8_t plain[] = {0xff, 0xf1, 0x50, 0x80, 0x01, 0, 0, 0};
constexpr uint8_t crc[] = {0xff, 0xf0, 0x50, 0x80, 0x01, 0x40, 0, 0, 0, 0};
constexpr uint8_t short_crc[] = {0xff, 0xf0, 0x50, 0x80, 0x01, 0, 0, 0};
constexpr uint8_t multi[] = {0xff, 0xf1, 0x50, 0x80, 0x01, 0, 1, 0};
static_assert(AacAccessUnitOffset(raw) == 0);
static_assert(AacAccessUnitOffset(sync_only) == 0);
static_assert(AacAccessUnitOffset(plain) == 7);
static_assert(AacAccessUnitOffset(crc) == 9);
static_assert(!AacAccessUnitOffset(short_crc));
static_assert(!AacAccessUnitOffset(multi));
"""
        )
        subprocess.run(["c++", "-std=c++20", "-fsyntax-only", "-x", "c++", "-"], input=source, text=True, check=True)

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
            folder = work / engine.FFMPEG_ADTS.parent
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

            changes_path = folder / "ffmpeg-adts.patch"
            with self.assertRaisesRegex(ValueError, "Expected FFmpeg"):
                platform_codecs.stage_windows_ffmpeg(repo, changes_path)
            self.assertEqual(target.read_text(), "source\n")
            revision = git("rev-parse", "HEAD").decode().strip()
            with patch.object(platform_codecs, "FFMPEG_REVISION", revision):
                for _ in range(2):
                    platform_codecs.stage_windows_ffmpeg(repo, changes_path)
                    self.assertEqual(target.read_text(), "framing\n")
                target.write_text("prior framing\n")
                prior = git("diff", "--full-index")
                with patch.object(platform_codecs, "previous_adts_patch", return_value=prior):
                    changes_path.write_bytes(changes.replace(b"-source", b"-missing"))
                    with self.assertRaises(subprocess.CalledProcessError):
                        platform_codecs.stage_windows_ffmpeg(repo, changes_path)
                    self.assertEqual(target.read_text(), "prior framing\n")
                    changes_path.write_bytes(changes)
                    platform_codecs.stage_windows_ffmpeg(repo, changes_path)
                    self.assertEqual(target.read_text(), "framing\n")
                    target.write_text("prior framing with local changes\n")
                    with self.assertRaisesRegex(ValueError, "Unexpected FFmpeg edit"):
                        platform_codecs.stage_windows_ffmpeg(repo, changes_path)
                    self.assertEqual(target.read_text(), "prior framing with local changes\n")
                target.write_text("unrecognized edit\n")
                with self.assertRaisesRegex(ValueError, "Unexpected FFmpeg edit"):
                    platform_codecs.stage_windows_ffmpeg(repo, changes_path)
                self.assertEqual(target.read_text(), "unrecognized edit\n")
                git("add", "input")
                target.write_text("source\n")
                with self.assertRaisesRegex(ValueError, "staged FFmpeg"):
                    platform_codecs.stage_windows_ffmpeg(repo, changes_path)
                self.assertEqual(target.read_text(), "source\n")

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
