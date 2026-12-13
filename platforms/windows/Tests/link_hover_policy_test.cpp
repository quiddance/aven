#include "../chromium/link_hover_policy.h"

#include <cassert>

int main() {
  using namespace aven;
  for (int modifier = 0; modifier < 5; ++modifier) {
    for (unsigned flags = 0; flags < 16; ++flags) {
      const bool exact = modifier < 4 && flags == (1u << modifier);
      assert(HoverModifierMatches(modifier, flags) == exact);
      assert(!HoverCanExpand(modifier, flags, false));
    }
  }
  assert(!HoverModifierMatches(-1, 1));
  assert(!HoverModifierMatches(5, 1));
  assert(HoverCanExpand(0, 1, true));
  assert(HoverCanExpand(1, 3, true));
  assert(HoverCanExpand(2, 5, true));
  assert(HoverCanExpand(3, 9, true));
  assert(HoverCanExpand(4, 1, true));
  assert(!HoverCanExpand(1, 2, true));
  assert(!HoverCanExpand(1, 7, true));
  // A 601-pixel viewport at 200% can report 301 DIPs (602 pixels).
  assert(HoverEdgeMatches(602, 601, 192));
  assert(HoverEdgeMatches(601, 601, 96));
  assert(HoverEdgeMatches(-1, 0, 144));
  assert(!HoverEdgeMatches(603, 601, 192));
  assert(!HoverEdgeMatches(601, 601, 0));
  assert(HoverPressWithin(2, 0, 1));
  assert(HoverPressWithin(0, 4, 2));
  assert(!HoverPressWithin(2.001, 0, 1));
  assert(!HoverPressWithin(3, 3, 2));
  assert(!HoverPressWithin(0, 0, 0));
  for (const double scale : {1.0, 1.25, 1.5, 2.0}) {
    const int x = -1440, y = -900;
    const int width = static_cast<int>(900 * scale);
    const int height = static_cast<int>(600 * scale);
    for (const int px : {x, x + width / 2, x + width}) {
      for (const int py : {y, y + height / 2, y + height}) {
        const auto card =
            LinkHoverPlacement(x, y, width, height, px, py, scale);
        const int inset = static_cast<int>(std::ceil(8 * scale));
        assert(card.width > 0 && card.height > 0);
        assert(card.x >= x + inset && card.y >= y + inset);
        assert(card.x + card.width <= x + width - inset);
        assert(card.y + card.height <= y + height - inset);
      }
    }
  }
  const auto above = LinkHoverPlacement(0, 0, 800, 600, 400, 500, 1);
  assert(above.width == 348 && above.height == 236);
  assert(above.y + above.height == 484);
  const auto below = LinkHoverPlacement(0, 0, 800, 600, 400, 10, 1);
  assert(below.y == 26);
  const auto minimum = LinkHoverPlacement(0, 0, 560, 520, 8, 8, 1);
  assert(minimum.x == 8 && minimum.width == 348);
  assert(LinkHoverPlacement(0, 0, 10, 10, 5, 5, 1).width == 0);
  assert(LinkHoverPlacement(0, 0, 100, 100, 5, 5, 0).width == 0);
}
