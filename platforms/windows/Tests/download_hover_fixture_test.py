"""Check the exact repository inputs before staging the Windows hover test."""

import hashlib
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]


class DownloadHoverFixtureTests(unittest.TestCase):
    def test_staged_helper_pins_match_the_checkout(self):
        source = Path(__file__).with_name("pinned_download_hover.ps1").read_text(encoding="utf-8")
        helpers = dict(re.findall(r"\$(\w+)=Join-Path \$repo '([^']+)'", source))
        self.assertEqual(
            set(helpers),
            {
                "main",
                "inputSource",
                "fixtureModule",
                "privateNative",
                "featureSource",
                "commandSource",
                "caseServer",
                "childFixture",
            },
        )
        for variable, relative in helpers.items():
            with self.subTest(helper=variable):
                digest = hashlib.sha256((ROOT / relative.replace("\\", "/")).read_bytes()).hexdigest().upper()
                self.assertRegex(source, rf"\${variable}(?:\)\.Hash -cne |,)'{digest}'")
