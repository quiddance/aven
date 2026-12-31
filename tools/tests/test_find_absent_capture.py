"""A visible zero-result count is distinct from an empty Find query."""

import unittest
from itertools import product

from tools.tests import test_find_initial_capture as fixtures

ABSENT = list(product(fixtures.THEMES, ("no-match",), (250, 249, 240, 360)))


class FindAbsentCaptureTests(unittest.TestCase):
    invoke = fixtures.FindInitialCaptureTests.invoke
    check_setup = fixtures.FindInitialCaptureTests.check_setup

    def test_nonempty_query_without_matches(self):
        self.check_setup("absent", ABSENT, "absent-")

    def test_rejects_wrong_state_setup_or_order(self):
        good = fixtures.stream("absent-main", ABSENT)
        for failure, data in {
            "empty query": fixtures.stream("absent-main", fixtures.INITIAL),
            "wrong setup": fixtures.stream("initial-main", ABSENT),
            "wrong side": fixtures.stream("absent-candidate", ABSENT),
            "reordered": fixtures.stream("absent-main", [ABSENT[1], ABSENT[0], *ABSENT[2:]]),
            "missing dark": fixtures.stream("absent-main", ABSENT[:4]),
            "truncated": good[:-1],
            "trailing": good + b"x",
        }.items():
            with self.subTest(failure=failure):
                self.invoke("main", "absent", data, reject=True)
