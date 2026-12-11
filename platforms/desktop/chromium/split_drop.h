#ifndef AVEN_DESKTOP_SPLIT_DROP_H_
#define AVEN_DESKTOP_SPLIT_DROP_H_

#include <algorithm>
#include <cmath>
#include <optional>
#include <span>
#include <string>
#include <utility>
#include <vector>

#include "split_resizing.h"

namespace aven {

struct SplitDropPlan {
  std::vector<std::string> panes;
  SplitLayout layout;
  size_t slot;
  gfx::Rect frame;
  std::optional<SplitSizing> sizing = std::nullopt;
};

inline std::optional<SplitDropPlan> PreviewSplitDrop(
    const std::string& moving,
    const gfx::Point& point,
    const gfx::Rect& bounds,
    std::span<const std::string> panes,
    std::optional<SplitLayout> layout,
    std::optional<SplitSizing> sizing = std::nullopt) {
  if (moving.empty() || bounds.width() <= 0 || bounds.height() <= 0 ||
      !bounds.Contains(point) || panes.empty() || panes.size() > kSplitLimit)
    return std::nullopt;
  for (size_t index = 0; index < panes.size(); ++index) {
    if (panes[index].empty() ||
        std::find(panes.begin() + index + 1, panes.end(), panes[index]) !=
            panes.end())
      return std::nullopt;
  }
  if ((!layout && panes.size() != 1) ||
      (layout && SplitFrames(bounds, *layout).size() != panes.size()))
    return std::nullopt;
  const auto existing = std::ranges::find(panes, moving);
  const bool incoming = existing == panes.end();
  const size_t count = panes.size() + incoming;
  if (count < 2 || count > kSplitLimit || (!incoming && !layout))
    return std::nullopt;
  const int column =
      static_cast<int>(3.0 * (point.x() - bounds.x()) / bounds.width());
  const int row =
      static_cast<int>(3.0 * (point.y() - bounds.y()) / bounds.height());
  SplitLayout next = count == 4 ? SplitLayout::kGrid
                                : layout.value_or(SplitLayout::kSideBySide);
  std::optional<size_t> slot;
  if (count == 2) {
    if (row != 1) {
      next = SplitLayout::kStacked;
      slot = row == 0 ? 0 : 1;
    } else if (column != 1) {
      next = SplitLayout::kSideBySide;
      slot = column == 0 ? 0 : 1;
    }
  } else if (count == 3) {
    if (column == 1 && row != 1) {
      next = row == 0 ? SplitLayout::kTopRow : SplitLayout::kBottomRow;
      slot = row == 0 ? 0 : 2;
    } else if (row == 1 && column != 1) {
      next = column == 0 ? SplitLayout::kLeadingColumn
                         : SplitLayout::kTrailingColumn;
      slot = column == 0 ? 0 : 2;
    } else {
      next = SplitLayout::kColumns;
      slot = column;
    }
  }
  const auto next_sizing = !incoming && next == layout ? sizing : std::nullopt;
  const auto frames = ResizedSplitFrames(
      bounds, next, next_sizing.value_or(SplitSizing::Defaults(next)));
  if (frames.size() != count)
    return std::nullopt;
  const auto nearest = [](const gfx::Point& point,
                          const std::vector<gfx::Rect>& frames) {
    const auto containing = std::ranges::find_if(
        frames, [&](const auto& frame) { return frame.Contains(point); });
    if (containing != frames.end())
      return static_cast<size_t>(containing - frames.begin());
    const auto distance = [&](const auto& frame) {
      const auto center = frame.CenterPoint();
      return std::hypot(static_cast<double>(point.x()) - center.x(),
                        static_cast<double>(point.y()) - center.y());
    };
    return static_cast<size_t>(std::ranges::min_element(frames, {}, distance) -
                               frames.begin());
  };
  const size_t target = slot.value_or(nearest(point, frames));
  std::vector<std::string> order(panes.begin(), panes.end());
  if (!incoming) {
    const auto source = static_cast<size_t>(existing - panes.begin());
    if (next == *layout) {
      std::swap(order[source], order[target]);
    } else {
      order.erase(order.begin() + source);
      order.insert(order.begin() + target, moving);
    }
  } else {
    order.assign(count, moving);
    const auto old = layout
                         ? ResizedSplitFrames(
                               bounds, *layout,
                               sizing.value_or(SplitSizing::Defaults(*layout)))
                         : std::vector<gfx::Rect>{bounds};
    std::vector<size_t> free;
    for (size_t index = 0; index < count; ++index)
      if (index != target)
        free.push_back(index);
    for (size_t index = 0; index < panes.size(); ++index) {
      std::vector<gfx::Rect> choices;
      for (const auto candidate : free)
        choices.push_back(frames[candidate]);
      const auto choice = nearest(old[index].CenterPoint(), choices);
      order[free[choice]] = panes[index];
      free.erase(free.begin() + choice);
    }
  }
  return SplitDropPlan{std::move(order), next, target, frames[target],
                       next_sizing};
}

}  // namespace aven

#endif  // AVEN_DESKTOP_SPLIT_DROP_H_
