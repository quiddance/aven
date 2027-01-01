import hashlib
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from zipfile import ZipFile

SOURCE = Path(__file__).resolve().parents[1] / "windows_installer.py"
SPEC = importlib.util.spec_from_file_location("installer", SOURCE)
installer = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(installer)


class WindowsInstallerTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.source = self.root / "payload.zip"
        files = {"Runtime.dll": ["bin/Runtime.dll", hashlib.sha256(b"runtime").hexdigest()]}
        self.inventory = json.dumps([{"files": files}]).encode()
        pin = patch.object(installer, "RUNTIME_SHA256", hashlib.sha256(self.inventory).hexdigest())
        pin.start()
        self.addCleanup(pin.stop)

    def payload(self, channel="nightly", version="2026.12.30", **overrides):
        identity = dict(channel=channel, version=version, os="windows", arch="x64", signed=False)
        entries = {name: name for name in installer.REQUIRED + installer.TERMS}
        entries.update(
            {
                channel.title() + ".json": json.dumps(identity),
                "Runtime.dll": b"runtime",
                "windows-runtime.json": self.inventory,
            }
        )
        with ZipFile(self.source, "w") as archive:
            for name, data in (entries | overrides).items():
                archive.writestr(name, data)

    def test_bound_setup_inputs(self):
        for channel, version, appid in (
            ("nightly", "2026.12.30", "Quiddance.Aven.Nightly.Setup"),
            ("stable", "1.2.0", "Quiddance.Aven.Setup"),
        ):
            self.payload(channel, version)
            installer.prepare(self.source, self.root, channel)
            fields = (self.root / "Config").read_text().splitlines()
            self.assertEqual(
                fields[:4],
                [
                    version,
                    str(self.source.stat().st_size),
                    hashlib.sha256(self.source.read_bytes()).hexdigest(),
                    channel,
                ],
            )
            self.assertEqual(len(set(fields[4:])), 2)
            self.assertIn(f'name="{appid}"', (self.root / "app.manifest").read_text())
            terms = (self.root / "Terms").read_text(encoding="utf-8")
            self.assertIn("Aven installation terms", terms)
            for name in installer.TERMS:
                self.assertIn(name, terms)

    def test_arm64_nightly_requires_matching_identity_and_inventory(self):
        self.payload()
        with self.assertRaises(ValueError):
            installer.prepare(self.source, self.root, "nightly", "arm64")
        identity = dict(channel="nightly", arch="arm64", os="windows", signed=False, version="2027.1.1")
        self.payload(**{"Nightly.json": json.dumps(identity)})
        for arch in ("x64", "arm64"):
            with self.assertRaises(ValueError):
                installer.prepare(self.source, self.root, "nightly", arch)
        with patch.object(installer, "ARM64_RUNTIME_SHA256", hashlib.sha256(self.inventory).hexdigest()):
            installer.prepare(self.source, self.root, "nightly", "arm64")
            self.assertIn('processorArchitecture="arm64"', (self.root / "app.manifest").read_text())
            identity["channel"] = "stable"
            self.payload("stable", **{"Stable.json": json.dumps(identity)})
            with self.assertRaises(ValueError):
                installer.prepare(self.source, self.root, "stable", "arm64")

    def test_wrong_or_mixed_channel(self):
        self.payload()
        for other in ("stable", "preview"):
            with self.assertRaises(ValueError):
                installer.prepare(self.source, self.root, other)
        for extra in ({"stable.json": "{}"}, {"Nightly.json": '{"channel":"stable"}'}):
            self.payload(**extra)
            with self.assertRaises(ValueError):
                installer.prepare(self.source, self.root, "nightly")
        self.payload(version="2026.2.30")
        with self.assertRaises(ValueError):
            installer.prepare(self.source, self.root, "nightly")

    def test_refuse_changed_runtime_or_reserved_files(self):
        for key in (
            "windows-runtime.json",
            "Runtime.dll",
            "Setup.ps1",
            "install_access.ps1",
            "Uninstall.exe",
            "Installation-terms.txt",
            "runtime.dll",
            ".aven-nightly-files",
        ):
            self.payload(**{key: "unexpected"})
            with self.subTest(key=key), self.assertRaises(ValueError):
                installer.prepare(self.source, self.root, "nightly")
