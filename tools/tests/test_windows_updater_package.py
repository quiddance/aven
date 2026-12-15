"""Check the executable shipped by the Windows update packager."""

import base64
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

from tools import package_update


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
                self.assertEqual({p.name for p in root.iterdir()}, {"Aven.exe", "aven-updater.exe", "AvenUpdate.json"})
