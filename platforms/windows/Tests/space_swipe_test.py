"""Exercise the Windows sidebar swipe policy with a controlled clock."""

import unittest
from pathlib import Path

import links_settings_test


class SpaceSwipeTests(unittest.TestCase):
    def test_distance_reversal_flick_and_limits(self):
        fixture = r"""
#include <cassert>
#include "platforms/windows/WinUI/SpaceSwipe.h"

int main() {
  using aven::winui::SpaceSwipe;
  using namespace std::chrono_literals;
  const auto now = SpaceSwipe::Clock::time_point{};
  const std::vector<std::string> order{"one", "two", "three"};
  for (const auto& spaces : {order, std::vector<std::string>{"one"}}) {
    SpaceSwipe drawer{"one", 320};
    drawer.Advance(spaces, -80, now, true);
    assert(drawer.OpensDownloads(spaces) && !drawer.ShouldCommit(now));
    drawer.Advance(spaces, 80, now + 15ms, true);
    assert(!drawer.OpensDownloads(spaces) && drawer.Progress() == 0);
    drawer.Advance(spaces, -240, now + 40ms, true);
    assert(drawer.OpensDownloads(spaces) && drawer.ShouldCommit(now + 40ms));
    assert(drawer.Target(spaces).empty());
    SpaceSwipe back{{}, 320};
    back.Track(50, now);
    back.Track(75, now + 30ms);
    assert(back.ShouldCommit(now + 30ms));
    back.Track(-115, now + 50ms);
    assert(!back.ShouldCommit(now + 50ms));
  }
  SpaceSwipe middle{"two", 320};
  middle.Advance(order, -240, now, true);
  assert(!middle.OpensDownloads(order) && middle.Target(order) == "one");
  SpaceSwipe end{"three", 320};
  end.Advance(order, 240, now, true);
  assert(!end.OpensDownloads(order) && end.Progress() == 0);
  for (int sign : {-1, 1}) {
    aven::winui::SpaceSwipeAxis axis;
    for (int i = 0; i < 24; ++i) {
      const auto tick = now + i * 12ms;
      assert(!axis.Accept(false, sign * 28, tick));
      assert(!axis.Accept(true, sign * 4, tick));
    }
    assert(!axis.Accept(false, 2, now + 290ms));
    assert(axis.Accept(true, sign * 47, now + 292ms));
    assert(!axis.Accept(false, 120, now + 300ms));
    assert(axis.Accept(true, sign, now + 500ms));
  }
  for (const int sign : {-1, 1}) {
    SpaceSwipe drag{"two", 320};
    drag.Advance(order, sign * 120, now);
    assert(!drag.ShouldCommit(now));
    assert(drag.Target(order) == (sign > 0 ? "three" : "one"));
    drag.Advance(order, sign * 72, now + 100ms);
    assert(drag.Progress() == 0.5 && drag.ShouldCommit(now + 100ms));
    drag.Advance(order, -sign * 48, now + 115ms);
    assert(!drag.ShouldCommit(now + 115ms));
    drag.Advance(order, -sign * 144, now + 125ms);
    assert(drag.Progress() == 0 && drag.Target(order).empty());
    drag.Advance(order, -sign * 60, now + 140ms);
    drag.Advance(order, -sign * 60, now + 170ms);
    assert(drag.Direction() == -sign && drag.ShouldCommit(now + 170ms));
    drag.Advance(order, -sign * 3000, now + 230ms);
    assert(drag.Progress() == 1);
    assert(drag.AtLimit(-sign) && !drag.AtLimit(sign));
    static_assert(SpaceSwipe::idle < SpaceSwipe::axis_lock);
    drag.pending = true;
    drag.Advance(order, sign * 3000, now + 240ms);
    assert(drag.Direction() == -sign);
    SpaceSwipe edge{sign > 0 ? "three" : "one", 320};
    edge.Advance(order, sign * 400, now);
    assert(edge.Target(order).empty() && !edge.ShouldCommit(now));
    edge.Advance(order, -sign * 60, now + 15ms);
    edge.Advance(order, -sign * 60, now + 130ms);
    assert(!edge.ShouldCommit(now + 130ms));
    assert(edge.Target(order) == "two");
    assert(edge.Target({"two"}).empty());
    assert(edge.Target({}).empty());
  }
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)

    def test_backdrop_interruption_and_motion_fallback(self):
        source = (Path(__file__).resolve().parents[1] / "WinUI/BrowserBackground.h").read_text()
        start = source.index("struct BackdropFrame {")
        end = source.index("class SpacePalette {", start)
        fixture = r"""
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <optional>
namespace Windows::UI {
struct Color {
  uint8_t A, R, G, B;
  bool operator==(const Color&) const = default;
};
}
ACTUAL
int main() {
  using namespace std::chrono_literals;
  const BackdropTransition::Clock::time_point now{};
  const BackdropFrame solid{{255, 28, 65, 180}, {255, 28, 65, 180}, {}, 0};
  const BackdropFrame gradient{{180, 235, 65, 100}, {180, 38, 215, 165},
                               {120, 100, 140, 255}, .15};
  BackdropTransition blend;
  blend.Set(solid, false);
  assert(blend.current == solid && !blend.running);
  blend.Set(gradient, true);
  blend.Advance(now);
  assert(blend.current == solid);
  blend.Advance(now + 45ms);
  const auto midway = blend.current;
  assert(midway.first.A < 255 && midway.first.A > 180);
  assert(midway.first.R > 28 && midway.first.R < 235);
  assert(midway.last.G > 65 && midway.last.G < 215);
  assert(midway.bottom.A > 0 && midway.bottom.A < 120 && midway.bottom.B == 255);
  assert(midway.grain > 0 && midway.grain < gradient.grain);
  blend.Set(gradient, true);
  assert(blend.start == now);
  blend.Set(solid, true);
  blend.Advance(now + 61ms);
  assert(blend.current == midway);
  blend.Advance(now + 101ms);
  assert(blend.current.grain < midway.grain && blend.current.bottom.B == 255);
  blend.Advance(now + 301ms);
  assert(blend.current == solid && !blend.running);
  blend.Set(gradient, true);
  blend.Advance(now + 350ms);
  blend.Set(gradient, false);
  blend.Advance(now + 380ms);
  assert(blend.current == gradient && !blend.running);
  blend.Set(gradient, true);
  assert(!blend.running);
}
"""
        links_settings_test.LinksSettingsTests.compile_run(self, fixture.replace("ACTUAL", source[start:end]))

    def test_palette_preview_and_publication(self):
        source = (Path(__file__).resolve().parents[1] / "WinUI/BrowserBackground.h").read_text()
        start = source.index("class SpacePalette {")
        end = source.index("class BrowserBackground {", start)
        fixture = r"""
