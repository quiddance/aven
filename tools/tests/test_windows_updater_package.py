"""Check the executable shipped by the Windows update packager."""

import base64
import hashlib
import json
import shutil
import struct
import subprocess
import tarfile
import tempfile
import unittest
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

from tools import package_update, windows_custos


def image(machine, *, library):
    data = bytearray(512)
    data[:2] = b"MZ"
    struct.pack_into("<I", data, 60, 128)
    struct.pack_into("<4sHH", data, 128, b"PE\0\0", machine, 1)
    struct.pack_into("<HHH", data, 148, 240, 0x2002 if library else 0x0002, 0x20B)
    return data


class WindowsReleaseTests(unittest.TestCase):
    def candidate(self, arch="arm64"):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        root = Path(temporary.name) / "Aven"
        (root / "locales").mkdir(parents=True)
        (root / "Custos/licenses").mkdir(parents=True)
        target, machine = windows_custos.TARGETS["x64" if arch == "amd64" else arch]
        for name in ("Aven.exe", "aven-updater.exe", *package_update.WINDOWS_LIBRARIES):
            (root / name).write_bytes(image(machine, library=name.endswith(".dll")))
        for name in (
            "icudtl.dat",
            "resources.pak",
            "locales/en-US.pak",
            "AvenIcons.ttf",
            *package_update.WINDOWS_NOTICES,
        ):
            (root / name).write_bytes(b"fixture")
        for name in ("LICENSE", "NOTICE"):
            document = f"Aven-{name}.txt"
            self.assertIn(document, package_update.WINDOWS_NOTICES)
            shutil.copyfile(package_update.ROOT / name, root / document)
        shutil.copyfile(
            package_update.ROOT / "chromium/adblock/THIRD_PARTY_NOTICES.txt", root / "ContentBlockingNotices.txt"
        )
        sdk = {name: hashlib.sha256(b"vendor").hexdigest() for name in package_update.WINDOWS_SDK_NOTICES}
        for name in sdk:
            (root / name).write_bytes(b"vendor")
        replacement = patch.object(package_update, "WINDOWS_SDK_NOTICES", sdk)
        replacement.start()
        self.addCleanup(replacement.stop)
        (root / "AvenUpdaterNotices.txt").write_text(package_update.windows_updater_notices(), encoding="utf-8")
        settings = package_update.update_settings(
            "1.0.0", "https://example.test/feed", base64.b64encode(bytes(32)).decode("ascii")
        )
        (root / "AvenUpdate.json").write_text(json.dumps(settings))
        files = {"bin/custos.dll": windows_custos.digest(root / "custos.dll")}
        for name in (
            "licenses/LICENSE-MIT",
            "licenses/LICENSE-APACHE",
            "licenses/THIRD_PARTY.md",
            "licenses/SQLite.txt",
        ):
            (root / "Custos" / name).write_bytes(b"notice")
            files[name] = hashlib.sha256(b"notice").hexdigest()
        receipt = {
            "schema": 1,
            "target": target,
            "abi": 1,
            "sqlite": 1,
            "c_abi_exit": 0,
            "hardware_c_abi_exit": 0,
            "sqlite_exit": 0,
            "source_before": {"src/lib.rs": "fixture"},
            "source_after": {"src/lib.rs": "fixture"},
            "files": files,
        }
        (root / "Custos/receipt.json").write_text(json.dumps(receipt))
        return SimpleNamespace(
            root=root, os="windows", arch=arch, output=root.parent / "update.tar.gz", url="https://example.test/update"
        )

    def test_nightly_requires_the_bridges_and_excludes_updater_and_browser_data(self):
        for arch in ("amd64", "arm64"):
            root = self.candidate(arch).root
            package_update.check_windows_runtime(root, arch, list(root.rglob("*")))
            for name in ("aven-updater.exe", "AvenUpdate.json", "AvenUpdaterNotices.txt"):
                (root / name).unlink()

            def validate(root=root, arch=arch):
                package_update.check_windows_runtime(root, arch, list(root.rglob("*")), nightly=True)

            with self.assertRaisesRegex(ValueError, "AvenDownloadRepositoryBridge"):
                validate()
            shutil.copyfile(root / "AvenCoreDesktopBridge.dll", root / "AvenDownloadRepositoryBridge.dll")
            validate()
            for name in ("Aven-LICENSE.txt", "Aven-NOTICE.txt"):
                document = root / name
                original = document.read_bytes()
                for data in (None, b"outdated"):
                    with self.subTest(arch=arch, name=name, data=data):
                        if data is None:
                            document.unlink()
                        else:
                            document.write_bytes(data)
                        with self.assertRaisesRegex(ValueError, name):
                            validate()
                    document.write_bytes(original)
            with self.assertRaisesRegex(ValueError, "aven-updater"):
                package_update.check_windows_runtime(root, arch, list(root.rglob("*")))
            for name in ("AvenUpdate.JSON", "AVEN-UPDATER.exe", "register_browser.ps1", "History", "WidevineCdm.dll"):
                (root / name).write_bytes(b"fixture")
                with self.assertRaises(ValueError):
                    validate()
                (root / name).unlink()

    def test_both_architectures_pack_with_their_notices(self):
        for arch in ("arm64", "amd64"):
            with self.subTest(arch=arch), redirect_stdout(StringIO()) as report:
                args = self.candidate(arch)
                package_update.pack(args)
                artifact = json.loads(report.getvalue())
                self.assertEqual(artifact["arch"], arch)
                self.assertEqual(artifact["sha256"], hashlib.sha256(args.output.read_bytes()).hexdigest())
                with tarfile.open(args.output) as archive:
                    self.assertIn("Custos/licenses/THIRD_PARTY.md", archive.getnames())
                    self.assertIn("ContentBlockingNotices.txt", archive.getnames())

    def test_packaged_update_preserves_launcher_and_selectable_icon_artwork(self):
        assets = package_update.ROOT / "platforms/windows/Assets"
        names = ["Aven.ico"] + [
            f"AvenIcons/{variant}.{extension}"
            for variant in ("ivory", "cobalt", "midnight", "ember")
            for extension in ("ico", "png")
        ]
        for arch in ("arm64", "amd64"):
            with self.subTest(arch=arch), redirect_stdout(StringIO()):
                args = self.candidate(arch)
                (args.root / "AvenIcons").mkdir()
                for name in names:
                    shutil.copyfile(assets / name, args.root / name)
                package_update.pack(args)
                with tarfile.open(args.output) as archive:
                    for name in names:
                        with archive.extractfile(name) as bundled:
                            self.assertEqual(bundled.read(), (assets / name).read_bytes(), name)

    def test_rejects_mixed_or_malformed_images_before_replacing_an_archive(self):
        args = self.candidate()
        args.output.write_bytes(b"previous")
        for name, data in (
            ("Aven.exe", image(0x8664, library=False)),
            ("aven-updater.exe", image(0xAA64, library=True)),
            ("AvenWinUI.dll", image(0x8664, library=True)),
            ("chrome_elf.dll", image(0x8664, library=True)),
            ("d3dcompiler_47.dll", image(0x8664, library=True)),
            ("AvenCoreDesktopBridge.dll", image(0xAA64, library=False)),
            ("chrome.dll", b"MZ"),
            ("chrome.dll", image(0xAA64, library=True)[:152]),
            ("chrome.dll", image(0xAA64, library=True)[:154]),
        ):
            with self.subTest(name=name):
                path = args.root / name
                original = path.read_bytes()
                path.write_bytes(data)
                with self.assertRaisesRegex(ValueError, name):
                    package_update.pack(args)
                self.assertEqual(args.output.read_bytes(), b"previous")
                path.write_bytes(original)

    def test_rejects_incomplete_runtime_or_changed_notices(self):
        args = self.candidate("amd64")
        for name in (
            "chrome.dll",
            "chrome_elf.dll",
            "d3dcompiler_47.dll",
            "custos.dll",
            "resources.pak",
            "AvenIcons.ttf",
            "FoundationXML.dll",
            "ContentBlockingNotices.txt",
            "Aven-LICENSE.txt",
            "Aven-NOTICE.txt",
            "WindowsAppSDK-LICENSE.txt",
            "WindowsAppSDK-NOTICE.txt",
        ):
            with self.subTest(name=name):
                path = args.root / name
                original = path.read_bytes()
                path.unlink()
                with self.assertRaisesRegex(ValueError, name):
                    package_update.pack(args)
                path.write_bytes(original)
        (args.root / "Custos/licenses/LICENSE-MIT").write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError, "LICENSE-MIT"):
            package_update.pack(args)
        self.assertFalse(args.output.exists())

    def test_rejects_stale_terms_and_orphaned_dokan(self):
        args = self.candidate()
        for name in ("WindowsAppSDK-NOTICE.txt", "Aven-LICENSE.txt", "ContentBlockingNotices.txt"):
            document = args.root / name
            saved = document.read_bytes()
            document.write_text("outdated")
            with self.assertRaisesRegex(ValueError, name):
                package_update.pack(args)
            document.write_bytes(saved)
        (args.root / "dokan2.dll").write_bytes(b"fixture")
        with self.assertRaisesRegex(ValueError, "vault location"):
            package_update.pack(args)

    def test_rejects_nested_widevine_files_and_directories(self):
        args = self.candidate()
        nested = args.root / "nested"
        nested.mkdir()
        for name in ("WiDeViNeCdM.DLL", "widevine_cdm.dll", "widevinecdmadapter.dll"):
            with self.subTest(name=name):
                component = nested / name
                component.write_bytes(b"fixture")
                with self.assertRaisesRegex(ValueError, "Widevine"):
                    package_update.pack(args)
                component.unlink()
        (nested / "WidevineCdm").mkdir()
        with self.assertRaisesRegex(ValueError, "Widevine"):
            package_update.pack(args)
        self.assertFalse(args.output.exists())

    def test_rejects_unqualified_or_substituted_custos(self):
        args = self.candidate()
        path = args.root / "Custos/receipt.json"
        receipt = json.loads(path.read_text())
        for key, value in (
            ("schema", 2),
            ("target", "x86_64-pc-windows-msvc"),
            ("abi", 0),
            ("sqlite", 0),
            ("hardware_c_abi_exit", None),
            ("c_abi_exit", 1),
            ("sqlite_exit", 1),
            ("source_after", {}),
        ):
            with self.subTest(key=key):
                path.write_text(json.dumps({**receipt, key: value}))
                with self.assertRaisesRegex(ValueError, "Custos receipt"):
                    package_update.pack(args)
        path.write_text(json.dumps(receipt))
        (args.root / "Custos/licenses/SQLite.txt").unlink()
        with self.assertRaisesRegex(ValueError, "SQLite.txt"):
            package_update.pack(args)
        (args.root / "Custos/licenses/SQLite.txt").write_bytes(b"notice")
        with (args.root / "custos.dll").open("ab") as binary:
            binary.write(b"substituted")
        with self.assertRaisesRegex(ValueError, "custos.dll"):
            package_update.pack(args)
        self.assertFalse(args.output.exists())

    def test_rejects_unusable_configuration(self):
        args = self.candidate()
        config = args.root / "AvenUpdate.json"
        valid = json.loads(config.read_text())
        for settings in ({}, {"feed": "http://example.test"}, {"version": "1"}, {"publicKey": "invalid"}):
            with self.subTest(settings=settings):
                config.write_text(json.dumps({**valid, **settings}) if settings else "{}")
                with self.assertRaises(ValueError):
                    package_update.pack(args)
        self.assertFalse(args.output.exists())


class WindowsUpdaterNoticeTests(unittest.TestCase):
    def test_missing_and_modified_notices_prevent_packaging(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory) / "Aven"
            root.mkdir()
            for name in ("LICENSE", "NOTICE"):
                shutil.copyfile(package_update.ROOT / name, root / f"Aven-{name}.txt")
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
