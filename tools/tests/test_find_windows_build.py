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

    def test_provenance_and_archive_rechecked(self):
        answers = {
            (build.ROOT, "rev-parse", "origin/main"): self.args.main,
            (build.ROOT, "rev-parse", "HEAD"): self.args.candidate,
            (build.EIDOS, "rev-parse", "HEAD"): build.REVISION,
            (build.ROOT, "merge-base", self.args.main): self.args.main,
        }

        def git(root, command, *args):
            if command == "diff":
                self.assertIn("assets/icons", args)
                self.assertIn("platforms/desktop/icons", args)
                self.assertIn("platforms/desktop/prototype", args)
                self.assertIn("platforms/windows/WinUI", args)
            return answers.get((root, command, *args[:1]), "")

        with patch.object(build, "git", side_effect=git):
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
