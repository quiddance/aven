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


class CompositionTests(unittest.TestCase):
    def test_merged_sdk_uses_plain_host_and_full_fixture(self):
        self.assertEqual(build.EIDOS["58"], "b27be02597a8a21a4121d8069963acea2cf392b8")
        self.assertEqual(build.composition_flags("58", False), [])
        with self.assertRaises(ValueError):
            build.composition_flags("58", True)
        self.assertEqual(
            build.capture_flags("58"), ["-D", "AVEN_FIND_STRUCTURED_COUNT", "-D", "AVEN_FIND_HORIZONTAL_OVERFLOW"]
        )

    def test_historical_fixture_boundaries(self):
        for version in ("16", "17", "19", "20"):
            self.assertEqual(build.capture_flags(version), [])
        self.assertEqual(build.capture_flags("22"), ["-D", "AVEN_FIND_STRUCTURED_COUNT"])
        for version in ("23", "30", "38", "39", "40", "42", "44", "45", "46", "49", "52", "mac-composition"):
            self.assertEqual(build.capture_flags(version), build.capture_flags("58"))

    def test_local_projection_uses_ordinary_backend(self):
        self.assertEqual(build.EIDOS["mac-composition"], "1480c27978bf5123f335c45a55200d7fb4dd0450")
        flags = build.composition_flags("mac-composition", False)
        self.assertEqual(flags[1::2], ["AVEN_FIND_PROJECTED", "AVEN_FIND_COMPOSITION", "AVEN_FIND_RETAINED_INPUT"])
        with self.assertRaises(ValueError):
            build.composition_flags("mac-composition", True)

    def test_public_projected_field_uses_ordinary_host(self):
        self.assertEqual(build.EIDOS["61"], "f5a4bf3bf48de78ecbab3ba01a651f9bea5aad5f")
        self.assertEqual(build.capture_flags("61"), build.capture_flags("58"))
        self.assertEqual(build.composition_flags("61", False), build.composition_flags("mac-composition", False))
        with self.assertRaises(ValueError):
            build.composition_flags("61", True)

    def test_merge_preserves_public_projected_field_flags(self):
        self.assertEqual(build.EIDOS["61-merged"], "ce3c7a2b74a62684559bd1bfd017007b98723668")
        self.assertEqual(build.capture_flags("61-merged"), build.capture_flags("61"))
        self.assertEqual(build.composition_flags("61-merged", False), build.composition_flags("61", False))
        with self.assertRaises(ValueError):
            build.composition_flags("61-merged", True)

    def test_diagnostics_stay_opt_in(self):
        for version in ("40", "42", "44", "45", "46", "49", "52"):
            self.assertEqual(build.composition_flags(version, False), [])
            flags = build.composition_flags(version, True)
            self.assertIn("EIDOS_COMPOSITION_PROBE", flags)
            self.assertNotIn("AVEN_FIND_PROJECTED", flags)
            self.assertEqual("AVEN_FIND_INITIAL_FOCUS" in flags, version == "52")
