import importlib.util
import json
import os
import struct
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location(
    "windows_custos", Path(__file__).resolve().parents[1] / "windows_custos.py"
)
custos = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(custos)


def dll(machine=0xAA64):
    data = bytearray(2048)
    data[:2] = b"MZ"
    struct.pack_into("<I", data, 0x3C, 128)
    data[128:132] = b"PE\0\0"
    struct.pack_into("<HH", data, 132, machine, 1)
    struct.pack_into("<HH", data, 148, 240, 0x2000)
    struct.pack_into("<H", data, 152, 0x20B)
    struct.pack_into("<II", data, 152 + 112, 4096, 128)
    struct.pack_into("<IIII", data, 392 + 8, 1536, 4096, 1536, 512)
    struct.pack_into("<I", data, 512 + 24, 2)
    struct.pack_into("<I", data, 512 + 32, 4160)
    struct.pack_into("<II", data, 576, 4192, 4224)
    data[608:626] = b"custos_abi_version\0"
    data[640:657] = b"custos_has_sqlite\0"
    return bytes(data)


class WindowsCustosTests(unittest.TestCase):
    def package(self, root):
        for name in custos.SOURCES:
            path = root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("fixture", encoding="utf-8")
        (root / "include/custos.h").write_text(
            "uint32_t custos_abi_version(void);\nuint32_t custos_has_sqlite(void);\n"
        )
        (root / "metadata/Cargo.toml").write_text('[package]\nversion = "0.1.0"\n')
        (root / "bin").mkdir()
        (root / "bin/custos.dll").write_bytes(dll())
        files = {p.relative_to(root).as_posix(): custos.digest(p) for p in root.rglob("*") if p.is_file()}
        sources = {source: files[name] for name, source in custos.SOURCES.items()}
        receipt = {
            "schema": 1,
            "version": "0.1.0",
            "target": "aarch64-pc-windows-msvc",
            "abi": 1,
            "sqlite": 1,
            "c_abi_exit": 0,
            "hardware_c_abi_exit": 0,
            "sqlite_exit": 0,
            "source_before": sources,
            "source_after": sources.copy(),
            "files": files,
            "pe": custos.pe_metadata(root / "bin/custos.dll"),
        }
        (root / "receipt.json").write_text(json.dumps(receipt))
        return receipt

    def test_stage_preserves_source_and_creates_independent_outputs(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            package = root / "package"
            package.mkdir()
            self.package(package)
            custos.stage(package, "arm64", root / "overlay", root / "out")
            unchanged = [root / "overlay/custos_windows_client.cc", root / "out/custos.dll"]
            for path in unchanged:
                os.utime(path, (1_600_000_000, 1_600_000_000))
            stamps = [(path.stat().st_ino, path.stat().st_mtime_ns) for path in unchanged]
            custos.stage(package, "arm64", root / "overlay", root / "out")
            self.assertEqual(stamps, [(path.stat().st_ino, path.stat().st_mtime_ns) for path in unchanged])
            self.assertEqual((root / "out/custos.dll").read_bytes(), dll())
            self.assertFalse((root / "out/custos.dll").samefile(package / "bin/custos.dll"))
            self.assertTrue((root / "overlay/custos_windows_client.cc").is_file())
            for name in ("custos_windows_hardware.h", "custos_windows_hardware.cc"):
                self.assertTrue((root / "overlay" / name).is_file())
                source = package / ("include" if name.endswith(".h") else "src") / name
                self.assertFalse((root / "overlay" / name).samefile(source))
            self.assertTrue((root / "out/Custos/licenses/THIRD_PARTY.md").is_file())

    def test_reject_wrong_arch_missing_sqlite_source_drift_and_tampering(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            receipt = self.package(root)
            with self.assertRaisesRegex(ValueError, "qualification"):
                custos.validate(root, "x64")
            for field in ("sqlite", "abi", "c_abi_exit", "hardware_c_abi_exit", "sqlite_exit"):
                bad = dict(receipt, **{field: 9})
                (root / "receipt.json").write_text(json.dumps(bad))
                with self.subTest(field=field), self.assertRaisesRegex(ValueError, "qualification"):
                    custos.validate(root, "arm64")
            bad = dict(receipt, source_after={"changed": "input"})
            (root / "receipt.json").write_text(json.dumps(bad))
            with self.assertRaisesRegex(ValueError, "qualification"):
                custos.validate(root, "arm64")
            (root / "receipt.json").write_text(json.dumps(receipt))
            (root / "unexpected.dll").write_bytes(b"unknown")
            with self.assertRaisesRegex(ValueError, "membership"):
                custos.validate(root, "arm64")
            (root / "unexpected.dll").unlink()
            (root / "bin/custos.dll").write_bytes(dll(0x8664))
            with self.assertRaisesRegex(ValueError, "hash"):
                custos.validate(root, "arm64")

    def test_reject_malformed_pe_and_aliasing_copy(self):
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "source"
            source.write_bytes(b"not a PE")
            with self.assertRaises(ValueError):
                custos.pe_metadata(source)
            linked = source.with_name("linked")
            os.link(source, linked)
            with self.assertRaisesRegex(ValueError, "alias"):
                custos.independent_copy(source, linked)
            self.assertEqual(source.read_bytes(), b"not a PE")

    def test_publish_validates_successor_before_replacing_old_package(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            current, pending = root / "package", root / "package.pending"
            current.mkdir()
            self.package(current)
            pending.mkdir()
            self.package(pending)
            (pending / "unknown").write_text("unplanned")
            with self.assertRaisesRegex(ValueError, "membership"):
                custos.publish(pending, current, "arm64")
            custos.validate(current, "arm64")
            (pending / "unknown").unlink()
            custos.publish(pending, current, "arm64")
            self.assertFalse(pending.exists())
            custos.validate(root / "package.previous", "arm64")
            custos.validate(current, "arm64")
            pending.mkdir()
            self.package(pending)
            with self.assertRaisesRegex(ValueError, "Previous package"):
                custos.publish(pending, current, "arm64")
            custos.validate(current, "arm64")
            custos.validate(root / "package.previous", "arm64")

    def test_hardware_sources_and_current_header_exports_are_required(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            receipt = self.package(root)
            name = "src/custos_windows_hardware.cc"
            (root / name).unlink()
            del receipt["files"][name]
            (root / "receipt.json").write_text(json.dumps(receipt))
            with self.assertRaisesRegex(ValueError, "missing its SDK headers"):
                custos.validate(root, "arm64")
            (root / name).write_text("fixture")
            receipt["files"][name] = custos.digest(root / name)
            header = root / "include/custos.h"
            header.write_text(header.read_text() + "uint32_t custos_uses_hardware_authentication(void*);\n")
            receipt["files"]["include/custos.h"] = custos.digest(header)
            for key in ("source_before", "source_after"):
                receipt[key]["include/custos.h"] = custos.digest(header)
            (root / "receipt.json").write_text(json.dumps(receipt))
            with self.assertRaisesRegex(ValueError, "public ABI exports"):
                custos.validate(root, "arm64")

    def test_receipt_path_escape_is_rejected_before_opening_it(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            receipt = self.package(root)
            receipt["files"]["../outside"] = "0" * 64
            (root / "receipt.json").write_text(json.dumps(receipt))
            with self.assertRaisesRegex(ValueError, "membership"):
                custos.validate(root, "arm64")

    def test_only_cargos_exact_own_two_link_output_is_detached(self):
        with tempfile.TemporaryDirectory() as directory:
            release = Path(directory)
            (release / "deps").mkdir()
            source = release / "deps/custos.dll"
            source.write_bytes(b"owned build artifact")
            output = release / "custos.dll"
            os.link(source, output)
            custos.detach_cargo_outputs(release)
            self.assertEqual(output.stat().st_nlink, 1)
            self.assertEqual(source.stat().st_nlink, 1)
            self.assertEqual(output.read_bytes(), source.read_bytes())
            os.link(output, release / "unknown")
            with self.assertRaisesRegex(ValueError, "unknown links"):
                custos.detach_cargo_outputs(release)

    def test_custos_gn_patches_preserve_repeat_stage_checks(self):
        repo = Path(__file__).resolve().parents[2]
        patches = [
            repo / "platforms/desktop/chromium/desktop.patch",
            repo / "platforms/windows/chromium/custos_sdk.patch",
            repo / "platforms/windows/chromium/custos_hardware.patch",
        ]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            browser = root / "chrome/browser"
            browser.mkdir(parents=True)
            (browser / "chrome_browser_main.cc").write_text(
                '// found in the LICENSE file.\n\n#include "chrome/browser/chrome_browser_main.h"\n'
                "\n#include <memory>\n#include <string>\n\n#endif\n#endif\n\n"
                "#if BUILDFLAG(IS_MAC)\n"
                "  main_parts->AddParts(std::make_unique<ChromeBrowserMainExtraPartsMac>());\n#endif\n"
            )
            gn = browser / "BUILD.gn"
            gn.write_text(
                '      "//chrome/browser/on_device_translation",\n'
                '      "//components/on_device_translation",\n'
                '      "//components/on_device_translation:features",\n'
                "    ]\n  }\n\n  if (is_win) {\n    sources += [\n"
                '      "chrome_browser_main_win.cc",\n      "chrome_browser_main_win.h",\n'
                '      "font_prewarmer_tab_helper.cc",\n'
                '      "fullscreen_win.cc",\n'
                '      "platform_util_win.cc",\n      "process_singleton_win.cc",\n'
                '      "shell_integration_win.cc",\n    ]\n\n    libs = [\n'
                '      "secur32.lib",\n\n'
                "      # Needed for _variant_t used in browser_dm_token_storage_win.cc\n"
                '      "comsuppw.lib",\n    ]\n'
            )
            for source in patches:
                subprocess.run(["git", "apply", "--check", source], cwd=root, check=True, capture_output=True)
                subprocess.run(["git", "apply", source], cwd=root, check=True, capture_output=True)
            applied = gn.read_bytes()
            for _ in range(2):
                for source in patches:
                    subprocess.run(
                        ["git", "apply", "--reverse", "--check", source], cwd=root, check=True, capture_output=True
                    )
                self.assertEqual(gn.read_bytes(), applied)
            self.assertEqual(gn.read_text().count("custos_windows_client.cc"), 1)
            self.assertEqual(gn.read_text().count("custos_windows_storage.cc"), 1)
            self.assertEqual(gn.read_text().count("custos_windows_hardware.cc"), 1)
            self.assertEqual(gn.read_text().count('"ncrypt.lib"'), 1)
            self.assertEqual(gn.read_text().count('"advapi32.lib"'), 1)

    def test_native_refresh_reuses_dll_but_refuses_changed_rust(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            target = root / "target"
            package = target / custos.TARGETS["arm64"][0] / "package"
            package.mkdir(parents=True)
            receipt = self.package(package)
            sdk = root / "sdk"
            for name, source in custos.SOURCES.items():
                path = sdk / source
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes((package / name).read_bytes())
            for name in ("README.md", "examples/c_smoke.c", "examples/hardware_smoke.c", "src/lib.rs"):
                path = sdk / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text("build input")
            receipt["source_before"] = receipt["source_after"] = custos.fingerprint(sdk)
            (package / "receipt.json").write_text(json.dumps(receipt))
            original_dll = (package / "bin/custos.dll").read_bytes()
            (sdk / "windows/src/custos_windows_storage.cc").write_text("new native source")
            custos.repackage(sdk, "arm64", target)
            self.assertEqual((package / "bin/custos.dll").read_bytes(), original_dll)
            self.assertEqual((package / "src/custos_windows_storage.cc").read_text(), "new native source")
            (sdk / "examples/hardware_smoke.c").write_text("changed hardware qualification")
            with self.assertRaisesRegex(ValueError, "Rust inputs changed"):
                custos.repackage(sdk, "arm64", target)

    def test_retirement_preserves_unknown_or_changed_overlay_files(self):
        spec = importlib.util.spec_from_file_location(
            "desktop_build", Path(__file__).resolve().parents[2] / "platforms/desktop/build.py"
        )
        build = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(build)
        with tempfile.TemporaryDirectory() as directory:
            overlay = Path(directory)
            good, changed, unknown = (overlay / name for name in ("old.h", "changed.h", "unknown.h"))
            good.write_bytes(b"owned")
            changed.write_bytes(b"different")
            unknown.write_bytes(b"user data")
            retired = {"old.h": custos.digest(good), "changed.h": custos.digest(good)}
            with patch.object(build, "RETIRED_WINDOWS_INPUTS", retired):
                with self.assertRaisesRegex(ValueError, "preserve it for review"):
                    build.retire_windows_sources(overlay)
                self.assertTrue(good.exists())
                changed.write_bytes(b"owned")
                build.retire_windows_sources(overlay)
            self.assertFalse(good.exists())
            self.assertFalse(changed.exists())
            self.assertEqual(unknown.read_bytes(), b"user data")


if __name__ == "__main__":
    unittest.main()
