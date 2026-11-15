#ifndef AVEN_WINDOWS_WINUI_BROWSER_BACKGROUND_H_
#define AVEN_WINDOWS_WINUI_BROWSER_BACKGROUND_H_

#include <algorithm>
#include <optional>
#include <string_view>

#include <winrt/Microsoft.UI.Composition.SystemBackdrops.h>

#include "../chromium/ui_bridge.h"
#include "SidebarStyle.h"

namespace aven::winui {

inline std::optional<Windows::UI::Color> ParseSpaceTint(
    std::wstring_view tint) {
  if (tint.size() != 7 || tint.front() != L'#')
    return std::nullopt;
  uint32_t rgb = 0;
  for (const auto digit : tint.substr(1)) {
    const auto lower = digit >= L'A' && digit <= L'F' ? digit + 32 : digit;
    if (lower >= L'0' && lower <= L'9')
      rgb = rgb * 16 + lower - L'0';
    else if (lower >= L'a' && lower <= L'f')
      rgb = rgb * 16 + lower - L'a' + 10;
    else
      return std::nullopt;
  }
  return Windows::UI::Color{255, static_cast<uint8_t>(rgb >> 16),
                            static_cast<uint8_t>(rgb >> 8),
                            static_cast<uint8_t>(rgb)};
}

inline Windows::UI::Color SpaceHue(double hue,
                                   double saturation,
                                   double value) {
  const auto component = [=](double offset) {
    const double sector = std::fmod(hue * 12 + offset, 12);
    return Byte(value *
                (1 - saturation * std::clamp(std::min(sector - 3, 9 - sector),
                                             0.0, 1.0)));
  };
  return {255, component(0), component(8), component(4)};
}

class BrowserBackground {
 public:
  template <class Host>
  void Install(const Host& window) {
    using Microsoft::UI::Composition::SystemBackdrops::DesktopAcrylicController;
    try {
      if (DesktopAcrylicController::IsSupported()) {
        window.SystemBackdrop(DesktopAcrylicBackdrop());
        acrylic_ = true;
      }
    } catch (const hresult_error&) {
      // Composition is optional. The browser surface can remain opaque.
    }
  }

  bool SetSpaceStyle(const SpaceStyleDisplay& style) {
    const auto tint = ParseSpaceTint(style.tint);
    const auto gradient_count = std::clamp(style.gradient_count, 0, 3);
    if (style_appearance_ == style.appearance &&
        space_opacity_ == style.effective_opacity && tint_ == tint &&
        gradient_count_ == gradient_count && hues_[0] == style.hue &&
        hues_[1] == style.second_hue && hues_[2] == style.third_hue &&
        saturation_ == style.saturation)
      return false;
    style_appearance_ = style.appearance;
    space_opacity_ = style.effective_opacity;
    tint_ = tint;
    gradient_count_ = gradient_count;
    hues_[0] = style.hue;
    hues_[1] = style.second_hue;
    hues_[2] = style.third_hue;
    saturation_ = style.saturation;
    return true;
  }

  Windows::UI::Color caption_foreground() const { return caption_foreground_; }

  void Apply(const Grid& root, const Grid& sidebar, bool native) {
    using namespace Windows::UI::ViewManagement;
    const UISettings settings;
    const bool high_contrast = AccessibilitySettings().HighContrast();
    const auto requested =
        high_contrast                                  ? ElementTheme::Default
        : style_appearance_ == SpaceAppearance::kDark  ? ElementTheme::Dark
        : style_appearance_ == SpaceAppearance::kLight ? ElementTheme::Light
                                                       : ElementTheme::Default;
    if (root.RequestedTheme() != requested)
      root.RequestedTheme(requested);
    const bool dark = root.ActualTheme() == ElementTheme::Dark;
    const auto system = settings.GetColorValue(UIColorType::Background);
    const Windows::UI::Color primary =
        high_contrast ? settings.GetColorValue(UIColorType::Foreground)
        : dark        ? Windows::UI::Color{255, 245, 247, 250}
                      : Windows::UI::Color{255, 26, 32, 43};
    caption_foreground_ = primary;
    const auto surface = high_contrast ? system
                         : dark        ? Color(appearance::kDarkBackground)
                                       : Windows::UI::Color{255, 255, 255, 255};
    const double opacity = native && acrylic_ && !high_contrast &&
                                   settings.AdvancedEffectsEnabled()
                               ? space_opacity_
                               : 1.0;
    if (!high_contrast && gradient_count_ > 1) {
      LinearGradientBrush gradient;
      gradient.StartPoint({0, 0.4f});
      gradient.EndPoint({1, 0.6f});
      for (int index = 0; index < gradient_count_; ++index) {
        GradientStop stop;
        stop.Offset(static_cast<double>(index) / (gradient_count_ - 1));
        const auto color = SpaceHue(
            hues_[index], dark ? saturation_ : saturation_ * (0.59 / 0.70),
            dark ? 0.78 : 0.99);
        stop.Color(
            Overlay(surface, opacity, color, 0.52 * (0.30 + 0.70 * opacity)));
        gradient.GradientStops().Append(stop);
      }
      root.Background(gradient);
    } else if (!high_contrast && tint_) {
      const double amount = 0.12 * (0.30 + 0.70 * opacity) /
                            appearance::kDefaultBackgroundOpacity;
      root.Background(
          SolidColorBrush(Overlay(surface, opacity, *tint_, amount)));
    } else {
      root.Background(Brush(surface, opacity));
    }
    sidebar.Background(
        high_contrast ? Brush(system)
                      : Brush(dark ? Windows::UI::Color{255, 0, 0, 0}
                                   : Windows::UI::Color{255, 255, 255, 255},
                              appearance::kSidebarBackgroundOpacity));
    style_.Apply(primary, high_contrast);
    command_surface_ = high_contrast ? system
                       : dark        ? Windows::UI::Color{255, 35, 39, 46}
                                     : Windows::UI::Color{255, 248, 249, 252};
  }

  const SidebarStyle& style() const { return style_; }
  Windows::UI::Color command_surface() const { return command_surface_; }

 private:
  static Windows::UI::Color Overlay(Windows::UI::Color background,
                                    double base_opacity,
                                    Windows::UI::Color foreground,
                                    double alpha) {
    const double base_alpha = base_opacity * (1 - alpha);
    const auto component = [=](uint8_t a, uint8_t b) {
      return static_cast<uint8_t>(
          std::lround((a * base_alpha + b * alpha) / (base_alpha + alpha)));
    };
    return {Byte(base_alpha + alpha), component(background.R, foreground.R),
            component(background.G, foreground.G),
            component(background.B, foreground.B)};
  }

  SidebarStyle style_;
  Windows::UI::Color command_surface_{};
  Windows::UI::Color caption_foreground_{};
  SpaceAppearance style_appearance_ = SpaceAppearance::kAutomatic;
  std::optional<Windows::UI::Color> tint_;
  double space_opacity_ = appearance::kDefaultBackgroundOpacity;
  double hues_[3]{};
  int gradient_count_ = 0;
  double saturation_ = 0.0;
  bool acrylic_ = false;
};

}  // namespace aven::winui

#endif
