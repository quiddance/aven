"""Exercise the shared WinUI sidebar edge against an explicit clock."""

import unittest
from pathlib import Path

import links_settings_test


class SidebarMotionTests(unittest.TestCase):
    def test_pinned_and_overlay_edges_follow_the_same_slide(self):
        source = (Path(__file__).resolve().parents[1] / "WinUI/SidebarStyle.h").read_text()
        start = source.index("struct SidebarFrame {")
        end = source.index("inline bool SidebarAnimationsEnabled()", start)
        fixture = r"""
#include <cassert>
#include <chrono>
#include <cmath>
#include <optional>
#include <initializer_list>
ACTUAL
int main() {
  using namespace std::chrono_literals;
  const SidebarSlide::Clock::time_point now{};
  for (bool pinned : {false, true}) {
    for (bool left : {false, true}) {
      const auto hidden = SidebarFrame::For(326, false, pinned);
      const auto shown = SidebarFrame::For(326, true, pinned);
      for (bool opening : {false, true}) {
        SidebarSlide motion(opening ? hidden : shown, opening ? shown : hidden);
        assert(motion.ExpandingPage() == (pinned && !opening));
        double previous = opening ? 0 : 326;
        for (int ms = 0; ms <= 250; ++ms) {
          assert(motion.Advance(now + std::chrono::milliseconds(ms)) == (ms < 250));
          const auto frame = motion.current;
          const double edge = 326 - std::abs(frame.Offset(326, left));
          assert(frame.Offset(326, left) * (left ? -1 : 1) >= 0);
          assert(frame.inset == (pinned ? edge : 0));
          assert(frame.clip == (pinned ? 0 : edge));
          assert(opening ? edge >= previous : edge <= previous);
          assert(std::abs(previous - edge) <= 2);
          previous = edge;
          if (ms == 125) {
            assert(edge == 163);
            SidebarSlide reverse(frame, motion.from);
            assert(reverse.Advance(now));
            assert(reverse.current.Offset(326, left) == frame.Offset(326, left));
            assert(!reverse.Advance(now + 1s));
            assert(reverse.current.Offset(326, left) == motion.from.Offset(326, left));
          }
        }
        assert(previous == (opening ? 326 : 0));
      }
    }
  }
}
""".replace("ACTUAL", source[start:end])
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)
