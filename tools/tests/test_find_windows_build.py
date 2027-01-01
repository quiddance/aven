"""Windows Find collector guardrails. No compiler, Git writes or guest required."""

import hashlib
import importlib.util
import os
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

SOURCE = Path(__file__).parents[1] / "eidos-find-probe/visual/windows/build.py"
SPEC = importlib.util.spec_from_file_location("find_windows_build", SOURCE)
build = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(build)


class WindowsBuildTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        archive = self.root / "aven_combined_probe.lib"
        archive.write_bytes(b"fixture")
        self.args = SimpleNamespace(
            eidos="22",
            main="a" * 40,
            candidate="b" * 40,
            archive=archive,
            archive_sha256=hashlib.sha256(b"fixture").hexdigest(),
        )

    def test_host_and_environment(self):
        sdk = dict.fromkeys(build.SDK, str(self.root))
        with patch.dict(os.environ, sdk, clear=True), patch.object(build.sys, "platform", "darwin"):
            self.assertEqual(build.environment(), sdk)
            for flag in ("CL", "_CL_", "LINK", "_LINK_", "LIB", "INCLUDE", "CPATH", "CCC_OVERRIDE_OPTIONS"):
                with self.subTest(flag=flag), patch.dict(os.environ, {flag: "override"}), self.assertRaises(SystemExit):
                    build.environment()
            for key in sdk:
                with self.subTest(key=key), patch.dict(os.environ, {key: "."}), self.assertRaises(SystemExit):
                    build.environment()
            with patch.object(build.sys, "platform", "linux"), self.assertRaises(SystemExit):
                build.environment()

    def test_reserve_never_reuses_or_follows_output(self):
        out = build.reserve(self.root)
        marker = out / "FindCapture.exe"
        marker.write_bytes(b"keep")
        with self.assertRaises(FileExistsError):
            build.reserve(self.root)
        self.assertEqual(marker.read_bytes(), b"keep")
        other = self.root / "linked"
        other.mkdir()
        (other / ".local").symlink_to(out)
        with self.assertRaises(SystemExit):
            build.reserve(other)

    def test_palette_marker_must_match_the_selected_host(self):
        factory = b"aven_find_presented_create\n"
        marker = b"aven_find_windows_palette_v1\n"
        with (
            patch.dict(os.environ, EIDOS_LLVM_BIN=str(self.root)),
            patch.object(build.subprocess, "Popen") as nm,
        ):
            process = nm.return_value.__enter__.return_value
            process.wait.return_value = 0
            for host, valid, mixed in [
                ("22", factory, factory + marker),
                ("25", factory + marker, factory),
                ("58", factory + marker, factory),
            ]:
                self.args.eidos = host
                process.stdout = [b"client.obj:\n", *valid.splitlines(keepends=True)]
                build.verify_palette(self.args)
                nm.assert_called_with(
                    [
                        self.root / "llvm-nm",
                        "--defined-only",
                        "--extern-only",
                        "--format=just-symbols",
                        self.args.archive,
                    ],
                    stdout=build.subprocess.PIPE,
                )
                for invalid in (mixed, b"", marker, valid + factory, factory + marker * 2):
                    with self.subTest(host=host, symbols=invalid), self.assertRaises(SystemExit):
                        process.stdout = invalid.splitlines(keepends=True)
                        build.verify_palette(self.args)
            with self.assertRaises(SystemExit):
                process.stdout = [factory, b"aven_find_windows_palette_v1_suffix\n"]
                build.verify_palette(self.args)

            process.stdout = [factory, marker]
            process.wait.return_value = 1
            with self.assertRaises(SystemExit):
                build.verify_palette(self.args)

    def test_attached_diagnostic_remains_exclusive_to_54(self):
        for host, attached in [("58", True), ("54", False)]:
            with self.subTest(host=host, attached=attached), self.assertRaisesRegex(SystemExit, "--attached"):
                build.build(SimpleNamespace(eidos=host, attached=attached))

    def test_provenance_and_archive_rechecked(self):
        answers = {
            (build.ROOT, "rev-parse", "origin/main"): self.args.main,
            (build.ROOT, "rev-parse", "HEAD"): self.args.candidate,
            (build.EIDOS, "rev-parse", "HEAD"): build.REVISIONS["22"],
            (build.ROOT, "merge-base", self.args.main): self.args.main,
        }

        def git(root, command, *args):
            if command == "diff":
                self.assertIn("assets/icons", args)
                self.assertIn("platforms/desktop/icons", args)
                self.assertIn("platforms/desktop/prototype", args)
                self.assertIn("platforms/windows/WinUI", args)
            return answers.get((root, command, *args[:1]), "")

        with patch.object(build, "git", side_effect=git), patch.object(build, "verify_palette") as verify_palette:
            build.verify(self.args)
            verify_palette.assert_called_once_with(self.args)
            with patch.object(self.args, "eidos", "25"):
                with self.assertRaises(SystemExit):
                    build.verify(self.args)
                with patch.dict(
                    answers, {(build.EIDOS, "rev-parse", "HEAD"): "75139a99879b82c9dc2425cd019a1764b37e2025"}
                ):
                    build.verify(self.args)
            with patch.object(self.args, "eidos", "58"):
                with self.assertRaises(SystemExit):
                    build.verify(self.args)
                with patch.dict(
                    answers, {(build.EIDOS, "rev-parse", "HEAD"): "b27be02597a8a21a4121d8069963acea2cf392b8"}
                ):
                    build.verify(self.args)
            for key in [
                *answers,
                (build.ROOT, "diff", "--name-only"),
                (build.ROOT, "ls-files", "--others"),
                (build.EIDOS, "ls-files", "--others"),
                (build.ROOT, "status", "--porcelain"),
                (build.EIDOS, "status", "--porcelain"),
            ]:
                with self.subTest(key=key), patch.dict(answers, {key: "changed"}), self.assertRaises(SystemExit):
                    build.verify(self.args)
            self.args.archive.write_bytes(b"replacement")
            with self.assertRaises(SystemExit):
                build.verify(self.args)
