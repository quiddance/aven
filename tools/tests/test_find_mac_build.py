"""Check Mac Find collector inputs without compiling or launching a browser."""

import importlib.util
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

SOURCE = Path(__file__).parents[1] / "eidos-find-probe/visual/macos/build.py"
SPEC = importlib.util.spec_from_file_location("find_mac_build", SOURCE)
build = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(build)


class MacReferenceTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.debug = self.root / "debug"
        self.commands = {}
        for name, folder in (
            ("AvenCore", "core"),
            ("AvenUI", "platforms/macos"),
            ("AvenKit", "platforms/macos"),
            ("AvenWebKit", "platforms/ios"),
        ):
            src = self.root / folder / "Sources" / name / "A.swift"
            obj = self.debug / f"{name}.build/A.swift.o"
            for path in (src, obj):
                path.parent.mkdir(parents=True)
                path.touch()
            self.commands[name] = {"moduleName": name, "sources": [str(src)], "objects": [str(obj)]}

    def check(self):
        build.check_reference_objects(self.root, self.debug, self.commands)

    def test_reference_requires_clean_pinned_checkout(self):
        self.assertEqual(build.reference_sources(None, "main"), build.ROOT)
        with patch.object(build, "git", side_effect=[str(self.root), "main", ""]):
            self.assertEqual(build.reference_sources(self.root, "main"), self.root)
        for head, status in (("candidate", ""), ("main", "?? extra.swift")):
            with patch.object(build, "git", side_effect=[str(self.root), head, status]), self.assertRaises(SystemExit):
                build.reference_sources(self.root, "main")

    def test_mixed_build_rejected(self):
        self.check()
        candidate = self.root / "candidate.swift"
        candidate.touch()
        self.commands["AvenCore"]["sources"].append(str(candidate))
        with self.assertRaisesRegex(SystemExit, "source"):
            self.check()

    def test_obsolete_objects_rejected(self):
        (self.debug / "AvenUI.build/old.o").touch()
        with self.assertRaisesRegex(SystemExit, "objects"):
            self.check()

    def test_missing_module_rejected(self):
        del self.commands["AvenKit"]
        with self.assertRaisesRegex(SystemExit, "module"):
            self.check()
