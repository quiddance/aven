#ifndef AVEN_WINDOWS_CHROMIUM_SPLIT_RESIZE_NATIVE_H_
#define AVEN_WINDOWS_CHROMIUM_SPLIT_RESIZE_NATIVE_H_

#include <algorithm>
#include <cmath>
#include <optional>

#include "aven_desktop/split_resize_bridge.h"
#include "aven_desktop/split_resizing.h"

namespace aven {

// Enclosing whole DIPs can project beyond the last physical pixel. Use the
// same rounded, half-open gap for the popup and for admission on pointer down.
inline gfx::Rect PhysicalSplitGap(const gfx::Rect& frame,
                                  unsigned dpi,
                                  int width,
                                  int height) {
  const auto edge = [dpi](int coordinate, int extent) {
    return std::clamp(std::lround(coordinate * (dpi / 96.0)), 0L,
                      static_cast<long>(std::max(0, extent)));
  };
  const int left = edge(frame.x(), width);
  const int top = edge(frame.y(), height);
  return gfx::Rect(left, top, edge(frame.right(), width) - left,
                   edge(frame.bottom(), height) - top);
}

inline std::optional<SplitSizing> AdjustSplitDivider(
    SplitLayout layout,
    const SplitDivider& divider,
    SplitSizing sizing,
    SplitResizeAdjustment action,
    double value) {
  if (!std::isfinite(value) || divider.length <= 0)
    return std::nullopt;
  SplitResize resize(layout, divider, sizing);
  if (action == SplitResizeAdjustment::kIncrement ||
      action == SplitResizeAdjustment::kDecrement) {
    resize.Update(action == SplitResizeAdjustment::kIncrement ? 20 : -20);
  } else if (action != SplitResizeAdjustment::kSetValue ||
             !resize.SetFraction(value)) {
    return std::nullopt;
  }
  resize.sizing.Normalize(layout);
  return resize.sizing;
}

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_SPLIT_RESIZE_NATIVE_H_
