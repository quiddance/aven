#ifndef AVEN_WINDOWS_WINUI_BROWSER_BACKGROUND_H_
#define AVEN_WINDOWS_WINUI_BROWSER_BACKGROUND_H_

#include <algorithm>
#include <array>
#include <optional>
#include <string_view>

#include <winrt/Microsoft.UI.Composition.SystemBackdrops.h>
#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>

#include "../chromium/ui_bridge.h"
#include "SidebarStyle.h"

namespace aven::winui {

inline std::optional<Windows::UI::Color> ParseSpaceTint(
    std::wstring_view tint) {
  const auto color = appearance::ParseSpaceTint(tint);
  return color ? std::optional(Color(*color)) : std::nullopt;
}

inline Windows::UI::Color SpaceHue(double hue,
                                   double saturation,
                                   double value) {
  const auto component = [=](double offset) {
    const double sector = std::fmod(hue * 6 + offset, 6);
    return Byte(
        value *
        (1 - saturation * std::clamp(std::min(sector, 4 - sector), 0.0, 1.0)));
  };
  return {255, component(5), component(3), component(1)};
}

// The bridge's strings are borrowed. Keep just the paint values, separately
// from the committed theme so a cancelled gesture never writes Space state.
class SpacePalette {
 public:
  struct Values {
    SpaceAppearance mode = SpaceAppearance::kAutomatic;
    double opacity = appearance::kDefaultBackgroundOpacity;
    double grain = 0;
    std::optional<Windows::UI::Color> tint;
    int gradient_count = 0;
    std::array<double, 3> hues{};
    double saturation = 0;

    bool operator==(const Values&) const = default;
  };

  const Values& Current() const { return preview_ ? *preview_ : saved_; }

  bool Set(const SpaceStyleDisplay& style) {
    const Values previous = Current();
    saved_ = Read(style);
    return Current() != previous;
  }

  bool Preview(const SpaceStyleDisplay* style) {
    const Values previous = Current();
    if (style)
      preview_ = Read(*style);
    else
      preview_.reset();
    return Current() != previous;
  }

 private:
  static Values Read(const SpaceStyleDisplay& style) {
    return {style.appearance,
            style.effective_opacity,
            std::clamp(style.effective_grain, 0.0, 1.0),
            ParseSpaceTint(style.tint ? style.tint : L""),
            std::clamp(style.gradient_count, 0, 3),
            {style.hue, style.second_hue, style.third_hue},
            style.saturation};
  }

  Values saved_;
  std::optional<Values> preview_;
};

class BrowserBackground {
 public:
  void Attach(const Grid& root) {
    // Painting must not make the empty page area an Island input target.
    base_.IsHitTestVisible(false);
    Automation::AutomationProperties::SetAccessibilityView(
        base_, Automation::Peers::AccessibilityView::Raw);
    root.Background(nullptr);
    // Keep texture behind controls and the page. Resize in small buckets so
    // dragging the window edge doesn't allocate a new bitmap every frame.
    grain_.Stretch(Stretch::Fill);
    grain_.IsHitTestVisible(false);
    grain_.Visibility(Visibility::Collapsed);
    base_.Child(grain_);
    grain_resize_ = base_.SizeChanged(
        auto_revoke, [this](auto&&, auto&&) { UpdateGrain(); });
    root.Children().Append(base_);
    bottom_.IsHitTestVisible(false);
    bottom_.Visibility(Visibility::Collapsed);
    Automation::AutomationProperties::SetAccessibilityView(
        bottom_, Automation::Peers::AccessibilityView::Raw);
    root.Children().Append(bottom_);
  }

  Grid Detach(const Grid& root) {
    detached_ = Grid();
    detached_.RequestedTheme(root.RequestedTheme());
    detached_.IsHitTestVisible(false);
    for (const auto& element : {base_, bottom_}) {
      uint32_t index = 0;
      if (!root.Children().IndexOf(element, index))
        throw_hresult(E_UNEXPECTED);
      root.Children().RemoveAt(index);
      detached_.Children().Append(element);
    }
    return detached_;
  }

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
    return palette_.Set(style);
  }

  bool PreviewSwipeTheme(const SpaceStyleDisplay* style) {
    return palette_.Preview(style);
  }

  Windows::UI::Color caption_foreground() const { return caption_foreground_; }

