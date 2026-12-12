import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from tools import style


class StyleTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name).resolve()
        self.patch = patch.object(style, "ROOT", self.root)
        self.patch.start()
        self.addCleanup(self.patch.stop)
        for name in (
            "core/Sources/App.swift",
            "platforms/macos/Sources/Other.swift",
            "platforms/ios/Sources/AvenBrowser/Scene.swift",
            "tools/task.py",
            "platforms/macos/chromium/bridge/API.h",
            ".local/engine/vendor.swift",
            "research/example.py",
            "tools/fixtures/page.html",
        ):
            target = self.root / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text("")

    def test_discovery_includes_untracked_sources_and_excludes_external_material(self):
        groups = style.collect_files([])
        self.assertEqual(
            groups["swift"],
            [
                "core/Sources/App.swift",
                "platforms/macos/Sources/Other.swift",
                "platforms/ios/Sources/AvenBrowser/Scene.swift",
            ],
        )
        self.assertEqual(groups["python"], ["tools/task.py"])
        self.assertEqual(groups["native"], ["platforms/macos/chromium/bridge/API.h"])

    def test_explicit_selection_does_not_reach_another_agents_files(self):
        groups = style.collect_files([str(self.root / "core/Sources/App.swift")])
        self.assertEqual(groups["swift"], ["core/Sources/App.swift"])
        self.assertFalse(groups["python"])
        with self.assertRaises(ValueError):
            style.collect_files([str(self.root / ".local")])
        with self.assertRaises(FileNotFoundError):
            style.collect_files([str(self.root / "missing.swift")])

    def test_symlink_to_external_source_is_not_formatted(self):
        (self.root / "core/Sources/External.swift").symlink_to(self.root / ".local/engine/vendor.swift")
        self.assertNotIn("core/Sources/External.swift", style.collect_files([])["swift"])

    def test_checks_never_request_writes_and_fix_uses_only_safe_ruff_fixes(self):
        groups = style.collect_files([])
        checks = style.commands("check", groups)
        self.assertFalse({"--fix", "--in-place", "-i"}.intersection(argument for step in checks for argument in step))
        fixes = style.commands("fix", groups)
        self.assertIn("--no-unsafe-fixes", fixes[0])
        self.assertIn("--fix", fixes[0])
        self.assertFalse(any(step[0] == "swiftlint" and "--fix" in step for step in fixes))
        self.assertTrue(any("--in-place" in step for step in fixes))

    def test_writes_require_explicit_scope(self):
        with patch.object(style.subprocess, "run") as run:
            with patch("sys.stderr"), self.assertRaises(SystemExit) as raised:
                style.main(["fix"])
            self.assertEqual(raised.exception.code, 2)
            run.assert_not_called()

    def test_missing_tool_is_reported_before_any_file_can_be_changed(self):
        with patch.object(style.shutil, "which", return_value=None), patch.object(style.subprocess, "run") as run:
            with patch("sys.stderr"), self.assertRaises(SystemExit):
                style.main(["fix", "--all"])
            run.assert_not_called()

    def test_one_failure_does_not_hide_other_diagnostics(self):
        results = [subprocess.CompletedProcess([], 1), subprocess.CompletedProcess([], 0)]
        with (
            patch.object(style.shutil, "which", return_value="tool"),
            patch.object(style.subprocess, "run", side_effect=results) as run,
            patch("builtins.print"),
        ):
            self.assertEqual(style.main(["lint"]), 1)
            self.assertEqual(run.call_count, 2)
            self.assertTrue(all(call.kwargs["cwd"] == self.root for call in run.call_args_list))


if __name__ == "__main__":
    unittest.main()
