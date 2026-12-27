"""The nested macOS installer has an independent executable and bundle identity."""

import importlib.util
import plistlib
import tempfile
import unittest
from pathlib import Path

SPEC = importlib.util.spec_from_file_location("package_update", Path(__file__).parents[1] / "package_update.py")
PACKAGE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PACKAGE)


class MacInstallerPackageTests(unittest.TestCase):
    def test_distribution_licenses_match_the_source_revision(self):
        for platform in ("darwin", "linux", "windows"):
            with self.subTest(platform=platform), tempfile.TemporaryDirectory() as folder:
                root = Path(folder)
                terms = root / "Contents/Resources/Libraries" if platform == "darwin" else root
                terms.mkdir(parents=True, exist_ok=True)
                for name in ("LICENSE", "NOTICE"):
                    with self.assertRaisesRegex(ValueError, name):
                        PACKAGE.check_aven_notices(root, platform)
                    (terms / f"Aven-{name}.txt").write_bytes((PACKAGE.ROOT / name).read_bytes())
                PACKAGE.check_aven_notices(root, platform)
                (terms / "Aven-LICENSE.txt").write_text("Mozilla Public License Version 2.0")
                with self.assertRaisesRegex(ValueError, "LICENSE"):
                    PACKAGE.check_aven_notices(root, platform)

    def test_installer_is_ready_for_separate_signing(self):
        with tempfile.TemporaryDirectory() as folder:
            helper = Path(folder) / "aven-updater"
            helper.write_bytes(b"unsigned")
            helper.chmod(0o755)
            info = {
                "CFBundleIdentifier": "dev.aven.browser.rehearsal",
                "CFBundleVersion": "314",
                "CFBundleShortVersionString": "1.2.3",
                "LSFileQuarantineEnabled": True,
            }
            PACKAGE.stage_mac_installer(helper, info)
            contents = helper.parent / "Aven Installer.app/Contents"
            metadata = plistlib.loads((contents / "Info.plist").read_bytes())
            self.assertEqual(metadata["CFBundleIdentifier"], "dev.aven.browser.rehearsal.installer")
            self.assertEqual(metadata["CFBundleVersion"], "314")
            self.assertEqual(metadata["CFBundleShortVersionString"], "1.2.3")
            self.assertTrue(metadata["LSBackgroundOnly"])
            self.assertTrue(info["LSFileQuarantineEnabled"])
            self.assertNotIn("LSFileQuarantineExcludedPathPatterns", info)
            installer = contents / "MacOS" / metadata["CFBundleExecutable"]
            self.assertTrue(installer.stat().st_mode & 0o111)
            self.assertFalse(installer.samefile(helper))
            helper.write_bytes(b"signed")
            self.assertEqual(installer.read_bytes(), b"unsigned")
