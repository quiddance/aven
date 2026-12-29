import hashlib
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path
from zipfile import ZipFile

SOURCE = Path(__file__).resolve().parents[1] / "windows_installer.py"
SPEC = importlib.util.spec_from_file_location("installer", SOURCE)
installer = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(installer)


class WindowsInstallerTests(unittest.TestCase):
    def test_bound_setup_inputs(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            source = work / "payload.zip"
            identities = []
            for text in ("terms one", "terms two"):
                with ZipFile(source, "w") as archive:
                    archive.writestr("Nightly.json", json.dumps({"version": "2026.12.30"}))
                    archive.writestr("windows-runtime.json", "[]")
                    for name in installer.TERMS:
                        archive.writestr(name, text)
                installer.prepare(source, work)
                fields = (work / "Config").read_text().splitlines()
                self.assertEqual(
                    fields[:3],
                    ["2026.12.30", str(source.stat().st_size), hashlib.sha256(source.read_bytes()).hexdigest()],
                )
                self.assertEqual(fields[3], hashlib.sha256(b"[]").hexdigest())
                self.assertEqual(len(set(fields[5:])), 2)
                self.assertEqual((work / "Terms").read_text().count(text), 3)
                identities.append(fields[4])
            self.assertNotEqual(*identities)
            with ZipFile(source, "a") as archive:
                archive.writestr("Setup.ps1", "obsolete")
            with self.assertRaisesRegex(ValueError, "standalone"):
                installer.prepare(source, work)
