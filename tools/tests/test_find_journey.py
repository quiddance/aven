import io
import json
import unittest
from contextlib import redirect_stderr, redirect_stdout
from unittest.mock import patch

from tools import compare_desktop_traces as traces
from tools import find_journey


class FindJourneyTests(unittest.TestCase):
    def setUp(self):
        self.config = dict(
            platform="windows",
            os="11",
            theme="dark",
            contrast="high",
            scale_percent=125,
            motion="reduced",
            locale="en-US",
            initial_match=1,
        )

    def test_windows_prototype_and_tab_switch(self):
        output = io.StringIO()
        with patch("sys.stdin", io.StringIO(json.dumps(self.config))), redirect_stdout(output):
            self.assertEqual(find_journey.main(), 0)
        result = json.loads(output.getvalue())
        self.assertIsNone(traces.validate(result, "required"))
        self.assertEqual(set(result), set(traces.CONTEXT) | {"checkpoints"})
        for key in traces.CONTEXT:
            self.assertEqual(result[key], "find" if key == "journey" else self.config[key])
        steps = result["checkpoints"]
        self.assertEqual(
            [s["input"] for s in steps],
            [
                "type.page-draft",
                "ctrl+f",
                "set.Juniper",
                "return",
                "shift+return",
                "click.previous",
                "click.next",
                "focus.query",
                "set.absent-zyx",
                "clear.query",
                "escape",
                "ctrl+f",
                "set.absent-zyx",
                "select.tab-b",
                "ctrl+f",
                "escape",
            ],
        )
        self.assertEqual([s["state"] for s in steps[2:7]], [f"match.{i}.of.3" for i in (1, 2, 1, 3, 1)])
        self.assertEqual(
            [s["state"] for s in steps[8:]],
            [
                "match.0.of.0",
                "empty.count-hidden.arrows-disabled",
                "tab-a.hidden.page-focused.draft-retained",
                "tab-a.focused.empty",
                "match.0.of.0",
                "tab-b.hidden.tab-a-stopped",
                "tab-b.focused-selected.absent-zyx.0.of.0",
                "tab-b.hidden.page-focused",
            ],
        )

    def test_mac_selection_and_command(self):
        for initial, ordinals in [(1, [1, 2, 1, 3, 1]), (2, [2, 3, 2, 1, 2]), (3, [3, 1, 3, 2, 3])]:
            result = find_journey.required(dict(self.config, platform="macos", os="26", initial_match=initial))
            steps = result["checkpoints"]
            self.assertEqual([s["state"] for s in steps[2:7]], [f"match.{i}.of.3" for i in ordinals])
            self.assertEqual([steps[i]["input"] for i in (1, 11, 14)], ["cmd+f"] * 3)
            self.assertEqual(steps[2]["input"], "set.needle")
            self.assertEqual(steps[14]["state"], "tab-b.focused.absent-zyx.0.of.0")

    def test_strict_configuration(self):
        for missing in self.config:
            with self.assertRaises(ValueError):
                find_journey.required({k: v for k, v in self.config.items() if k != missing})
        for key, value in [
            ("initial_match", True),
            ("initial_match", 2),
            ("initial_match", 4),
            ("initial_match", 0),
            ("os", ""),
            ("scale_percent", True),
            ("platform", "linux"),
            ("journey", "other"),
            ("time_ms", 1),
        ]:
            with self.assertRaises(ValueError):
                find_journey.required({**self.config, key: value})

    def test_duplicate_input_does_not_emit_a_journey(self):
        raw = '{"os":"private",' + json.dumps(self.config)[1:]
        output, errors = io.StringIO(), io.StringIO()
        with patch("sys.stdin", io.StringIO(raw)), redirect_stdout(output), redirect_stderr(errors):
            self.assertEqual(find_journey.main(), 2)
        self.assertFalse(output.getvalue())
        self.assertNotIn("private", errors.getvalue())
