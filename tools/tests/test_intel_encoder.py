import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


class IntelEncoderTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which("c++"), "A C++ compiler is required")
    def test_retry_eligibility(self):
        patch = Path(__file__).resolve().parents[2] / "platforms/macos/chromium/patches/native-ui.patch"
        added = "\n".join(line[1:] for line in patch.read_text().splitlines() if line.startswith("+"))
        policy = re.search(r"bool CanUseMacSoftwareH264\(.*?\n}", added, re.DOTALL)
        self.assertIsNotNone(policy)
        source = (
            """
#include <cstddef>
using std::size_t;
enum class EncoderType { kNoPreference, kHardware, kSoftware };
enum class VideoCodec { kH264, kHEVC };
struct Bitrate { enum class Mode { kExternal, kConstant, kVariable }; };
"""
            + policy.group()
            + """
int main() {
  using E = EncoderType;
  using C = VideoCodec;
  using M = Bitrate::Mode;
  return !CanUseMacSoftwareH264(E::kNoPreference, C::kH264, true, 1, M::kConstant)
      || !CanUseMacSoftwareH264(E::kNoPreference, C::kH264, true, 1, M::kVariable)
      || CanUseMacSoftwareH264(E::kHardware, C::kH264, true, 1, M::kConstant)
      || !CanUseMacSoftwareH264(E::kSoftware, C::kH264, true, 1, M::kConstant)
      || CanUseMacSoftwareH264(E::kSoftware, C::kH264, true, 1, M::kExternal)
      || CanUseMacSoftwareH264(E::kSoftware, C::kH264, true, 2, M::kConstant)
      || CanUseMacSoftwareH264(E::kSoftware, C::kH264, false, 1, M::kConstant)
      || CanUseMacSoftwareH264(E::kNoPreference, C::kHEVC, true, 1, M::kConstant)
      || CanUseMacSoftwareH264(E::kNoPreference, C::kH264, false, 1, M::kConstant)
      || CanUseMacSoftwareH264(E::kNoPreference, C::kH264, true, 2, M::kConstant)
      || CanUseMacSoftwareH264(E::kNoPreference, C::kH264, true, 1, M::kExternal);
}
"""
        )
        with tempfile.TemporaryDirectory() as folder:
            binary = Path(folder) / "policy"
            subprocess.run(["c++", "-std=c++20", "-x", "c++", "-", "-o", binary], input=source, text=True, check=True)
            subprocess.run([binary], check=True)