#include <algorithm>
#include <array>
#include <cassert>
#include <optional>
#include <string_view>
namespace Windows::UI { using Color = int; }
namespace appearance { constexpr double kDefaultBackgroundOpacity = 1; }
enum class SpaceAppearance { kAutomatic, kLight, kDark };
struct SpaceStyleDisplay {
  SpaceAppearance appearance;
  double effective_opacity, effective_grain;
  const wchar_t* tint;
  int gradient_count;
  double hue, second_hue, third_hue, saturation;
};
std::optional<int> ParseSpaceTint(std::wstring_view tint) {
  if (tint.empty()) return {};
  return tint.front();
}
ACTUAL
int main() {
  SpacePalette palette;
  wchar_t tint[] = L"one";
  SpaceStyleDisplay first{SpaceAppearance::kLight, .8, .1, tint, 0, 0, 0, 0, 0};
  SpaceStyleDisplay next{SpaceAppearance::kDark, .7, .2, nullptr, 3, .1, .2, .3, .9};
  assert(palette.Set(first));
  const auto original = palette.Current();
  assert(palette.Preview(&next));
  const auto preview = palette.Current();
  assert(preview.mode == SpaceAppearance::kDark && !preview.tint);
  assert(preview.gradient_count == 3 && preview.hues[2] == .3);
  assert(preview.opacity == .7 && preview.grain == .2 && preview.saturation == .9);
  assert(!palette.Preview(&next));
  tint[0] = L'x';
  assert(palette.Preview(nullptr) && palette.Current() == original);
  assert(palette.Current().tint == L'o');
  assert(palette.Preview(&next));
  assert(!palette.Set(first));
  assert(palette.Current() == preview);
  assert(palette.Preview(nullptr) && palette.Current().tint == L'x');
  assert(palette.Preview(&next));
  assert(!palette.Set(next));
  assert(!palette.Preview(nullptr) && palette.Current() == preview);
}
""".replace("ACTUAL", source[start:end])
        links_settings_test.LinksSettingsTests.compile_run(self, fixture)
