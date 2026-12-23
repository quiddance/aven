#include <cassert>
#include <limits>
#include "aven_desktop/split_resizing.h"

int main() {
  using namespace aven;
  const gfx::Rect board(30, 50, 900, 600);
  for (int i = 0; i != 8; ++i) {
    const auto layout = static_cast<SplitLayout>(i);
    const auto sizing = SplitSizing::Defaults(layout);
    const auto panes = ResizedSplitFrames(board, layout, sizing);
    const auto dividers = SplitDividers(board, layout, sizing);
    assert(dividers.size() ==
           (layout == SplitLayout::kGrid ? 4 : panes.size() - 1));
    for (const auto& divider : dividers) {
      assert(board.Contains(divider.frame) && !divider.frame.IsEmpty());
      for (const auto& pane : panes)
        assert(!pane.Intersects(divider.frame));
      SplitResize adjustment(layout, divider, sizing);
      const double value = (sizing.*divider.fraction) + .01;
      assert(adjustment.SetFraction(value));
      assert(adjustment.sizing.*divider.fraction == value);
      assert(adjustment.sizing.Valid(layout));
      assert(!adjustment.SetFraction(0));
      assert(!adjustment.SetFraction(1));
      assert(!adjustment.SetFraction(std::numeric_limits<double>::quiet_NaN()));
      assert(!adjustment.SetFraction(divider.minimum - .001));
      assert(!adjustment.SetFraction(divider.maximum + .001));
      assert(adjustment.sizing.*divider.fraction == value);
      assert(adjustment.SetFraction(divider.minimum * 100 / 100));
      assert(adjustment.SetFraction(divider.maximum * 100 / 100));
      assert(adjustment.SetFraction(sizing.*divider.fraction));
      adjustment.sizing.Normalize(layout);
      assert(adjustment.sizing == sizing);
      for (double distance : {-10000., 10000.}) {
        SplitResize drag(layout, divider, sizing);
        drag.Update(distance);
        assert(drag.sizing.Valid(layout));
        for (const auto& pane :
             ResizedSplitFrames(board, layout, drag.sizing)) {
          assert(board.Contains(pane));
          assert(pane.width() >= 160 && pane.height() >= 120);
        }
      }
    }
  }
  for (const auto id : {SplitDivider::kTop, SplitDivider::kBottom,
                        SplitDivider::kLeft, SplitDivider::kRight}) {
    const bool rows = id == SplitDivider::kTop || id == SplitDivider::kBottom;
    const bool first = id == SplitDivider::kTop || id == SplitDivider::kLeft;
    auto dividers = SplitDividers(board, SplitLayout::kGrid, {});
    auto divider =
        *std::find_if(dividers.begin(), dividers.end(),
                      [id](const auto& value) { return value.id == id; });
    SplitResize drag(SplitLayout::kGrid, divider, {});
    assert(!drag.Update(90));
    assert(drag.sizing.axis == (rows ? 1 : 2));
    assert((first ? drag.sizing.secondary : drag.sizing.tertiary) > .5);
    assert((first ? drag.sizing.tertiary : drag.sizing.secondary) == .5);
    dividers = SplitDividers(board, SplitLayout::kGrid, drag.sizing);
    assert(dividers.size() == 3);
    const auto group = *std::find_if(
        dividers.begin(), dividers.end(),
        [](const auto& value) { return value.id == SplitDivider::kPrimary; });
    SplitResize grouped(SplitLayout::kGrid, group, drag.sizing);
    grouped.Update(70);
    const auto panes =
        ResizedSplitFrames(board, SplitLayout::kGrid, grouped.sizing);
    if (rows) {
      assert(panes[0].height() == panes[1].height());
      assert(panes[2].height() == panes[3].height());
      assert(group.frame.width() == board.width());
    } else {
      assert(panes[0].width() == panes[2].width());
      assert(panes[1].width() == panes[3].width());
      assert(group.frame.height() == board.height());
    }
    assert(drag.Update(0));
    drag.sizing.Normalize(SplitLayout::kGrid);
    assert(SplitDividers(board, SplitLayout::kGrid, drag.sizing).size() == 4);
  }
  SplitSizing sizing{.3};
  auto divider = SplitDividers(board, SplitLayout::kSideBySide, sizing).front();
  SplitResize drag(SplitLayout::kSideBySide, divider, sizing);
  const double center = divider.length * .2;
  assert(drag.Update(center));
  assert(!drag.Update(center + 11) && drag.sizing.primary == .5);
  assert(!drag.Update(center + 13) && drag.sizing.primary > .5);
  assert(drag.Update(center + 7) && drag.sizing.primary == .5);
  const auto previous = drag.sizing;
  assert(!drag.Update(std::numeric_limits<double>::quiet_NaN()));
  assert(drag.sizing == previous);
}
