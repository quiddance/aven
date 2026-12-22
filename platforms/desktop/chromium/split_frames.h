#ifndef AVEN_DESKTOP_SPLIT_FRAMES_H_
#define AVEN_DESKTOP_SPLIT_FRAMES_H_

#include <algorithm>
#include <array>
#include <optional>
#include <string_view>
#include <vector>

#include "ui/gfx/geometry/rect.h"

namespace aven {

inline constexpr int kSplitGutter = 6;
inline constexpr size_t kSplitLimit = 4;

enum class SplitLayout {
  kSideBySide,
  kStacked,
  kColumns,
  kLeadingColumn,
  kTrailingColumn,
  kTopRow,
  kBottomRow,
  kGrid,
};

inline constexpr std::array<std::string_view, 8> kSplitLayoutNames = {
    "sideBySide",     "stacked", "columns",   "leadingColumn",
    "trailingColumn", "topRow",  "bottomRow", "grid"};

inline std::string_view SplitLayoutName(SplitLayout layout) {
  const auto index = static_cast<size_t>(layout);
  return index < kSplitLayoutNames.size() ? kSplitLayoutNames[index]
                                          : std::string_view();
}

inline std::optional<SplitLayout> SplitLayoutFromName(std::string_view name) {
  const auto found = std::ranges::find(kSplitLayoutNames, name);
  if (found == kSplitLayoutNames.end())
    return std::nullopt;
  return static_cast<SplitLayout>(found - kSplitLayoutNames.begin());
}

inline std::vector<gfx::Rect> SplitFrames(const gfx::Rect& board,
                                          SplitLayout layout) {
  const auto cells = [&](int columns, int rows) {
    const int gap_x =
        columns > 1 ? std::min(kSplitGutter, board.width() / (columns - 1)) : 0;
    const int gap_y =
        rows > 1 ? std::min(kSplitGutter, board.height() / (rows - 1)) : 0;
    const int width = board.width() - (columns - 1) * gap_x;
    const int height = board.height() - (rows - 1) * gap_y;
    std::vector<gfx::Rect> frames;
    for (int row = 0; row < rows; ++row) {
      for (int col = 0; col < columns; ++col) {
        const int x = col * width / columns;
        const int y = row * height / rows;
        frames.emplace_back(
            board.x() + x + col * gap_x, board.y() + y + row * gap_y,
            (col + 1) * width / columns - x, (row + 1) * height / rows - y);
      }
    }
    return frames;
  };
  switch (layout) {
    case SplitLayout::kSideBySide:
      return cells(2, 1);
    case SplitLayout::kStacked:
      return cells(1, 2);
    case SplitLayout::kColumns:
      return cells(3, 1);
    case SplitLayout::kGrid:
      return cells(2, 2);
    default:
      break;
  }
  const auto tiles = cells(2, 2);
  switch (layout) {
    case SplitLayout::kLeadingColumn:
      return {{tiles[0].x(), tiles[0].y(), tiles[0].width(), board.height()},
              tiles[1],
              tiles[3]};
    case SplitLayout::kTrailingColumn:
      return {tiles[0],
              tiles[2],
              {tiles[1].x(), tiles[1].y(), tiles[1].width(), board.height()}};
    case SplitLayout::kTopRow:
      return {{tiles[0].x(), tiles[0].y(), board.width(), tiles[0].height()},
              tiles[2],
              tiles[3]};
    case SplitLayout::kBottomRow:
      return {tiles[0],
              tiles[1],
              {tiles[2].x(), tiles[2].y(), board.width(), tiles[2].height()}};
    default:
      return {};
  }
}

}  // namespace aven

#endif  // AVEN_DESKTOP_SPLIT_FRAMES_H_
