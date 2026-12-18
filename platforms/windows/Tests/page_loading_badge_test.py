"""Exercise page progress against a controlled clock, including rapid updates."""

import unittest
from pathlib import Path

import links_settings_test


class LoadingArcTests(unittest.TestCase):
    def test_estimates_animation_and_reduced_motion(self):
        source = (Path(__file__).resolve().parents[1] / "chromium/page_loading_badge.h").read_text()
        start = source.index("struct LoadingArc {")
        end = source.index("\n};", start) + 3
        fixture = r"""
#include <algorithm>
#include <cassert>
#include <cmath>
#include <optional>
ACTUAL
int main() {
  LoadingArc a;
  for (double value : {0., 1., -0.1, 1.1, double(NAN), double(INFINITY)}) {
    a.Update(0.45, 0, true);
    a.Update(value, 0, true);
    assert(!a.fraction && a.Sweep(55) == 0.28);
    assert(a.Angle(550, true) == 90 && a.Angle(1100, true) == -90);
    assert(a.Moving(160, true));
    assert(!a.Moving(160, false) && a.Angle(550, false) == -90);
  }
  a.Update(0.25, 0, true);
  assert(!a.Moving(0, true) && a.Sweep(0) == 0.25);
  a.Update(0.75, 20, true);
  assert(a.Sweep(20) == 0.25 && a.Moving(20, true));
  assert(a.Sweep(100) == 0.625 && a.Angle(100, true) == -90);
  a.Update(0.75, 100, true);
  assert(a.Sweep(180) == 0.75 && !a.Moving(180, true));
  a.Update(0.9, 180, true);
  const double previous = a.Sweep(240);
  a.Update(0.95, 240, true);
  assert(std::abs(a.Sweep(240) - previous) < 1e-9);
  assert(a.Sweep(400) == 0.95);
  a.Update(0.12, 410, false);
  assert(a.Sweep(410) == 0.12 && !a.Moving(410, false));
  a = {};
  assert(!a.fraction && a.Sweep(0) == 0.28);
}
""".replace("ACTUAL", source[start:end])
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)

    def test_glance_can_display_a_page_before_it_can_be_promoted(self):
        source = (Path(__file__).resolve().parents[1] / "chromium/window.cc").read_text()
        start = source.index("WindowsWindow::PinnedGlanceController::ReadyDocument() const {")
        body = source[source.index("{", start) : source.index("\n}", start) + 2]
        fixture = r"""
#include <cassert>
#include <optional>
struct Page {
  bool loading = true;
  bool complete = false;
  bool IsLoading() const { return loading; }
  bool IsDocumentOnLoadCompletedInPrimaryMainFrame() const { return complete; }
};
struct Owner {
  Page* page_ = nullptr;
  std::optional<int> permitted;
  std::optional<int> PresentableDocument() const { return permitted; }
  std::optional<int> ReadyDocument() const ACTUAL
};
int main() {
  Owner owner;
  assert(!owner.ReadyDocument());
  Page page;
  owner.page_ = &page;
  owner.permitted = 17;
  assert(owner.PresentableDocument() && !owner.ReadyDocument());
  page.complete = true;
  assert(!owner.ReadyDocument());
  page.loading = false;
  assert(owner.ReadyDocument() == 17);
  owner.permitted.reset();
  assert(!owner.ReadyDocument());
  page.complete = false;
  owner.permitted = 18;
  assert(!owner.ReadyDocument());
}
""".replace("ACTUAL", body)
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)
