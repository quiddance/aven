#ifndef AVEN_LINUX_PROTOTYPE_BROWSER_BACKGROUND_H_
#define AVEN_LINUX_PROTOTYPE_BROWSER_BACKGROUND_H_

#include <algorithm>
#include <array>
#include <charconv>
#include <cmath>
#include <optional>
#include <string_view>

#include "appearance.h"
#include "include/cef_color_ids.h"
#include "include/views/cef_window.h"

#include "workspace.h"

namespace aven::linux_ui {

inline cef_color_t ToColor(desktop::appearance::RGB color) {
  return CefColorSetARGB(255, std::lround(255 * color.red),
                         std::lround(255 * color.green),
                         std::lround(255 * color.blue));
}

inline cef_color_t Blend(cef_color_t base, cef_color_t overlay, double alpha) {
  const auto channel = [alpha](unsigned first, unsigned second) {
    return std::lround(first + (static_cast<double>(second) - first) * alpha);
  };
  return CefColorSetARGB(255,
                         channel(CefColorGetR(base), CefColorGetR(overlay)),
                         channel(CefColorGetG(base), CefColorGetG(overlay)),
                         channel(CefColorGetB(base), CefColorGetB(overlay)));
}

inline std::optional<cef_color_t> SolidSpaceColor(std::string_view tint) {
  unsigned hex = 0;
  if (tint.size() != 7 || tint.front() != '#')
    return std::nullopt;
  const auto end = tint.data() + tint.size();
  const auto color = std::from_chars(tint.data() + 1, end, hex, 16);
  if (color.ec != std::errc{} || color.ptr != end)
    return std::nullopt;
  return 0xff000000u | hex;
}

inline bool DarkSpace(CefRefPtr<CefWindow> window,
                      std::optional<bool> appearance) {
  return appearance.value_or(
      CefColorGetR(window->GetThemeColor(CEF_ColorPrimaryBackground)) < 128);
}

inline double WrapSpaceHue(double hue) {
  return hue - std::floor(hue);
}

inline cef_color_t SpaceHue(double hue, double saturation, double brightness) {
  const double chroma = saturation * brightness;
  const double phase = WrapSpaceHue(hue) * 6;
  const double midpoint = chroma * (1 - std::abs(std::fmod(phase, 2.0) - 1));
  const double floor = brightness - chroma;
  const std::array<desktop::appearance::RGB, 6> sectors = {
      {{chroma, midpoint, 0},
       {midpoint, chroma, 0},
       {0, chroma, midpoint},
       {0, midpoint, chroma},
       {midpoint, 0, chroma},
       {chroma, 0, midpoint}}};
  const auto color = sectors[static_cast<size_t>(phase) % sectors.size()];
  return ToColor({color.red + floor, color.green + floor, color.blue + floor});
}

inline void UpdateSpaceGradientHues(desktop::SpaceGradientStyle& gradient) {
  const double opposite = gradient.hue + 0.5;
  const double offset = gradient.count == 3 ? gradient.spread / 2 : 0;
  gradient.second_hue = WrapSpaceHue(opposite - offset);
  gradient.third_hue = WrapSpaceHue(opposite + offset);
}

inline std::array<cef_color_t, 3> SpaceGradientStops(
    const desktop::SpaceGradientStyle& gradient,
    bool dark) {
  const double saturation =
      dark ? gradient.saturation : gradient.saturation * (0.59 / 0.70);
  const double brightness = dark ? 0.78 : 0.99;
  return {SpaceHue(gradient.hue, saturation, brightness),
          SpaceHue(gradient.second_hue, saturation, brightness),
          SpaceHue(gradient.third_hue, saturation, brightness)};
}

inline cef_color_t SampleSpaceGradient(const std::array<cef_color_t, 3>& stops,
                                       bool three,
                                       double x,
                                       double y) {
  const double position = std::clamp((x + 0.20 * (y - 0.40)) / 1.04, 0.0, 1.0);
  const auto pair = Blend(stops[0], stops[1], position);
  return three ? Blend(pair, stops[2], std::max(0.0, (y - 0.28) / 0.72)) : pair;
}

// Mirrors BrowserBackground and AvenView.sidebarBackground. CEF Views does not
// expose an Ozone compositor backdrop, so use the opaque material fallback.
struct BrowserBackground {
  cef_color_t window;
  cef_color_t sidebar;
  cef_color_t address;
  cef_color_t selection;
  cef_color_t hover;
  cef_color_t foreground;
  cef_color_t secondary;
  cef_color_t command_bar;
  cef_color_t accent;

  bool operator==(const BrowserBackground&) const = default;

  static BrowserBackground From(
      CefRefPtr<CefWindow> window,
      std::optional<bool> dark_appearance = {},
      std::string_view solid_tint = {},
      double opacity = desktop::appearance::kDefaultBackgroundOpacity,
      const desktop::SpaceGradientStyle* gradient = nullptr) {
    using namespace desktop::appearance;
    const auto native = window->GetThemeColor(CEF_ColorPrimaryBackground);
    const bool native_dark = CefColorGetR(native) < 128;
    const bool dark = DarkSpace(window, dark_appearance);
    const auto text = dark == native_dark
                          ? window->GetThemeColor(CEF_ColorPrimaryForeground)
                      : dark ? 0xffe8e8e8u
                             : 0xff202124u;
    auto base = dark          ? ToColor(kDarkBackground)
                : native_dark ? 0xfff8f9fau
                              : native;
    auto accent = ToColor(dark ? kDarkFallbackAccent : kLightFallbackAccent);
    const double tint_opacity = 0.30 + 0.70 * opacity;
    if (const auto tint = SolidSpaceColor(solid_tint)) {
      base =
          Blend(base, *tint, 0.12 * tint_opacity / kDefaultBackgroundOpacity);
      const auto red = CefColorGetR(*tint);
      const auto green = CefColorGetG(*tint);
      const auto blue = CefColorGetB(*tint);
      const auto maximum = std::max({red, green, blue});
      if (maximum > 0) {
        const double scale = 255 * (dark ? 0.88 : 0.57) / maximum;
        accent = CefColorSetARGB(255, std::lround(red * scale),
                                 std::lround(green * scale),
                                 std::lround(blue * scale));
      }
    }
    if (gradient) {
      const auto stops = SpaceGradientStops(*gradient, dark);
      base = Blend(base,
                   SampleSpaceGradient(stops, gradient->count == 3, 0.18, 0.48),
                   0.18 * tint_opacity);
      accent =
          SpaceHue(gradient->hue, gradient->saturation, dark ? 0.88 : 0.57);
    }
    const auto panel = Blend(base, dark ? 0xff000000u : 0xffffffffu,
                             kSidebarBackgroundOpacity);
    return {base,
            panel,
            Blend(panel, text, kAddressBackgroundOpacity),
            Blend(panel, text, kTabRowSelectedOpacity),
            Blend(panel, text, kTabRowHoverOpacity),
            text,
            Blend(panel, text, 0.72),
            dark == native_dark ? native : base,
            accent};
  }
};

}  // namespace aven::linux_ui

#endif  // AVEN_LINUX_PROTOTYPE_BROWSER_BACKGROUND_H_