  void Apply(const Grid& root, const Grid& sidebar, bool native) {
    using namespace Windows::UI::ViewManagement;
    const auto palette = palette_.Current();
    const UISettings settings;
    const bool high_contrast = AccessibilitySettings().HighContrast();
    const auto requested =
        high_contrast                             ? ElementTheme::Default
        : palette.mode == SpaceAppearance::kDark  ? ElementTheme::Dark
        : palette.mode == SpaceAppearance::kLight ? ElementTheme::Light
                                                  : ElementTheme::Default;
    if (root.RequestedTheme() != requested)
      root.RequestedTheme(requested);
    if (detached_ && detached_.RequestedTheme() != requested)
      detached_.RequestedTheme(requested);
    const bool dark = root.ActualTheme() == ElementTheme::Dark;
    const auto system = settings.GetColorValue(UIColorType::Background);
    const Windows::UI::Color primary =
        high_contrast ? settings.GetColorValue(UIColorType::Foreground)
        : dark        ? Windows::UI::Color{255, 245, 247, 250}
                      : Windows::UI::Color{255, 26, 32, 43};
    caption_foreground_ = primary;
    surface_ = high_contrast ? system
               : dark        ? Color(appearance::kDarkBackground)
                             : Windows::UI::Color{255, 255, 255, 255};
    const auto surface = surface_;
    const double opacity = native && acrylic_ && !high_contrast &&
                                   settings.AdvancedEffectsEnabled()
                               ? palette.opacity
                               : 1.0;
    grain_.Visibility(!high_contrast && settings.AdvancedEffectsEnabled() &&
                              palette.grain > 0
                          ? Visibility::Visible
                          : Visibility::Collapsed);
    grain_.Opacity(palette.grain * 0.18);
    UpdateGrain();
    const auto alphas = appearance::SpaceBackdropAlphas(opacity);
    LinearGradientBrush bottom_fade{nullptr};
    if (!high_contrast && palette.gradient_count > 1) {
      const auto colors = appearance::SpaceGradientColors(
          palette.hues, palette.saturation, dark, palette.gradient_count == 3);
      base_.Background(TwoColorGradient(
          {0, static_cast<float>(appearance::kSpaceGradientStartY)},
          {1, static_cast<float>(appearance::kSpaceGradientEndY)},
          Overlay(surface, opacity, Color(colors.pair[0]), alphas.gradient),
          Overlay(surface, opacity, Color(colors.pair[1]), alphas.gradient)));
      if (colors.bottom) {
        auto color = Color(*colors.bottom);
        color.A = Byte(alphas.gradient);
        auto clear = color;
        clear.A = 0;
        bottom_fade = TwoColorGradient(
            {0.5f, 1},
            {0.5f,
             static_cast<float>(appearance::kSpaceGradientBottomFadeEndY)},
            color, clear);
      }
    } else if (!high_contrast && palette.tint) {
      base_.Background(SolidColorBrush(
          Overlay(surface, opacity, *palette.tint, alphas.solid_tint)));
    } else {
      base_.Background(Brush(surface, opacity));
    }
    bottom_.Background(bottom_fade);
    bottom_.Visibility(bottom_fade ? Visibility::Visible
                                   : Visibility::Collapsed);
    sidebar.Background(style_.clear());
    const auto tint =
        palette.tint ? std::optional(appearance::RGB{palette.tint->R / 255.0,
                                                     palette.tint->G / 255.0,
                                                     palette.tint->B / 255.0})
                     : std::nullopt;
    const auto accent = appearance::SpaceAccent(
        dark,
        palette.gradient_count > 1 ? std::optional(palette.hues[0])
                                   : std::nullopt,
        palette.saturation, tint);
    style_.Apply(primary, high_contrast, Color(accent));
    command_surface_ = high_contrast ? system
                       : dark        ? Windows::UI::Color{255, 35, 39, 46}
                                     : Windows::UI::Color{255, 248, 249, 252};
  }

  const SidebarStyle& style() const { return style_; }
  Windows::UI::Color command_surface() const { return command_surface_; }
  Windows::UI::Color surface() const { return surface_; }

 private:
  static LinearGradientBrush TwoColorGradient(Windows::Foundation::Point start,
                                              Windows::Foundation::Point end,
                                              Windows::UI::Color first,
                                              Windows::UI::Color last) {
    LinearGradientBrush gradient;
    gradient.StartPoint(start);
    gradient.EndPoint(end);
    GradientStop start_stop;
    start_stop.Offset(0);
    start_stop.Color(first);
    gradient.GradientStops().Append(start_stop);
    GradientStop end_stop;
    end_stop.Offset(1);
    end_stop.Color(last);
    gradient.GradientStops().Append(end_stop);
    return gradient;
  }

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

  void UpdateGrain() {
    if (grain_.Visibility() != Visibility::Visible ||
        base_.ActualWidth() <= 0 || base_.ActualHeight() <= 0)
      return;
    const auto extent = [](double size) {
      return static_cast<int>(std::min(32.0, std::ceil(size / 128))) * 128;
    };
    const int w = extent(base_.ActualWidth()), h = extent(base_.ActualHeight());
    if (w == grain_width_ && h == grain_height_)
      return;
    Imaging::WriteableBitmap pixels(w, h);
    auto* dst = pixels.PixelBuffer().data();
    for (int y = 0; y < h; ++y) {
      uint32_t seed = static_cast<uint32_t>(y + 1) * 2654435761u;
      for (int x = 0; x < w; ++x) {
        seed ^= seed << 13;
        seed ^= seed >> 17;
        seed ^= seed << 5;
        const auto value = static_cast<uint8_t>(seed >> 24);
        *dst++ = value;
        *dst++ = value;
        *dst++ = value;
        *dst++ = 255;
      }
    }
    grain_.Source(pixels);
    grain_width_ = w;
    grain_height_ = h;
  }

  Controls::Image grain_;
  FrameworkElement::SizeChanged_revoker grain_resize_;
  int grain_width_ = 0, grain_height_ = 0;
  SpacePalette palette_;
  Grid detached_{nullptr};
  Border base_, bottom_;
  SidebarStyle style_;
  Windows::UI::Color command_surface_{}, surface_{};
  Windows::UI::Color caption_foreground_{};
  bool acrylic_ = false;
};

}  // namespace aven::winui

#endif
