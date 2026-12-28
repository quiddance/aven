import unittest

from tools.interaction.report import report, samples, summarize


class InteractionReportTests(unittest.TestCase):
    def test_report_requires_all_scenarios_before_emitting_rows(self):
        lines = [
            f"{lane},{action},{size},{index},1,{frames}"
            for lane, frames in (("guest", "2,3"), ("native", ","))
            for action in ("switch", "query")
            for size in (12, 500)
            for _ in range(5)
            for index in range(21)
        ]
        self.assertEqual(len(report(lines)), 24)
        with self.assertRaisesRegex(ValueError, "both workloads"):
            report(lines[:-105])
        with self.assertRaisesRegex(ValueError, "five independent"):
            report(lines[:-21])

    def test_warm_medians_have_equal_process_weight_and_exclude_first_use(self):
        lines = [
            f"native,switch,500,{index},{(50 if index == 0 else delay) * 1_000_000},,"
            for delay in (1, 2, 3, 4, 5)
            for index in range(21)
        ]
        groups = samples(lines)
        self.assertEqual(summarize(groups["native", "switch", "500", "work", "cold"]), (50, 0, 50))
        baseline, noise, alert = summarize(groups["native", "switch", "500", "work", "warm"])
        self.assertEqual(baseline, 3)
        self.assertAlmostEqual(noise, 4.4478)
        self.assertAlmostEqual(alert, 7.4478)

    def test_guest_endpoints_are_independent_of_dispatch(self):
        lines = [f"guest,query,12,{index},10,14,28" for index in range(21)]
        groups = samples(lines)
        self.assertEqual(groups["guest", "query", "12", "visible", "cold"], [[14]])
        self.assertEqual(groups["guest", "query", "12", "settled", "warm"], [[28] * 20])
        with self.assertRaises(ValueError):
            summarize(groups["guest", "query", "12", "visible", "cold"])

    def test_rejects_incomplete_mixed_and_impossible_samples(self):
        valid = [f"guest,switch,12,{index},1,2,3" for index in range(21)]
        for rows in (
            [],
            valid[:-1],
            [valid[0], *valid[:-1]],
            ["native,switch,12,0,1,,", *valid[1:]],
            ["guest,switch,12,0,1,3,2", *valid[1:]],
        ):
            with self.subTest(rows=rows), self.assertRaises(ValueError):
                samples(rows)
