"""Mac Settings capture source and SDK guards. No compilation or window session."""

import hashlib
import importlib.util
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

SOURCE = Path(__file__).parents[1] / "eidos-settings-probe/visual/macos/build.py"
SPEC = importlib.util.spec_from_file_location("profile_mac_build", SOURCE)
build = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(build)


class PresetReference(unittest.TestCase):
    def test_picker_is_the_original_grid_with_only_emoji_footer_removed(self):
        prefix = b"struct SpaceIconPicker: View {\n" + b"// prefix\n" * 14
        grid = (
            b'    Text("Icon")\n' + b"// grid\n" * 34 + b"    .onAppear { proxy.scrollTo(symbol, anchor: .center) }\n"
        )
        footer = b"    Divider()\n    EmojiField(value: emoji)\n"
        source = prefix + grid + footer + b"}\n"
        path = Mock()
        path.read_bytes.return_value = source
        with (
            patch.object(build, "PICKER_SHA", hashlib.sha256(source).hexdigest()),
            patch.object(build, "GRID_SHA", hashlib.sha256(grid).hexdigest()),
        ):
            expected = prefix.replace(b"SpaceIconPicker", b"ReferencePresets") + grid + b"}\n"
            self.assertEqual(build.preset_view(path), b"@testable import AvenUI\n" + expected)
            path.read_bytes.return_value = source.replace(b".center", b".top")
            with self.assertRaises(SystemExit):
                build.preset_view(path)
            with patch.object(build, "PICKER_SHA", hashlib.sha256(path.read_bytes()).hexdigest()):
                with self.assertRaises(SystemExit):
                    build.preset_view(path)

    def test_build_sources_and_merged_tree_must_match(self):
        merged = "a" * 40
        valid = ["", "", merged, build.PRESET_TREE, merged, ""]
        with patch.object(build, "git", side_effect=valid):
            build.verify_preset_sources("root", "sdk")
        for index, change in enumerate(["changed", "changed", "b" * 40, "c" * 40, "d" * 40, "dirty"]):
            values = valid.copy()
            values[index] = change
            with (
                self.subTest(index=index),
                patch.object(build, "git", side_effect=values),
                self.assertRaises(SystemExit),
            ):
                build.verify_preset_sources("root", "sdk")

    def test_original_capture_inputs_remain_distinct(self):
        self.assertEqual(build.MAIN, "430a586276f1b90307ed8b6689ffbeac2e9a637b")
        self.assertEqual(build.FIND["EIDOS"]["58"], "b27be02597a8a21a4121d8069963acea2cf392b8")
        self.assertNotEqual(build.MAIN, build.PRESET_MAIN)
        self.assertNotEqual(build.OUT, build.PRESET_OUT)
