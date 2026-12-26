import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import folio_build as build


class FolioBuildTests(unittest.TestCase):
    def test_native_only_rebuild_changes_swift_inputs_at_the_same_path(self):
        with tempfile.TemporaryDirectory() as directory:
            sdk = Path(directory)
            for relative in build.NATIVE_INPUTS:
                path = sdk / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b"original")
            flags = build.swift_flags(sdk)
            self.assertEqual(flags, build.swift_flags(sdk))
            for relative in build.NATIVE_INPUTS:
                (sdk / relative).write_bytes(b"modified")
                self.assertNotEqual(flags, build.swift_flags(sdk))
                (sdk / relative).write_bytes(b"original")

    def test_reject_floating_source_and_compiler_versions(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "pins.json"
            for name, value in [("rust", "stable"), ("eidos", "main"), ("aven-canvas", "5cf2abd")]:
                with self.subTest(name=name):
                    path.write_text(json.dumps({**build.pins(), name: value}))
                    with self.assertRaises(ValueError):
                        build.pins(path)

    def test_reuse_only_clean_exact_checkout(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory).resolve()
            build.git(path, "init", "--quiet")
            source = path / "Cargo.toml"
            source.write_text("fixture")
            build.git(path, "add", "Cargo.toml")
            build.git(path, "-c", "user.name=Aven Test", "-c", "user.email=test@aven.invalid", "commit", "-qm", "test")
            revision = build.git(path, "rev-parse", "HEAD")
            build.verify(path, revision)
            with self.assertRaises(ValueError):
                build.verify(path, "0" * 40)
            source.write_text("do not overwrite")
            with self.assertRaises(ValueError):
                build.verify(path, revision)
            self.assertEqual(source.read_text(), "do not overwrite")

    def test_partial_fetch_is_not_published(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            with patch.object(build, "git", side_effect=subprocess.CalledProcessError(1, "fetch")):
                with self.assertRaises(subprocess.CalledProcessError):
                    build.prepare(root, build.pins())
            self.assertEqual(list(root.iterdir()), [])

    def test_local_only_environment(self):
        versions = build.pins()
        with (
            patch.dict(
                os.environ,
                AVEN_CANVAS_PATH="/other",
                AVEN_TESSERA_PATH="/other",
                AVEN_FOLIO_SHARING="1",
                AVEN_FOLIO_DISTRIBUTION="1",
                AVEN_FOLIO_OWNER_PATH="/other",
                AVEN_FOLIO_TOOLBAR="swiftui",
                CARGO_BUILD_TARGET="aarch64-apple-darwin",
                CARGO_TARGET_DIR="/other",
            ),
            patch.object(subprocess, "check_output", return_value="rustc " + versions["rust"]),
        ):
            build.configure(versions)
            self.assertEqual(os.environ["RUSTUP_TOOLCHAIN"], versions["rust"])
            self.assertEqual(os.environ["AVEN_FOLIO_SDK"], str(build.SDK))
            for key in (
                "AVEN_CANVAS_PATH",
                "AVEN_TESSERA_PATH",
                "AVEN_FOLIO_SHARING",
                "AVEN_FOLIO_DISTRIBUTION",
                "AVEN_FOLIO_OWNER_PATH",
                "AVEN_FOLIO_TOOLBAR",
                "CARGO_BUILD_TARGET",
                "CARGO_TARGET_DIR",
            ):
                self.assertNotIn(key, os.environ)

    def test_missing_eidos_or_editor_tests_fail_the_job(self):
        lines = [f"Test Case '-[AvenUITests.SomeSuite {test}]' passed (0.1 seconds)." for test in build.EDITOR_TESTS]
        build.check_results("\n".join(lines))
        with self.assertRaisesRegex(ValueError, "testTwoPalettesAndMenus"):
            build.check_results("\n".join(line for line in lines if "testTwoPalettesAndMenus" not in line))
        with self.assertRaises(ValueError):
            build.check_results("Executed 0 tests, with 0 failures")
