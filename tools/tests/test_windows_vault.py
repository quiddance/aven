import importlib.util
import json
import shutil
import tarfile
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path
from unittest.mock import patch
from zipfile import ZipFile

MODULE_PATH = Path(__file__).resolve().parents[1] / "windows_vault.py"
SPEC = importlib.util.spec_from_file_location("windows_vault", MODULE_PATH)
vault = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(vault)
ARCHIVE = MODULE_PATH.parents[1] / ".local/windows-vault-provider/downloads/cppcryptfs-v1.4.5.2.zip"
DOKAN_ARCHIVE = ARCHIVE.with_name("dokany-v2.3.1.1000.zip")


class WindowsVaultTests(unittest.TestCase):
    def test_distribution_requires_matching_notices_and_source(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            storage = root / "PrivateStorage"
            storage.mkdir()
            with self.assertRaisesRegex(ValueError, "manifest"):
                vault.check_distribution(root, "arm64")
            files = {}
            pins = vault.distribution_pins("arm64")
            for name in (
                *pins,
                "AvenVaultProvider.exe",
                "AvenVaultControl.exe",
                "dokan2.dll",
                "notices/cppcryptfs-LICENSE.txt",
                "notices/OpenSSL-LICENSE.txt",
                "notices/RapidJSON-LICENSE.txt",
            ):
                path = storage / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(name)
                files[name] = vault.digest(path)
            manifest = storage / "manifest.json"
            data = dict(
                schema=1, architecture="arm64", cppcryptfs=vault.VERSION, dokan=vault.DOKAN_VERSION, files=files
            )
            manifest.write_text(json.dumps(data))
            with self.assertRaisesRegex(ValueError, "outdated"):
                vault.check_distribution(root, "arm64")
            with patch.object(vault, "distribution_pins", return_value={k: files[k] for k in pins}):
                vault.check_distribution(root, "arm64")
                (storage / "notices/Dokany-LGPL.txt").write_text("changed")
                with self.assertRaisesRegex(ValueError, "differs"):
                    vault.check_distribution(root, "arm64")
                del files["notices/Dokany-LGPL.txt"]
                manifest.write_text(json.dumps(data))
                with self.assertRaisesRegex(ValueError, "outdated"):
                    vault.check_distribution(root, "arm64")

    def test_unpack_openssl_preserves_build_script_and_nested_sources(self):
        with tempfile.TemporaryDirectory() as temporary:
            cache = Path(temporary)
            archive = cache / "downloads/openssl-3.5.9.tar.gz"
            archive.parent.mkdir()
            source = cache / "fixture"
            (source / "include").mkdir(parents=True)
            (source / "Configure").write_text("fixture")
            (source / "Configure").chmod(0o755)
            (source / "include/version.h").write_text("version")
            with tarfile.open(archive, "w:gz") as writer:
                writer.add(source, arcname="openssl-3.5.9")
            with patch.dict(vault.OPENSSL, sha256=vault.digest(archive)):
                vault.unpack_openssl(cache)
            result = cache / "source/openssl-3.5.9"
            self.assertEqual((result / "include/version.h").read_text(), "version")
            self.assertEqual((result / "Configure").read_text(), "fixture")
            self.assertTrue((result / "Configure").stat().st_mode & 0o100)

    def test_replacement_refuses_drift(self):
        with self.assertRaises(ValueError):
            vault.replace("not the pinned source", "old", "new")
        with self.assertRaises(ValueError):
            vault.replace("old old", "old", "new")

    @unittest.skipUnless(ARCHIVE.is_file(), "pinned dependency cache not present")
    def test_patch_keeps_filesystem_engine_unchanged_and_is_not_reapplied(self):
        self.assertEqual(vault.digest(ARCHIVE), "21e274f6ded94def4ad1ab8c2ff7634975da6599cc6eaecf66a1e5c1eac827bd")
        with tempfile.TemporaryDirectory() as temporary:
            with ZipFile(ARCHIVE) as archive:
                archive.extractall(temporary)
            root = Path(temporary) / "cppcryptfs-1.4.5.2"
            before = {path.relative_to(root): vault.digest(path) for path in root.rglob("*") if path.is_file()}
            vault.patch_source(root)
            changed = {relative for relative, old_hash in before.items() if vault.digest(root / relative) != old_hash}
            self.assertEqual(
                changed,
                {
                    Path("libipc/common.h"),
                    Path("libipc/common.cpp"),
                    Path("libipc/client.cpp"),
                    Path("cppcryptfs/cppcryptfs.cpp"),
                    Path("cppcryptfs/cppcryptfs.h"),
                    Path("cppcryptfs/ui/CryptSettings.cpp"),
                    Path("cppcryptfs/ui/CryptPropertySheet.cpp"),
                    Path("cppcryptfs/ui/CryptPropertySheet.h"),
                    Path("cppcryptfs/ui/MountPropertyPage.cpp"),
                },
            )
            settings = (root / "cppcryptfs/ui/CryptSettings.cpp").read_text()
            self.assertIn("key == WARN_IF_IN_USE_ON_DISMOUNT)\n        val = 1;", settings)
            receiver = (root / "cppcryptfs/ui/CryptPropertySheet.cpp").read_text()
            self.assertIn("Create(nullptr, WS_POPUP | WS_DISABLED, WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW)", receiver)
            self.assertNotIn("HWND_MESSAGE", receiver)
            self.assertNotIn("SetParent(", receiver)
            self.assertIn("RunModalLoop(MLF_NOIDLEMSG | MLF_NOKICKIDLE)", receiver)
            self.assertNotIn("CPropertySheet::DoModal()", receiver)
            self.assertNotIn("EndDialog(IDCLOSE)", receiver)
            self.assertNotIn("ShowWindow(SW_SHOW)", receiver)
            # OnInitDialog's FALSE is only focus semantics. The sticky failure
            # must bypass both startup command processing and the receiver loop.
            mount = (root / "cppcryptfs/ui/MountPropertyPage.cpp").read_text()
            init = mount.split("BOOL CMountPropertyPage::OnInitDialog()", 1)[1].split(
                "void CMountPropertyPage::DeviceChange()", 1
            )[0]
            lock_failure = init.split("if (!m_password.ArePasswordBuffersLocked()) {", 1)[1].split("}", 1)[0]
            self.assertIn("theApp.m_bAvenStartupFailed = true;", lock_failure)
            self.assertIn("return FALSE;", lock_failure)
            self.assertNotIn("MessageBox", lock_failure)
            self.assertNotIn("ProcessCommandLine", lock_failure)
            self.assertNotIn("return TRUE;", init)
            self.assertIn("return FALSE;  // This hidden receiver never requests keyboard focus.", init)
            self.assertLess(init.index("theApp.m_bAvenStartupFailed = false;"), init.index("ProcessCommandLine"))
            loop = receiver.split("INT_PTR CCryptPropertySheet::DoModal()", 1)[1].split(
                "BOOL CCryptPropertySheet::OnCopyData", 1
            )[0]
            self.assertLess(loop.index("if (theApp.m_bAvenStartupFailed)"), loop.index("StartBackendReceiver"))
            self.assertLess(loop.index("StartBackendReceiver"), loop.index("RunModalLoop"))
            failure = loop.split("if (theApp.m_bAvenStartupFailed)", 1)[1].split("}", 1)[0]
            self.assertIn("DestroyWindow();", failure)
            self.assertIn("return -1;", failure)
            app = (root / "cppcryptfs/cppcryptfs.cpp").read_text()
            self.assertNotIn("StartNamedPipeServer();", app.split("BOOL CcppcryptfsApp::InitInstance()", 1)[1])
            self.assertEqual(app.count('FindWindow(L"#32770", AvenProviderWindowName().c_str())'), 2)
            self.assertNotIn("AvenBackendReceiver", app)
            self.assertNotIn("SetWindowsHookEx", app)
            self.assertNotIn("SetForegroundWindow", app)
            app_header = (root / "cppcryptfs/cppcryptfs.h").read_text()
            self.assertIn("m_bAvenStartupFailed ? ERROR_NOT_ENOUGH_MEMORY : result", app_header)
            self.assertIn("m_bAvenStartupFailed = true;", app_header)
            self.assertNotIn("AvenFocusHook", app_header)
            self.assertEqual(vault.digest(root / "libipc/AvenProviderIdentity.h"), vault.digest(vault.IDENTITY))
            with self.assertRaises(ValueError):
                vault.patch_source(root)
            self.assertEqual(
                vault.digest(root / "libcppcryptfs/config/cryptconfig.cpp"),
                before[Path("libcppcryptfs/config/cryptconfig.cpp")],
            )
            vault.projects(root, Path("D:/Dokan"), Path("D:/RapidJSON"), Path("D:/OpenSSL"))
            for name in ("cppcryptfs", "cppcryptfsctl", "libcommonutil", "libcppcryptfs", "libipc"):
                project = root / name / f"{name}.vcxproj"
                ET.parse(project)
                text = project.read_text()
                self.assertIn("$(AvenVaultBuildRoot)\\bin\\", text)
                self.assertIn(f"$(AvenVaultBuildRoot)\\obj\\{name}\\", text)

    def test_changed_driver_cannot_create_a_package(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            driver = root / "Dokan_ARM64.msi"
            driver.write_bytes(b"not the signed installer")
            destination = root / "package"
            with self.assertRaisesRegex(ValueError, "Driver installer hash"):
                vault.package(root, root / "bin", destination, driver, "arm64")
            self.assertFalse(destination.exists())

    @unittest.skipUnless(DOKAN_ARCHIVE.is_file(), "pinned Dokany cache not present")
    def test_dokan_patch_changes_only_reparse_access_and_refuses_drift(self):
        with tempfile.TemporaryDirectory() as temporary:
            cache = Path(temporary)
            (cache / "downloads").mkdir()
            shutil.copyfile(DOKAN_ARCHIVE, cache / "downloads" / DOKAN_ARCHIVE.name)
            with ZipFile(DOKAN_ARCHIVE) as archive:
                archive.extractall(cache / "source")
            source = cache / "source/dokany-2.3.1.1000"
            mount = source / "dokan/mount.c"
            original = mount.read_bytes()
            vault.patch_dokan(source)
            self.assertEqual(
                mount.read_bytes(),
                original.replace(
                    b"CreateFile(MountPoint, GENERIC_WRITE, 0, NULL, OPEN_EXISTING,",
                    b"CreateFile(MountPoint, FILE_WRITE_ATTRIBUTES, 0, NULL, OPEN_EXISTING,",
                ),
            )
            records = vault.verify_dokan(cache)
            self.assertEqual(records["dokan/mount.c"], vault.DOKAN_MOUNT_AFTER)
            with self.assertRaisesRegex(ValueError, "already patched"):
                vault.patch_dokan(source)
            untouched = source / "dokan/dokan.c"
            original_untouched = untouched.read_bytes()
            untouched.write_bytes(original_untouched + b"\n")
            with self.assertRaisesRegex(ValueError, "source changed: dokan/dokan.c"):
                vault.verify_dokan(cache)
            untouched.write_bytes(original_untouched)
            (source / "dokan/unreviewed.c").write_bytes(b"unexpected source")
            with self.assertRaisesRegex(ValueError, "source membership changed"):
                vault.verify_dokan(cache)


if __name__ == "__main__":
    unittest.main()
