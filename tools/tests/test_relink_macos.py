import hashlib
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import relink_macos as relink  # noqa: E402


class RelinkTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.app = self.root / "Input.app"
        self.app.mkdir()

    def test_kit_verifies_before_use(self):
        path = self.root / "source"
        path.write_bytes(b"test")
        manifest = {"schema": 1, "target": "macos-arm64", "sha256": {"source": hashlib.sha256(b"test").hexdigest()}}
        (self.root / "sources.json").write_text(json.dumps(manifest))
        self.assertEqual(relink.verify_kit(self.root), manifest)
        path.write_bytes(b"different")
        with self.assertRaises(ValueError):
            relink.verify_kit(self.root)
        for name in ["../other", "/etc/hosts"]:
            with self.assertRaises(ValueError):
                relink.checked_path(self.root, Path(name))
        (self.root / "link").symlink_to(path)
        with self.assertRaises(ValueError):
            relink.checked_path(self.root, Path("link"))

    def test_only_new_sibling_outputs(self):
        link = self.root / "missing.app"
        link.symlink_to(self.root / "does-not-exist")
        for output in [self.app, link, self.app / "New.app", self.root / "not-app"]:
            with self.assertRaises(ValueError):
                relink.output_slot(self.app, output)
        expected = self.root / "Local.app"
        self.assertEqual(relink.output_slot(self.app, expected), (self.app, expected))

    def test_homebrew_alias_resolves_to_bundled_filename(self):
        path = self.root / "libhogweed.7.dylib"
        path.symlink_to("libhogweed.7.0.dylib")
        target = self.app / "test.dylib"
        other = self.root / target.name
        target.write_bytes(b"old")
        other.write_bytes(b"new")
        name = "@loader_path/libhogweed.7.0.dylib"
        with (
            patch.object(relink.engine, "run") as run,
            patch.object(relink, "libraries", side_effect=[["old", name], ["new", str(path)]]),
        ):
            relink.substitute(target, other)
        run.assert_called_with("install_name_tool", "-id", "old", "-change", str(path), name, target)

    def test_unbundled_dependency_cannot_replace_input(self):
        target = self.app / "example.dylib"
        target.write_text("original")
        replacement = self.root / target.name
        replacement.write_text("local")
        with (
            patch.object(relink.engine, "run"),
            patch.object(relink, "libraries", side_effect=[["old"], ["new", "/opt/local/libextra.dylib"]]),
            self.assertRaisesRegex(ValueError, "Review new dependency"),
        ):
            relink.substitute(target, replacement)
        self.assertEqual(target.read_text(), "original")

    @unittest.skipUnless(sys.platform == "darwin" and os.uname().machine == "arm64", "Apple silicon")
    def test_replaces_a_real_compatible_library_in_a_separate_copy(self):
        import plistlib

        lib = "libexample.1.dylib"
        resources = self.app / relink.RESOURCES
        folder = self.app / relink.FRAMEWORKS / "VPN"
        main = self.app / "Contents/MacOS/Probe"
        for directory in (resources / "Libraries", folder, main.parent):
            directory.mkdir(parents=True)
        manifest = {"vpn": [{"name": lib}]}
        (resources / "Libraries/source.json").write_text(json.dumps(manifest))
        (resources / "AvenUpdate.json").write_text("{}")
        info = {
            "CFBundleIdentifier": "dev.example.probe",
            "CFBundleExecutable": main.name,
            "CFBundlePackageType": "APPL",
        }
        (self.app / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
        for output, number in [(folder / lib, 3), (self.root / lib, 7)]:
            install = "@executable_path/../Frameworks/VPN/" + lib if number == 3 else str(output)
            subprocess.run(
                ["cc", "-dynamiclib", "-x", "c", "-", "-install_name", install, "-o", output],
                input=f"int answer(void) {{ return {number}; }}".encode(),
                check=True,
            )
        subprocess.run(
            ["cc", "-x", "c", "-", "-x", "none", folder / lib, "-o", main],
            input=b"extern int answer(void); int main(void) {return answer();}",
            check=True,
        )
        subprocess.run(["codesign", "--force", "--deep", "--sign", "-", self.app], check=True)
        dest = self.root / "Local.app"
        relink.relink(manifest, self.app, dest, None, [self.root / lib])
        self.assertTrue((resources / "AvenUpdate.json").is_file())
        self.assertFalse((dest / relink.RESOURCES / "AvenUpdate.json").exists())
        for app, expected in [(self.app, 3), (dest, 7)]:
            self.assertEqual(subprocess.run([app / main.relative_to(self.app)], check=False).returncode, expected)
