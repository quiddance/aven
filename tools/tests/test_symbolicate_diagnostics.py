import sys
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import symbolicate_diagnostics as diagnostics

BUILD = "9D7BB5E1-60FA-338E-88B0-D1CB1C2F0D5D"


class SymbolicationTests(unittest.TestCase):
    def test_browser_and_posthog_share_offsets(self):
        stack = {"build": BUILD, "offsets": [32, 40]}
        provider = {"properties": {"aven_build": BUILD, "aven_offsets": [32, 40]}}
        self.assertEqual(diagnostics.read_stack({"stack": stack}), diagnostics.read_stack(provider))
        with (
            patch.object(diagnostics, "images", return_value={BUILD: "arm64"}),
            patch.object(diagnostics.subprocess, "run") as run,
        ):
            diagnostics.resolve(Path("symbols"), provider)
            self.assertEqual(run.call_args.args[0][-3:], ["-offset", "0x20", "0x28"])

    def test_mismatch_or_untrusted_values_never_reach_atos(self):
        with patch.object(diagnostics, "images", return_value={}), patch.object(diagnostics.subprocess, "run") as run:
            for offsets in [[32], [False], ["-p"], [2**26], [0], [], [32] * 7]:
                with self.assertRaises(ValueError):
                    diagnostics.resolve(Path("symbols"), {"stack": {"build": BUILD, "offsets": offsets}})
            run.assert_not_called()
