#include "../appearance.h"

#include <cstdlib>
#include <iostream>

namespace {

namespace appearance = aven::desktop::appearance;

void Check(bool condition, const char* message) {
  if (!condition) {
    std::cerr << message << '\n';
    std::exit(EXIT_FAILURE);
  }
}

constexpr bool Near(double actual, double expected) {
  const auto difference = actual - expected;
  return -1e-12 < difference && difference < 1e-12;
}

bool Near(appearance::RGB actual, appearance::RGB expected) {
  return Near(actual.red, expected.red) && Near(actual.green, expected.green) &&
         Near(actual.blue, expected.blue);
}

constexpr auto clear = appearance::SpaceBackdropAlphas(0);
static_assert(Near(clear.solid_tint, 0.08) && Near(clear.gradient, 0.156));
constexpr auto standard = appearance::SpaceBackdropAlphas(0.45);
static_assert(Near(standard.solid_tint, 0.164) &&
              Near(standard.gradient, 0.3198));
constexpr auto opaque = appearance::SpaceBackdropAlphas(1);
static_assert(Near(opaque.solid_tint, 4.0 / 15.0) &&
              Near(opaque.gradient, 0.52));

}  // namespace

int main() {
  Check(Near(appearance::SpaceAccent(false, {}, 0.70, {}),
             appearance::kLightFallbackAccent) &&
            Near(appearance::SpaceAccent(true, {}, 0.70, {}),
                 appearance::kDarkFallbackAccent),
        "Unthemed pane and browser accents must share the authored fallback");
  const auto tint = appearance::ParseSpaceTint(std::string_view("#336699"));
  Check(tint &&
            Near(appearance::SpaceAccent(false, {}, 0.70, tint),
                 {0.19, 0.38, 0.57}) &&
            Near(appearance::SpaceAccent(true, 0.0, 0.70, tint),
                 {0.88, 0.264, 0.264}) &&
            Near(appearance::SpaceAccent(false, 0.0, 0.70, tint),
                 {0.57, 0.171, 0.171}),
        "Pane selection must use the browser's tint and first gradient hue, "
        "not system blue");
  Check(
      !appearance::ParseSpaceTint(std::string_view("#zz6699")) &&
          appearance::ParseSpaceTint(std::wstring_view(L"#336699")).has_value(),
      "Native and WinUI tint parsing must share validation");
  const std::array hues{0.0, 0.50, 2.0 / 3.0};
  const auto dark = appearance::SpaceGradientColors(hues, 0.70, true, false);
  const auto light = appearance::SpaceGradientColors(hues, 0.70, false, true);
  Check(Near(dark.pair[0], {0.78, 0.234, 0.234}) &&
            Near(dark.pair[1], {0.234, 0.78, 0.78}) && !dark.bottom,
        "Dark pair must use the selected saturation and keep the bottom clear");
  Check(Near(light.pair[0], {0.99, 0.4059, 0.4059}) &&
            Near(light.pair[1], {0.4059, 0.99, 0.99}) && light.bottom &&
            Near(*light.bottom, {0.4059, 0.4059, 0.99}),
        "Light palette must keep the third color separate from the pair");
  const auto dark_trio =
      appearance::SpaceGradientColors(hues, 0.70, true, true);
  Check(Near(dark_trio.pair[0], dark.pair[0]) &&
            Near(dark_trio.pair[1], dark.pair[1]) && dark_trio.bottom &&
            Near(*dark_trio.bottom, {0.234, 0.234, 0.78}),
        "Adding the bottom fade must leave the pair colors intact");
}
