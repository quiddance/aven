"""Check the link between pinned pixels and interaction evidence using invented traces."""

import json
import unittest

from tools import desktop_snapshot_journey as journey_checker
from tools.tests import test_desktop_snapshot_suite as fixtures


def link(case, group):
    journey = group["journey"] = {}
    for name in ("required", "baseline", "candidate", "main_repeat", "candidate_repeat"):
        path = case.directory / group[name]
        if name != "required":
            (path / "query.raw").write_bytes(fixtures.ORIGINAL)
            path /= "manifest.json"
        manifest = json.loads(path.read_bytes())
        first = manifest["frames"][0]
        first["clock"] = "journey-0ms"
        second = dict(first, id="query", input="type.sample", state="matches", clock="journey-16ms")
        manifest["frames"].append(second)
        trace = {key: first[key] for key in ("journey", "os", "theme", "contrast", "motion", "scale_percent", "locale")}
        trace.update(platform=group["platform"], checkpoints=[])
        if name != "required":
            role = "candidate" if name.startswith("candidate") else "reference"
            manifest["build"] = role + "-host"
            trace.update(role=role, run=manifest["run"], build=manifest["build"])
        for index, frame in enumerate(manifest["frames"]):
            step = {key: frame[key] for key in ("id", "input", "state")}
            if name != "required":
                step.update(
                    focus="field",
                    ax=["field", "next"],
                    bounds=[0, 0, 2, 1],
                    time_ms=index * 16,
                    effects=["none"],
                    hit_target="field",
                )
            trace["checkpoints"].append(step)
        journey[name] = group["name"] + "/" + name + "-trace.json"
        manifest_pin = fixtures.write_json(path, manifest)
        trace_pin = fixtures.write_json(case.directory / journey[name], trace)
        if name in ("required", "baseline"):
            group[name + "_sha256"] = manifest_pin
            journey[name + "_sha256"] = trace_pin


class JourneyTests(unittest.TestCase):
    def setUp(self):
        self.case = fixtures.DesktopSnapshotSuiteTests()
        self.addCleanup(self.case.doCleanups)
        self.case.setUp()
        link(self.case, self.case.mac)
        self.journey = self.case.mac["journey"]

    def edit(self, name, mutate):
        path = self.case.directory / self.journey[name]
        data = json.loads(path.read_bytes())
        mutate(data)
        pin = fixtures.write_json(path, data)
        if name in ("required", "baseline"):
            self.journey[name + "_sha256"] = pin

    def test_mixed_and_linked_platforms(self):
        mac, win = self.case.invoke(0)["groups"]
        self.assertNotIn("journey", win)
        self.assertEqual(mac["journey"]["baseline_sha256"], self.journey["baseline_sha256"])
        link(self.case, self.case.win)
        for entry in self.case.invoke(0)["groups"]:
            self.assertEqual(entry["journey"]["comparisons"], dict.fromkeys(entry["summary"]))

    def test_repeat_only_accessibility_change(self):
        for name in ("main_repeat", "candidate_repeat"):
            self.edit(name, lambda trace: trace["checkpoints"][1]["ax"].reverse())
        result = self.case.invoke(1)["groups"][0]
        comparisons = result["journey"]["comparisons"]
        self.assertIsNone(comparisons["cross"])
        self.assertIsNone(comparisons["repeat_cross"])
        for key in ("main_repeat", "candidate_repeat"):
            self.assertEqual(comparisons[key], "checkpoint 2 changed ax")
        self.assertFalse(any(item["changed_pixels"] for item in result["summary"].values()))

    def test_candidate_effect_change_on_both_runs(self):
        for name in ("candidate", "candidate_repeat"):
            self.edit(name, lambda trace: trace["checkpoints"][0].update(effects=["search"]))
        comparisons = self.case.invoke(1)["groups"][0]["journey"]["comparisons"]
        self.assertEqual(comparisons["cross"], "checkpoint 1 changed effects")
        self.assertEqual(comparisons["cross"], comparisons["repeat_cross"])
        self.assertIsNone(comparisons["candidate_repeat"])

    def test_independent_pins_and_missing_repeat(self):
        for key in ("baseline_sha256", "required_sha256"):
            pin = self.journey[key]
            self.journey[key] = "a" * 64
            self.case.invoke(2)
            self.journey[key] = pin
        self.journey["candidate_repeat"] = "private-missing-file"
        result = self.case.invoke(2)
        self.assertNotIn("private-missing-file", json.dumps(result))
        del self.journey["candidate_repeat"]
        self.case.invoke(2)

    def test_requirements_rechecked_after_pixel_comparison(self):
        report = self.case.invoke(0)["groups"][0]["report"]
        path = self.case.directory / self.case.mac["required"]
        path.write_bytes(path.read_bytes() + b" ")
        with self.assertRaisesRegex(ValueError, "requirements changed"):
            journey_checker.check(self.case.directory, self.journey, path, report)

    def test_malformed_trace(self):
        path = self.case.directory / self.journey["candidate"]
        path.write_bytes(b'{"run":"private-run","run":"other"}')
        result = self.case.invoke(2)
        self.assertNotIn("private-run", json.dumps(result))
        self.assertIn("candidate", result["groups"][0]["error"])

    def test_clock_must_use_journey_origin(self):
        for name in ("required", "baseline", "main_repeat", "candidate", "candidate_repeat"):
            path = self.case.directory / self.case.mac[name]
            if name != "required":
                path /= "manifest.json"
            manifest = json.loads(path.read_bytes())
            manifest["frames"][1]["clock"] = "selection-plus-16ms"
            digest = fixtures.write_json(path, manifest)
            if name in ("required", "baseline"):
                self.case.mac[name + "_sha256"] = digest
        self.assertIn("clock", self.case.invoke(2)["groups"][0]["error"])

    def test_identity_and_coverage(self):
        for name, mutate in (
            ("main_repeat", lambda trace: trace.update(run="other")),
            ("candidate", lambda trace: trace.update(build="other")),
            ("candidate_repeat", lambda trace: trace["checkpoints"].pop()),
            ("required", lambda trace: trace["checkpoints"].reverse()),
            ("baseline", lambda trace: trace["checkpoints"][0].update(input="other")),
            ("candidate", lambda trace: trace["checkpoints"][1].update(state="other")),
        ):
            with self.subTest(name=name):
                path = self.case.directory / self.journey[name]
                original = path.read_bytes()
                self.edit(name, mutate)
                self.case.invoke(2)
                path.write_bytes(original)
                if name in ("required", "baseline"):
                    self.journey[name + "_sha256"] = fixtures.digest(original)

    def test_matching_traces_can_still_disagree_with_pixels(self):
        for key, value in (("focus", "page"), ("time_ms", 17)):
            for name in ("baseline", "candidate", "main_repeat", "candidate_repeat"):
                self.edit(name, lambda trace, edit={key: value}: trace["checkpoints"][1].update(edit))
            self.case.invoke(2)
            for name in ("baseline", "candidate", "main_repeat", "candidate_repeat"):
                self.edit(name, lambda trace: trace["checkpoints"][1].update(focus="field", time_ms=16))
        for name in ("required", "baseline", "candidate", "main_repeat", "candidate_repeat"):
            self.edit(name, lambda trace: trace.update(motion="reduced"))
        self.case.invoke(2)

    def test_same_build_is_only_valid_for_static_comparison(self):
        for name in ("candidate", "candidate_repeat"):
            self.case.change(self.case.mac, name, build="reference-host")
            self.edit(name, lambda trace: trace.update(build="reference-host"))
        self.case.invoke(2)
        del self.case.mac["journey"]
        self.case.invoke(0)
