"""Check the executable shipped by the Windows update packager."""

import base64
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

from tools import package_update


class WindowsUpdaterNoticeTests(unittest.TestCase):
    def test_missing_and_modified_notices_prevent_packaging(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory) / "Aven"
            root.mkdir()
            for path in package_update.paths(root, "windows"):
                path.write_bytes(b"fixture")
            args = SimpleNamespace(
                root=root,
                os="windows",
                arch="arm64",
                output=root.parent / "test.tar.gz",
                url="https://example.test/app",
            )
            for data in (None, "modified"):
                if data:
                    (root / "AvenUpdaterNotices.txt").write_text(data)
                with self.assertRaisesRegex(ValueError, "AvenUpdaterNotices"):
                    package_update.pack(args)
                self.assertFalse(args.output.exists())
            args.output.write_bytes(b"previous")
            for name in ("nested/User Data/Default/Cookies", "nested/WorkSpace.json", "nested/PROFILE one/secret"):
                with self.subTest(name=name):
                    path = root / name
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_bytes(b"fixture")
                    with self.assertRaisesRegex(ValueError, "browser data"):
                        package_update.pack(args)
                    self.assertEqual(args.output.read_bytes(), b"previous")
                    shutil.rmtree(root / "nested")
            notices = package_update.windows_updater_notices()
            module = (package_update.ROOT / "updater/go.mod").read_text(encoding="utf-8")
            dependency = next(line for line in module.splitlines() if "golang.org/x/sys " in line)
            self.assertIn(dependency.removeprefix("require ").strip(), notices)
            self.assertIn("Copyright 2009 The Go Authors.", notices)


@unittest.skipUnless(
    all(shutil.which(tool) for tool in ("go", "llvm-rc", "llvm-cvtres", "llvm-readobj")),
    "Windows packaging requires Go and LLVM resource tools",
)
class WindowsUpdaterPackageTests(unittest.TestCase):
    def test_helper_runs_at_browser_privilege_level(self):
        for arch, machine in (("arm64", "ARM64"), ("amd64", "x86-64")):
            with self.subTest(arch=arch), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                (root / "Aven.exe").write_bytes(b"fixture")
                package_update.configure(
                    SimpleNamespace(
                        root=root,
                        os="windows",
                        arch=arch,
                        version="1.0.0",
                        feed="https://updates.example.test/feed",
                        public_key=base64.b64encode(bytes(32)).decode("ascii"),
                    )
                )
                helper = root / "aven-updater.exe"
                resources = subprocess.check_output(["llvm-readobj", "--coff-resources", helper], text=True)
                self.assertIn(f"Format: COFF-{machine}", resources)
                self.assertIn("Type: MANIFEST (ID 24)", resources)
                self.assertIn("Name: (ID 1)", resources)
                self.assertIn(b'<requestedExecutionLevel level="asInvoker" uiAccess="false"', helper.read_bytes())
                self.assertEqual(
                    {p.name for p in root.iterdir()},
                    {"Aven.exe", "aven-updater.exe", "AvenUpdate.json", "AvenUpdaterNotices.txt"},
                )
                self.assertEqual(
                    (root / "AvenUpdaterNotices.txt").read_text(encoding="utf-8"),
                    package_update.windows_updater_notices(),
                )
