#ifndef AVEN_DESKTOP_SPLIT_RESIZING_H_
#define AVEN_DESKTOP_SPLIT_RESIZING_H_

#include <cmath>
#include <optional>

#include "aven_desktop/split_frames.h"

namespace aven {

struct SplitSizing {
  double primary = .5, secondary = .5, tertiary = .5;
  // 0: balanced grid, 1: rows, 2: columns; matches the Core bridge.
  int axis = 0;
  bool operator==(const SplitSizing&) const = default;
  static SplitSizing Defaults(SplitLayout layout) {
    return layout == SplitLayout::kColumns ? SplitSizing{1. / 3, 2. / 3}
                                           : SplitSizing{};
  }
  bool Valid(SplitLayout layout) const {
    for (double value : {primary, secondary, tertiary})
      if (!std::isfinite(value) || value <= 0 || value >= 1)
        return false;
    return axis >= 0 && axis <= 2 &&
           (layout == SplitLayout::kGrid ? axis != 0 || *this == SplitSizing{}
                                         : axis == 0) &&
           (layout != SplitLayout::kColumns || primary < secondary);
  }
  void Normalize(SplitLayout layout) {
    auto plain = *this;
    plain.axis = 0;
    if (plain == Defaults(layout))
      axis = 0;
  }
};

inline std::vector<gfx::Rect> ResizedSplitFrames(const gfx::Rect& board,
                                                 SplitLayout layout,
                                                 SplitSizing sizing) {
  if (!sizing.Valid(layout))
    sizing = SplitSizing::Defaults(layout);
  auto divide = [](const gfx::Rect& rect, bool horizontal, double fraction) {
    const int extent = horizontal ? rect.width() : rect.height();
    const int gap = std::min(kSplitGutter, extent);
    const int length = extent - gap;
    const int first = std::lround(length * fraction);
    return horizontal
               ? std::vector<gfx::Rect>{{rect.x(), rect.y(), first,
                                         rect.height()},
                                        {rect.x() + first + gap, rect.y(),
                                         length - first, rect.height()}}
               : std::vector<gfx::Rect>{
                     {rect.x(), rect.y(), rect.width(), first},
                     {rect.x(), rect.y() + first + gap, rect.width(),
                      length - first}};
  };
  switch (layout) {
    case SplitLayout::kSideBySide:
    case SplitLayout::kStacked:
      return divide(board, layout == SplitLayout::kSideBySide, sizing.primary);
    case SplitLayout::kColumns: {
      const int gap = std::min(kSplitGutter, board.width() / 2);
      const int width = board.width() - 2 * gap;
      const int a = std::lround(width * sizing.primary);
      const int b = std::lround(width * sizing.secondary);
      return {{board.x(), board.y(), a, board.height()},
              {board.x() + a + gap, board.y(), b - a, board.height()},
              {board.x() + b + 2 * gap, board.y(), width - b, board.height()}};
    }
    case SplitLayout::kLeadingColumn:
    case SplitLayout::kTrailingColumn: {
      const bool leading = layout == SplitLayout::kLeadingColumn;
      const auto columns = divide(board, true, sizing.primary);
      const auto pair =
          divide(columns[leading ? 1 : 0], false, sizing.secondary);
      return leading ? std::vector<gfx::Rect>{columns[0], pair[0], pair[1]}
                     : std::vector<gfx::Rect>{pair[0], pair[1], columns[1]};
    }
    case SplitLayout::kTopRow:
    case SplitLayout::kBottomRow: {
      const bool top = layout == SplitLayout::kTopRow;
      const auto rows = divide(board, false, sizing.primary);
      const auto pair = divide(rows[top ? 1 : 0], true, sizing.secondary);
      return top ? std::vector<gfx::Rect>{rows[0], pair[0], pair[1]}
                 : std::vector<gfx::Rect>{pair[0], pair[1], rows[1]};
    }
    case SplitLayout::kGrid: {
      const bool columns = sizing.axis == 2;
      const auto groups = divide(board, columns, sizing.primary);
      const auto a = divide(groups[0], !columns, sizing.secondary);
      const auto b = divide(groups[1], !columns, sizing.tertiary);
      return columns ? std::vector<gfx::Rect>{a[0], b[0], a[1], b[1]}
                     : std::vector<gfx::Rect>{a[0], a[1], b[0], b[1]};
    }
  }
  return {};
}

struct SplitDivider {
  enum ID { kPrimary, kSecondary, kTop, kBottom, kLeft, kRight };
  ID id;
  bool horizontal;
  gfx::Rect frame;
  double SplitSizing::* fraction;
  double length, minimum, maximum;
  double midpoint = .5;
};

inline std::vector<SplitDivider> SplitDividers(const gfx::Rect& board,
                                               SplitLayout layout,
                                               SplitSizing sizing) {
  if (!sizing.Valid(layout))
    sizing = SplitSizing::Defaults(layout);
  const auto p = ResizedSplitFrames(board, layout, sizing);
  using D = SplitDivider;
  auto divider = [](D::ID id, gfx::Rect a, gfx::Rect b, bool horizontal,
                    double SplitSizing::* fraction) {
    const auto frame =
        horizontal ? gfx::Rect(a.right(), a.y(), std::max(0, b.x() - a.right()),
                               a.height())
                   : gfx::Rect(a.x(), a.bottom(), a.width(),
                               std::max(0, b.y() - a.bottom()));
    const double length = std::max(
        1, horizontal ? a.width() + b.width() : a.height() + b.height());
    const double minimum =
        std::min(horizontal ? 160. : 120., length / 2) / length;
    return D{id, horizontal, frame, fraction, length, minimum, 1 - minimum};
  };
  auto pair = [&](int a, int b) {
    auto rect = p[a];
    rect.Union(p[b]);
    return rect;
  };
  switch (layout) {
    case SplitLayout::kSideBySide:
    case SplitLayout::kStacked:
      return {divider(D::kPrimary, p[0], p[1],
                      layout == SplitLayout::kSideBySide,
                      &SplitSizing::primary)};
    case SplitLayout::kColumns: {
      const double length =
          std::max(1, p[0].width() + p[1].width() + p[2].width());
      const double minimum = std::min(160., length / 3) / length;
      auto a = divider(D::kPrimary, p[0], p[1], true, &SplitSizing::primary);
      auto b =
          divider(D::kSecondary, p[1], p[2], true, &SplitSizing::secondary);
      a.length = b.length = length;
      a.minimum = minimum;
      a.maximum = std::max(minimum, sizing.secondary - minimum);
      b.minimum = std::min(1 - minimum, sizing.primary + minimum);
      b.maximum = 1 - minimum;
      a.midpoint = sizing.secondary / 2;
      b.midpoint = (sizing.primary + 1) / 2;
      return {a, b};
    }
    case SplitLayout::kLeadingColumn:
      return {
          divider(D::kPrimary, p[0], pair(1, 2), true, &SplitSizing::primary),
          divider(D::kSecondary, p[1], p[2], false, &SplitSizing::secondary)};
    case SplitLayout::kTrailingColumn:
      return {
          divider(D::kPrimary, pair(0, 1), p[2], true, &SplitSizing::primary),
          divider(D::kSecondary, p[0], p[1], false, &SplitSizing::secondary)};
    case SplitLayout::kTopRow:
      return {
          divider(D::kPrimary, p[0], pair(1, 2), false, &SplitSizing::primary),
          divider(D::kSecondary, p[1], p[2], true, &SplitSizing::secondary)};
    case SplitLayout::kBottomRow:
      return {
          divider(D::kPrimary, pair(0, 1), p[2], false, &SplitSizing::primary),
          divider(D::kSecondary, p[0], p[1], true, &SplitSizing::secondary)};
    case SplitLayout::kGrid: {
      const auto top =
          divider(D::kTop, p[0], p[1], true, &SplitSizing::secondary);
      const auto bottom =
          divider(D::kBottom, p[2], p[3], true, &SplitSizing::tertiary);
      const auto left =
          divider(D::kLeft, p[0], p[2], false, &SplitSizing::secondary);
      const auto right =
          divider(D::kRight, p[1], p[3], false, &SplitSizing::tertiary);
      if (sizing.axis == 1)
        return {top, bottom,
                divider(D::kPrimary, pair(0, 1), pair(2, 3), false,
                        &SplitSizing::primary)};
      if (sizing.axis == 2)
        return {left, right,
                divider(D::kPrimary, pair(0, 2), pair(1, 3), true,
                        &SplitSizing::primary)};
      return {top, bottom, left, right};
    }
  }
  return {};
}

struct SplitResize {
  SplitLayout layout;
  SplitDivider divider;
  SplitSizing sizing;
  double initial;
  bool snapped;
  SplitResize(SplitLayout layout, SplitDivider divider, SplitSizing sizing)
      : layout(layout),
        divider(divider),
        sizing(sizing),
        initial(sizing.*divider.fraction),
        snapped(std::abs(initial - divider.midpoint) * divider.length <= 8) {
    if (layout == SplitLayout::kGrid && !this->sizing.axis)
      this->sizing.axis = divider.horizontal ? 1 : 2;
  }
  // An accessibility range value is an absolute position. Applying drag
  // hysteresis here would swallow small steps around the midpoint.
  bool SetFraction(double value) {
    // Permit the rounding error of a fraction -> percent -> fraction trip.
    if (!std::isfinite(value) || value <= 0 || value >= 1 ||
        value < std::nextafter(std::min(divider.minimum, initial), 0.) ||
        value > std::nextafter(std::max(divider.maximum, initial), 1.))
      return false;
    sizing.*divider.fraction =
        std::clamp(value, divider.minimum, divider.maximum);
    return true;
  }
  bool Update(double translation) {
    if (!std::isfinite(translation))
      return false;
    const double proposed = initial + translation / divider.length;
    const bool before = snapped;
    snapped = divider.minimum <= divider.midpoint &&
              divider.midpoint <= divider.maximum &&
              std::abs(proposed - divider.midpoint) * divider.length <=
                  (snapped ? 12 : 8);
    sizing.*divider.fraction =
        snapped ? divider.midpoint
                : std::clamp(proposed, divider.minimum, divider.maximum);
    return snapped && !before;
  }
};

}  // namespace aven
#endif
