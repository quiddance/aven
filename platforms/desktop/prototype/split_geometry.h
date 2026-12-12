#ifndef AVEN_DESKTOP_PROTOTYPE_SPLIT_GEOMETRY_H_
#define AVEN_DESKTOP_PROTOTYPE_SPLIT_GEOMETRY_H_

#include <algorithm>
#include <vector>

#include "include/internal/cef_types_wrappers.h"
#include "workspace.h"

namespace aven::desktop {

inline constexpr int kSplitGutterDips = 6;

inline std::vector<CefRect> SplitFrames(const CefRect& page,
                                        int gutter,
                                        SplitLayout layout) {
  const auto cells = [&](int columns, int rows) {
    const int horizontal =
        columns > 1 ? std::clamp(gutter, 0, page.width / (columns - 1)) : 0;
    const int vertical =
        rows > 1 ? std::clamp(gutter, 0, page.height / (rows - 1)) : 0;
    const int width = page.width - (columns - 1) * horizontal;
    const int height = page.height - (rows - 1) * vertical;
    std::vector<CefRect> result;
    for (int row = 0; row < rows; ++row) {
      const int top = row * height / rows;
      for (int column = 0; column < columns; ++column) {
        const int left = column * width / columns;
        result.emplace_back(page.x + left + column * horizontal,
                            page.y + top + row * vertical,
                            (column + 1) * width / columns - left,
                            (row + 1) * height / rows - top);
      }
    }
    return result;
  };
  using Layout = SplitLayout;
  switch (layout) {
    case Layout::kSideBySide:
      return cells(2, 1);
    case Layout::kStacked:
      return cells(1, 2);
    case Layout::kColumns:
      return cells(3, 1);
    case Layout::kGrid:
      return cells(2, 2);
    default:
      break;
  }
  const auto tiles = cells(2, 2);
  switch (layout) {
    case Layout::kLeadingColumn:
      return {{tiles[0].x, tiles[0].y, tiles[0].width, page.height},
              tiles[1],
              tiles[3]};
    case Layout::kTrailingColumn:
      return {tiles[0],
              tiles[2],
              {tiles[1].x, tiles[1].y, tiles[1].width, page.height}};
    case Layout::kTopRow:
      return {{tiles[0].x, tiles[0].y, page.width, tiles[0].height},
              tiles[2],
              tiles[3]};
    case Layout::kBottomRow:
      return {tiles[0],
              tiles[1],
              {tiles[2].x, tiles[2].y, page.width, tiles[2].height}};
    default:
      return {};
  }
}

}  // namespace aven::desktop

#endif  // AVEN_DESKTOP_PROTOTYPE_SPLIT_GEOMETRY_H_
