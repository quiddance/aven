#include <algorithm>
#include <array>
#include <cassert>
#include <optional>
#include <set>
#include <string>
#include <vector>

#include "platforms/desktop/chromium/split_drop.h"

int main() {
  using aven::PreviewSplitDrop;
  using aven::SplitLayout;
  const gfx::Rect bounds(300, 30, 900, 600);
  const std::vector<std::string> ids{"first", "second", "third", "fourth"};
  const auto sector = [&](size_t index) {
    return gfx::Point(bounds.x() + bounds.width() * (2 * (index % 3) + 1) / 6,
                      bounds.y() + bounds.height() * (2 * (index / 3) + 1) / 6);
  };
  const std::array<std::pair<SplitLayout, size_t>, 9> pair_zones{{
      {SplitLayout::kStacked, 0},
      {SplitLayout::kStacked, 0},
      {SplitLayout::kStacked, 0},
      {SplitLayout::kSideBySide, 0},
      {SplitLayout::kSideBySide, 0},
      {SplitLayout::kSideBySide, 1},
      {SplitLayout::kStacked, 1},
      {SplitLayout::kStacked, 1},
      {SplitLayout::kStacked, 1},
  }};
  for (size_t sector_index = 0; sector_index < pair_zones.size();
       ++sector_index) {
    const auto [layout, slot] = pair_zones[sector_index];
    auto point = sector(sector_index);
    if (sector_index == 4)
      point = gfx::Point(point.x() - 10, point.y() - 10);
    const auto added = PreviewSplitDrop(ids[1], point, bounds,
                                        std::span(ids).first(1), std::nullopt);
    assert(added && added->layout == layout && added->panes[slot] == ids[1]);
    assert(added->frame == aven::SplitFrames(bounds, layout)[slot]);
    for (auto existing : {SplitLayout::kSideBySide, SplitLayout::kStacked}) {
      const auto moved = PreviewSplitDrop(ids[1], point, bounds,
                                          std::span(ids).first(2), existing);
      const auto expected = sector_index == 4 ? existing : layout;
      assert(moved && moved->layout == expected &&
             moved->panes[slot] == ids[1]);
    }
  }
  const std::array<std::pair<SplitLayout, size_t>, 9> triple_zones{{
      {SplitLayout::kColumns, 0},
      {SplitLayout::kTopRow, 0},
      {SplitLayout::kColumns, 2},
      {SplitLayout::kLeadingColumn, 0},
      {SplitLayout::kColumns, 1},
      {SplitLayout::kTrailingColumn, 2},
      {SplitLayout::kColumns, 0},
      {SplitLayout::kBottomRow, 2},
      {SplitLayout::kColumns, 2},
  }};
  for (auto current : {SplitLayout::kColumns, SplitLayout::kLeadingColumn,
                       SplitLayout::kTrailingColumn, SplitLayout::kTopRow,
                       SplitLayout::kBottomRow}) {
    for (size_t sector_index = 0; sector_index < triple_zones.size();
         ++sector_index) {
      const auto [layout, slot] = triple_zones[sector_index];
      for (size_t source = 0; source < 3; ++source) {
        auto expected = std::vector(ids.begin(), ids.begin() + 3);
        if (layout == current) {
          std::swap(expected[source], expected[slot]);
        } else {
          expected.erase(expected.begin() + source);
          expected.insert(expected.begin() + slot, ids[source]);
        }
        const auto moved =
            PreviewSplitDrop(ids[source], sector(sector_index), bounds,
                             std::span(ids).first(3), current);
        assert(moved && moved->layout == layout && moved->panes == expected);
      }
    }
  }
  for (size_t index = 0; index < 9; ++index) {
    const auto added =
        PreviewSplitDrop(ids[2], sector(index), bounds, std::span(ids).first(2),
                         SplitLayout::kStacked);
    const auto [layout, slot] = triple_zones[index];
    assert(added && added->layout == layout && added->panes[slot] == ids[2]);
    assert(std::set(added->panes.begin(), added->panes.end()) ==
           std::set(ids.begin(), ids.begin() + 3));
  }
  const auto grid = PreviewSplitDrop(
      ids[3], sector(8), bounds, std::span(ids).first(3), SplitLayout::kTopRow);
  assert(grid && grid->layout == SplitLayout::kGrid &&
         grid->panes.back() == ids[3]);
  assert(
      !PreviewSplitDrop("fifth", sector(8), bounds, grid->panes, grid->layout));
  const auto swap =
      PreviewSplitDrop(ids[3], sector(0), bounds, grid->panes, grid->layout);
  assert(swap && swap->panes.front() == ids[3] &&
         swap->panes.back() == grid->panes.front());
  assert(!PreviewSplitDrop(ids[1], gfx::Point(0, 0), bounds,
                           std::span(ids).first(1), std::nullopt));
  assert(!PreviewSplitDrop(ids[1], sector(0), bounds, std::span(ids).first(3),
                           SplitLayout::kStacked));
  const std::vector<std::string> duplicates{"first", "first"};
  assert(!PreviewSplitDrop(ids[1], sector(0), bounds, duplicates,
                           SplitLayout::kStacked));
  const aven::SplitSizing unequal{.65, .6, .4, 2};
  const auto resized =
      aven::ResizedSplitFrames(bounds, SplitLayout::kGrid, unequal);
  const auto retained =
      PreviewSplitDrop(ids[3], resized[0].CenterPoint(), bounds, ids,
                       SplitLayout::kGrid, unequal);
  assert(retained && retained->sizing == unequal && retained->slot == 0);
  assert(retained->frame == resized[0] && retained->panes[0] == ids[3]);
  const auto reset =
      PreviewSplitDrop(ids[2], sector(1), bounds, std::span(ids).first(2),
                       SplitLayout::kSideBySide, aven::SplitSizing{.7});
  assert(reset && !reset->sizing && reset->layout == SplitLayout::kTopRow);
  return 0;
}
