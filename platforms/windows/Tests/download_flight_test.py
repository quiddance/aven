"""Test Aven's download cue clock and creation-only admission with inert peers."""

import unittest
from pathlib import Path

import links_settings_test

WINDOWS = Path(__file__).resolve().parents[1]


class DownloadFlightTests(unittest.TestCase):
    def test_curve_and_arrival(self):
        source = (WINDOWS / "WinUI/DownloadFlight.h").read_text()
        start = source.index("struct DownloadMotion {")
        motion = source[start : source.index("\n};", start) + 3]
        fixture = r"""
#include <cassert>
#include <cmath>
ACTUAL
int main() {
  using M = DownloadMotion;
  assert(M::Progress(-1) == 0 && M::Progress(520) == 1);
  assert(std::abs(M::Progress(520 * .365) - .5375) < .001);
  for (int ms = 1; ms <= 520; ++ms) {
    const auto t = M::Progress(ms);
    assert(t > M::Progress(ms - 1) && t <= 1);
    const auto left = M::Curve(500, 356, 20, t);
    const auto right = M::Curve(500, 644, 980, t);
    assert(std::abs(left + right - 1000) < .001);
    assert(left >= 20 && right <= 980);
    const auto y = M::Curve(250, 150, 700, t);
    assert(y >= 150 && y <= 700);
  }
  assert(M::Bounce(-1) == 1 && M::Bounce(0) == 1);
  assert(std::abs(M::Bounce(90) - 1.14) < .001);
  assert(std::abs(M::Bounce(210) - .97) < .001);
  assert(M::Bounce(340) == 1 && M::kEnd == 860);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("ACTUAL", motion))

    def test_new_items_only(self):
        source = (WINDOWS / "chromium/pinned_downloads.h").read_text()
        start = source.index("inline void PinnedDownloads::OnDownloadCreated(")
        methods = source[start : source.index("inline void PinnedDownloads::OnDownloadRemoved(", start)]
        fixture = r"""
#include <cassert>
namespace content { struct DownloadManager {}; }
using ManagerType = content::DownloadManager;
struct Item {
  enum State { IN_PROGRESS, COMPLETE, INTERRUPTED, CANCELLED };
  State state = IN_PROGRESS;
  State GetState() const {return state;}
  bool allowed = true;
};
struct PinnedDownloads {
  ManagerType manager;
  ManagerType* Manager() {return &manager;}
  int refreshes = 0;
  void SchedulePublish(ManagerType*) {++refreshes;}
  bool Includes(Item& item) {return item.allowed;}
  struct Callback {
    int count = 0;
    bool enabled = true;
    explicit operator bool() const {return enabled;}
    void Run(Item*) {++count;}
  } started_;
  void OnDownloadCreated(ManagerType*, Item*);
  void OnDownloadUpdated(ManagerType*, Item*);
};
ACTUAL
int main() {
  PinnedDownloads d;
  ManagerType other;
  Item i;
  d.OnDownloadCreated(nullptr, &i);
  d.OnDownloadCreated(&other, &i);
  d.OnDownloadCreated(d.Manager(), nullptr);
  i.allowed = false;
  d.OnDownloadCreated(d.Manager(), &i);
  i.allowed = true;
  i.state = Item::COMPLETE;
  d.OnDownloadCreated(d.Manager(), &i);
  i.state = Item::IN_PROGRESS;
  d.started_.enabled = false;
  d.OnDownloadCreated(d.Manager(), &i);
  assert(!d.started_.count);
  d.started_.enabled = true;
  d.OnDownloadCreated(d.Manager(), &i);
  d.OnDownloadUpdated(d.Manager(), &i);
  i.state = Item::COMPLETE;
  d.OnDownloadUpdated(d.Manager(), &i);
  assert(d.started_.count == 1 && d.refreshes == 9);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("ACTUAL", methods))
