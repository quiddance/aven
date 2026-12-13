#ifndef AVEN_WINDOWS_CHROMIUM_LINK_HOVER_POLICY_H_
#define AVEN_WINDOWS_CHROMIUM_LINK_HOVER_POLICY_H_

#include <algorithm>
#include <cmath>

namespace aven {

// Normalized Shift/Alt/Control/Windows bits, independent of engine key masks.
inline bool HoverModifierMatches(int modifier, unsigned flags) {
  return modifier >= 0 && modifier < 4 && flags == (1u << modifier);
}
inline bool HoverCanExpand(int modifier, unsigned flags, bool shift_click) {
  return shift_click &&
         (flags == 1u ||
          ((flags & 1u) && HoverModifierMatches(modifier, flags & ~1u)));
}
inline bool HoverPressWithin(double dx, double dy, double scale) {
  return scale > 0 && std::hypot(dx, dy) <= 2 * scale;
}
// A pane laid out in whole DIPs can round past its pixel boundary by
// half a DIP. Keep rejecting stale geometry beyond that rounding error.
inline bool HoverEdgeMatches(int mapped, int visible, unsigned dpi) {
  return dpi && std::abs(static_cast<double>(mapped) - visible) <=
                    std::ceil(dpi / 192.0);
}
struct LinkHoverBounds {
  int x, y, width, height;
};
inline LinkHoverBounds LinkHoverPlacement(int x,
                                          int y,
                                          int width,
                                          int height,
                                          int pointer_x,
                                          int pointer_y,
                                          double scale) {
  const int inset = static_cast<int>(std::ceil(8 * scale));
  const int gap = static_cast<int>(std::ceil(16 * scale));
  const int card_width =
      std::min(static_cast<int>(348 * scale), width - 2 * inset);
  const int body_height =
      std::min(static_cast<int>(204 * scale), height - 6 * inset);
  const int card_height = body_height + static_cast<int>(32 * scale);
  if (scale <= 0 || card_width <= 0 || body_height <= 0 ||
      card_height > height - 2 * inset)
    return {};
  const int top = pointer_y - card_height - gap >= y + inset
                      ? pointer_y - card_height - gap
                      : pointer_y + gap;
  return {std::clamp(pointer_x - card_width / 2, x + inset,
                     x + width - inset - card_width),
          std::clamp(top, y + inset, y + height - inset - card_height),
          card_width, card_height};
}

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_LINK_HOVER_POLICY_H_
