// Aven-authored RGBA samples; no website artwork or proprietary research.
#include "../WinUI/EssentialPalette.h"

#include <cassert>

using namespace aven::winui::essential;

int main() {
  std::array<uint8_t, 32 * 32 * 4> pixels{};
  const auto paint = [&](size_t begin, size_t end, RGB color, uint8_t alpha) {
    for (size_t i = begin; i < end; ++i) {
      pixels[i * 4] = static_cast<uint8_t>(color.r * 255);
      pixels[i * 4 + 1] = static_cast<uint8_t>(color.g * 255);
      pixels[i * 4 + 2] = static_cast<uint8_t>(color.b * 255);
      pixels[i * 4 + 3] = alpha;
    }
  };
  assert(Sample(pixels).empty());
  assert(Sample(std::span(pixels).first(5)).empty());
  paint(0, 1024, {1, 1, 1}, 255);
  assert(Sample(pixels).empty());
  paint(0, 1024, {.1, .1, .1}, 255);
  assert(Sample(pixels).empty());
  paint(0, 1024, {1, 0, 0}, 20);
  assert(Sample(pixels).empty());
  paint(0, 256, {1, 0, 0}, 255);
  paint(256, 1024, {1, 1, 1}, 255);
  auto colors = Sample(pixels);
  assert(colors.size() == 1 && colors[0].r == 1 && colors[0].g == 0);
  paint(256, 512, {0, 1, 0}, 255);
  paint(512, 768, {0, 0, 1}, 255);
  paint(768, 1024, {1, 1, 0}, 255);
  colors = Sample(pixels);
  assert(colors.size() == 4);
  // Hue order is stable; neutral backplates and transparent pixels cannot win.
  assert(colors[0].r == 1 && colors[0].g == 0);
  assert(colors[1].r == 1 && colors[1].g == 1);
  for (bool dark : {false, true}) {
    for (RGB background :
         {RGB{0, 0, 0}, RGB{.12, .14, .16}, RGB{.4, .35, .25}, RGB{1, 1, 1}}) {
      const RGB foreground = dark ? RGB{1, 1, 1} : RGB{0, 0, 0};
      for (auto c : colors) {
        const auto accent = Adapt(c, dark);
        const auto fill =
            Mix(Mix(background, foreground, .20), accent, dark ? .20 : .12);
        const auto outline = Outline(accent, fill);
        assert(Contrast(outline, fill) >= 3);
      }
    }
  }
}
