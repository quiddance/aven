"""Exercise the opt-in Windows Folio builder without a browser or cross SDK."""

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import call, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import windows_folio as build


class WindowsFolioBuildTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.args = SimpleNamespace(
            sdk=self.root,
            rust="stable",
            raster=False,
            swift=self.root / "usr",
            swift_sdk=self.root / "sdk",
            llvm=self.root / "bin",
            kit=self.root / "Windows Kits/10",
            kit_version="10.0.28000.0",
            msvc=self.root / "14.52.37025",
        )

    def test_unchanged_preview_and_no_partial_outputs(self):
        slot = self.root / "slot"
        slot.mkdir()
        existing = slot / "AvenCoreDesktopBridge.dll"
        existing.write_bytes(b"current build")
        with patch.object(build, "canvas") as canvas:
            with self.assertRaisesRegex(ValueError, "occupied"):
                build.build_locked(self.args, slot)
            canvas.assert_not_called()
        self.assertEqual(existing.read_bytes(), b"current build")

        def fail_compilation(args, work):
            (work / "AvenCoreDesktopBridge.dll").write_bytes(b"partial")
            raise subprocess.CalledProcessError(1, "cargo")

        with patch.object(build, "canvas", fail_compilation), self.assertRaises(subprocess.CalledProcessError):
            build.build_locked(self.args, self.root / "fresh")
        self.assertEqual(list(self.root.iterdir()), [slot])

    def test_only_pinned_compiler_and_sources(self):
        versions = build.pins()
        with (
            patch.object(build, "verify") as verify,
            patch.object(build.subprocess, "check_output", return_value="rustc 0.0.1"),
            patch.object(build.subprocess, "run") as run,
        ):
            with self.assertRaisesRegex(ValueError, "Expected Rust"):
                build.canvas(self.args, self.root)
            run.assert_not_called()
            self.assertEqual(
                verify.call_args_list, [call(self.root / name, versions[name]) for name in ("aven-canvas", "eidos")]
            )

    def test_bridge_owns_the_optional_local_canvas(self):
        lib = self.root / "canvas_render_native.lib"
        with (
            patch.object(build.subprocess, "check_output", return_value="/fixture/clang"),
            patch.object(build.subprocess, "run") as run,
        ):
            build.swift(self.args, self.root, [lib, "ntdll.lib"])
        core, bridge = [args.args[0] for args in run.call_args_list]
        self.assertIn("-O", core)
        self.assertIn("-O", bridge)
        self.assertNotIn("AVEN_DESKTOP_FOLIO", core)
        self.assertNotIn(lib, core)
        self.assertIn("AVEN_DESKTOP_FOLIO", bridge)
        self.assertIn(lib, bridge)
        self.assertIn("ntdll.lib", bridge)
        self.assertNotIn("AVEN_FOLIO_SHARING", bridge)
        self.assertEqual(bridge[bridge.index("-target") + 1], "aarch64-unknown-windows-msvc")

    def test_export_audit_requires_regular_bridge_and_optional_header(self):
        directory = self.root / "core/Sources/AvenCoreDesktopBridge"
        directory.mkdir(parents=True)
        (directory / "Entries.swift").write_text(
            "@c(aven_core_workspace_open)\n@c(aven_core_workspace_admit_encrypted_mount)\n"
        )
        header = self.root / "platforms/desktop/prototype/folio_core_bridge.h"
        header.parent.mkdir(parents=True)
        header.write_text("void aven_core_folio_close(void);")
        regular = "  Name: aven_core_workspace_open\n"
        optional = "  Name: aven_core_folio_close\n"
        with patch.object(build, "ROOT", self.root):
            build.check_exports(regular + optional)
            with self.assertRaisesRegex(ValueError, "aven_core_folio_close"):
                build.check_exports(regular)
            with self.assertRaisesRegex(ValueError, "aven_core_workspace_open"):
                build.check_exports(optional)

    def test_arm64_locked_release_archive_and_required_link_inputs(self):
        version = build.pins()["rust"]
        command = subprocess.CompletedProcess(
            [], 0, stdout="note: native-static-libs: kernel32.lib /defaultlib:msvcrt\n"
        )
        with (
            patch.object(build, "verify"),
            patch.object(build.subprocess, "check_output", return_value=f"rustc {version}"),
            patch.object(build.subprocess, "run", return_value=command) as run,
        ):
            inputs = build.canvas(self.args, self.root)
            args = run.call_args.args[0]
            cargo_args = args[: args.index("--")]
            self.assertIn("--locked", cargo_args)
            self.assertIn("--release", cargo_args)
            self.assertEqual(args[args.index("--target") + 1], "aarch64-pc-windows-msvc")
            self.assertEqual(inputs[0], self.root / "rust/aarch64-pc-windows-msvc/release/canvas_render_native.lib")
            self.assertEqual(inputs[1:], ["kernel32.lib", "/defaultlib:msvcrt"])
            command.stdout = "No native inputs\n"
            with self.assertRaisesRegex(ValueError, "native linker inputs"):
                build.canvas(self.args, self.root)

    def test_raster_reuses_native_canvas_and_isolates_the_dependency_lock(self):
        sdk = self.root / "pinned sdk"
        native = sdk / "aven-canvas/native"
        native.mkdir(parents=True)
        source = native / "Cargo.toml"
        manifest = (
            'path = "../render/src/native_lib.rs"\n'
            'canvas-engine = { path = "../engine" }\n'
            'eidos-canvas = { path = "../../eidos/crates/eidos-canvas" }\n'
        )
        source.write_text(manifest)
        self.args.sdk = sdk
        self.args.raster = True
        command = subprocess.CompletedProcess([], 0, stdout="note: native-static-libs: kernel32.lib\n")
        with (
            patch.object(build, "verify"),
            patch.object(build.subprocess, "check_output", return_value=f"rustc {build.pins()['rust']}"),
            patch.object(build.subprocess, "run", return_value=command) as run,
        ):
            libraries = build.canvas(self.args, self.root)
        args = run.call_args.args[0]
        self.assertIn("--locked", args)
        self.assertIn("--release", args)
        self.assertIn("d3d11.lib", libraries)
        self.assertIn("dxgi.lib", libraries)
        self.assertEqual(source.read_text(), manifest)
        staged = args[args.index("--manifest-path") + 1]
        self.assertIn(str(sdk / "aven-canvas/render/src/native_lib.rs"), staged.read_text())
        self.assertIn(str(sdk / "aven-canvas/engine"), staged.read_text())
        self.assertIn('package = "aven-win32-raster"', staged.read_text())
        self.assertIn('name = "vello_cpu"', staged.with_suffix(".lock").read_text())
        source.write_text(manifest.replace("eidos-canvas", "unknown"))
        with self.assertRaisesRegex(ValueError, "Unexpected native Canvas"):
            build.raster_manifest(sdk, self.root)

    def test_failed_export_audit_never_publishes_the_staged_products(self):
        def write_fixture(args, work):
            for name in build.PRODUCTS:
                (work / name).write_bytes(b"synthetic")

        with (
            patch.object(build, "canvas", return_value=[]),
            patch.object(build, "swift"),
            patch.object(build, "fixture", write_fixture),
            patch.object(build, "check_windows_image"),
            patch.object(build.subprocess, "check_output", return_value="Name: aven_core_workspace_open\n"),
            self.assertRaisesRegex(ValueError, "aven_core_folio_open"),
        ):
            build.build_locked(self.args, self.root / "slot")
        self.assertEqual(list(self.root.iterdir()), [])
