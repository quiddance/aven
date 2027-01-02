#include <cassert>
#include "../raster_icon.h"
#include "../icon_text.h"
int main() {
  using namespace aven::icons;
  for (const auto& icon : kIcons) {
    const auto pixels = Raster(*icon.normal, 32, 21, 70, 100);
    assert(pixels.size() == 32 * 32 * 4);
    bool painted = false;
    for (size_t i = 3; i < pixels.size(); i += 4)
      painted |= pixels[i] != 0;
    assert(painted);
  }
  const auto* armour = Find("aven.armour");
  assert(armour && armour == Find("aven.armour", true));
  assert(armour != Find("lock.shield"));
  assert(Find("shield.lefthalf.filled") == Find("lock.shield"));
  const auto mark = Raster(*armour, 32, 0, 0, 0);
  assert(mark[(6 * 32 + 16) * 4 + 3] == 0);
  assert(mark[(11 * 32 + 16) * 4 + 3] == 255);
  assert(mark[(21 * 32 + 16) * 4 + 3] == 0);
  const auto outline = Raster(*Find("circle"), 32, 0, 0, 0);
  const auto filled = Raster(*Find("circle.fill"), 32, 0, 0, 0);
  assert(outline[(16 * 32 + 16) * 4 + 3] == 0);
  assert(filled[(16 * 32 + 16) * 4 + 3] == 255);
  assert(Raster(*Find("circle"), 0, 0, 0, 0).empty());
  assert(ForControlText(u"←").icon == "arrow.left");
  assert(ForControlText(u"My tab").icon.empty());
}
