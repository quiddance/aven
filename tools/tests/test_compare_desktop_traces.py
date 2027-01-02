import io
import json
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from copy import deepcopy
from pathlib import Path

from tools import compare_desktop_traces as comparator


class TraceTests(unittest.TestCase):
    def setUp(self):
        self.required = {
            "journey": "find",
            "platform": "macos",
            "os": "26.1",
            "theme": "light",
            "contrast": "normal",
            "scale_percent": 200,
            "motion": "normal",
            "locale": "en-US",
            "checkpoints": [
                {"id": "open", "input": "cmd+f", "state": "empty"},
                {"id": "query", "input": "type.sample", "state": "matches"},
            ],
        }
        self.reference = deepcopy(self.required)
        self.reference.update(role="reference", run="one", build="old")
        for index, step in enumerate(self.reference["checkpoints"]):
            step.update(
                focus="field",
                ax=["field", "next"],
                bounds=[10, 20, 300, 40],
                time_ms=index * 16,
                effects=["search"] if index else ["none"],
                hit_target="field",
            )
        self.candidate = deepcopy(self.reference)
        self.candidate.update(role="candidate", run="two", build="new")
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.paths = [Path(directory.name) / f"private-path-{i}" for i in range(3)]

    def check(self, status, diagnostic="", raw=None):
        for path, data in zip(self.paths, (self.required, self.reference, self.candidate), strict=True):
            path.write_text(json.dumps(data))
        if raw is not None:
            self.paths[-1].write_text(raw)
        output = io.StringIO()
        with redirect_stdout(output), redirect_stderr(output):
            result = comparator.main(self.paths)
        self.assertEqual(result, status, output.getvalue())
        self.assertIn(diagnostic, output.getvalue())
        self.assertNotIn("private", output.getvalue())

    def test_matches(self):
        self.check(0)
        for obj in (self.required, self.reference, self.candidate):
            obj.update(platform="windows", os="11", scale_percent=125)
            obj["checkpoints"][0]["input"] = "ctrl+f"
        self.check(0)

    def test_shared_omission(self):
        self.candidate["checkpoints"].pop()
        self.check(1, "candidate changed checkpoint count")
        self.reference["checkpoints"].pop()
        self.check(1, "reference changed checkpoint count")

    def test_order_and_shared_wrong_state(self):
        self.required["checkpoints"].reverse()
        self.check(1, "checkpoint 1 changed id")
        self.required["checkpoints"].reverse()
        for obj in (self.reference, self.candidate):
            obj["checkpoints"][1]["state"] = "empty"
        self.check(1, "changed state")

    def test_context_and_identity(self):
        for key, value in dict(
            platform="windows",
            os="12",
            journey="other",
            theme="dark",
            contrast="high",
            scale_percent=100,
            motion="reduced",
            locale="fr",
            run="one",
            build="old",
        ).items():
            with self.subTest(key=key):
                original = self.candidate[key]
                self.candidate[key] = value
                self.check(1, key)
                self.candidate[key] = original

    def test_changed_evidence(self):
        step = self.candidate["checkpoints"][1]
        for key, value in dict(
            input="escape",
            focus="private.page",
            time_ms=17,
            effects=["search", "search"],
            bounds=[10, 20, 301, 40],
            ax=["next", "field"],
            hit_target="next",
        ).items():
            with self.subTest(key=key):
                original = step[key]
                step[key] = value
                self.check(1, f"checkpoint 2 changed {key}")
                step[key] = original

    def test_invalid_evidence_even_when_identical(self):
        for key, value in (
            ("focus", " "),
            ("focus", "unknown"),
            ("ax", []),
            ("ax", [""]),
            ("ax", ["field", "field"]),
            ("effects", []),
            ("effects", ["none", "search"]),
            ("effects", ["none", "none"]),
            ("bounds", [1, 2, 0, 4]),
            ("bounds", [True, 2, 3, 4]),
            ("time_ms", True),
            ("time_ms", 1.0),
            ("time_ms", -1),
            ("hit_target", None),
            ("id", "open"),
        ):
            with self.subTest(key=key, value=value):
                for obj in (self.reference, self.candidate):
                    step = obj["checkpoints"][1]
                    original = step[key]
                    step[key] = value
                self.check(2, key)
                for obj in (self.reference, self.candidate):
                    obj["checkpoints"][1][key] = original

    def test_unknown_focus_is_missing_evidence_before_comparison(self):
        self.candidate["checkpoints"][0]["focus"] = "UnKnOwN"
        self.check(2, "candidate checkpoint 1 invalid focus")

    def test_native_focus_and_repeated_effects(self):
        for trace in (self.reference, self.candidate):
            trace["checkpoints"][0]["focus"] = "none"
            trace["checkpoints"][1].update(focus="native.page", effects=["search", "search"])
        self.check(0)

    def test_invalid_structure(self):
        for raw in ("private!", '{"private":0,"private":1}', "[]", "{}"):
            self.check(2, "candidate", raw)
        self.candidate["checkpoints"][0]["time_ms"] = 20
        self.check(2, "decreasing")
        del self.candidate["checkpoints"][0]["focus"]
        self.check(2, "invalid fields")
        self.required["checkpoints"] = []
        self.check(2, "required invalid checkpoints")
