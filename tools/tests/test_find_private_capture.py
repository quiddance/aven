"""Only the synthetic dark private palette belongs in this Windows group."""

import unittest
from itertools import product

from tools.tests import test_find_initial_capture as fixtures

PRIVATE = list(product(("dark",), ("empty", "short", "long", "no-match"), (360, 240, 249, 250)))


class FindPrivateCaptureTests(unittest.TestCase):
    invoke = fixtures.FindInitialCaptureTests.invoke
    check_setup = fixtures.FindInitialCaptureTests.check_setup

    def test_private_palette(self):
        self.check_setup("private", PRIVATE, "private-")

    def test_rejects_wrong_palette_or_sequence(self):
        good = fixtures.stream("private-main", PRIVATE)
        for failure, data in {
            "light": good.replace(b" dark ", b" light ", 1),
            "regular dark": fixtures.stream("fresh-main", PRIVATE),
            "wrong side": fixtures.stream("private-candidate", PRIVATE),
            "short first": fixtures.stream("private-main", PRIVATE[4:8] + PRIVATE[:4] + PRIVATE[8:]),
            "missing no-match": fixtures.stream("private-main", PRIVATE[:12]),
            "extra palette": good + good,
            "truncated": good[:-1],
        }.items():
            with self.subTest(failure=failure):
                self.invoke("main", "private", data, reject=True)
