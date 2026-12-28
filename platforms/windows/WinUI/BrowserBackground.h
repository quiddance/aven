#ifndef AVEN_WINDOWS_WINUI_BROWSER_BACKGROUND_H_
#define AVEN_WINDOWS_WINUI_BROWSER_BACKGROUND_H_

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <memory>
#include <optional>
#include <string_view>

#include <winrt/Microsoft.UI.Composition.SystemBackdrops.h>
#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>
#include <winrt/Windows.Storage.Streams.h>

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

inline Imaging::WriteableBitmap SpaceThemeWheel() {
  constexpr double kTurn = 6.283185307179586;
  // Rasterize the two rings once. Only the handles and preview brushes
  // move while dragging, with the same polar coordinates as SpaceGradient.
  constexpr int size = 648;
  Imaging::WriteableBitmap bitmap(size, size);
  auto* out = bitmap.PixelBuffer().data();
  for (int j = 0; j < size; ++j) {
    for (int i = 0; i < size; ++i) {
      const double x = (i + .5) / 2 - 162, y = (j + .5) / 2 - 162;
      const double radius = std::hypot(x, y);
      const double angle = std::atan2(y, x) / kTurn + .25;
      const double hue = angle - std::floor(angle);
      const bool inner = radius < 100;
      const double distance =
          std::abs(radius - (inner ? 143.0 * 25 / 59 : 143.0));
      const double alpha = inner ? (std::fmod(hue * 54, 1.0) < .31 ? .24 : 0) *
                                       std::clamp(.75 - distance, 0., 1.)
                                 : .78 * std::clamp(1.35 - distance, 0., 1.);
      const auto rgb = SpaceHue(hue, inner ? 0 : .8, inner ? .58 : .94);
      *out++ = static_cast<uint8_t>(rgb.B * alpha);
      *out++ = static_cast<uint8_t>(rgb.G * alpha);
      *out++ = static_cast<uint8_t>(rgb.R * alpha);
      *out++ = Byte(alpha);
    }
  }
  return bitmap;
}

// Blend the resolved paint, never the hue angles or the web page.
// A solid uses the same color at both ends of the diagonal.
struct BackdropFrame {
  using Color = Windows::UI::Color;
  Color first{}, last{}, bottom{};
  double grain = 0;
  bool operator==(const BackdropFrame&) const = default;

  static Color Mix(Color from, Color to, double t) {
    // A disappearing stop fades in its own color, not through black.
    if (!from.A)
      from = {0, to.R, to.G, to.B};
    if (!to.A)
      to = {0, from.R, from.G, from.B};
    const auto channel = [t](uint8_t a, uint8_t b) {
      return static_cast<uint8_t>(std::lround(a + (b - a) * t));
    };
    return {channel(from.A, to.A), channel(from.R, to.R), channel(from.G, to.G),
            channel(from.B, to.B)};
  }
};

struct BackdropTransition {
  using Clock = std::chrono::steady_clock;
  BackdropFrame from{}, current{}, target{};
  std::optional<Clock::time_point> start;
  bool running = false;

  void Set(BackdropFrame next, bool animate) {
    if (animate && running && next == target)
      return;
    from = current;
    target = next;
    start.reset();
    running = animate && current != target;
    if (!running)
      current = target;
  }

  void Advance(Clock::time_point now) {
    if (!running)
      return;
    if (!start)
      start = now;
    const double time =
        std::chrono::duration<double>(now - *start).count() / 0.24;
    if (time >= 1) {
      Set(target, false);
      return;
    }
    if (time <= 0)
      return;
    // Invert the time component of Aven's Space transition curve.
    const auto cubic = [](double t, double a, double b) {
      const double u = 1 - t;
      return 3 * t * u * (a * u + b * t) + t * t * t;
    };
    double lo = 0, hi = 1;
    for (int i = 0; i < 16; ++i) {
      const double mid = (lo + hi) / 2;
      if (cubic(mid, .32, 0) < time)
        lo = mid;
      else
        hi = mid;
    }
    const double t = cubic((lo + hi) / 2, .72, 1);
    current = {BackdropFrame::Mix(from.first, target.first, t),
               BackdropFrame::Mix(from.last, target.last, t),
               BackdropFrame::Mix(from.bottom, target.bottom, t),
               from.grain + (target.grain - from.grain) * t};
  }
};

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
  ~BrowserBackground() {
    lifetime_.reset();
    rendering_.revoke();
    grain_resize_.revoke();
  }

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
    Automation::AutomationProperties::SetAccessibilityView(
        grain_, Automation::Peers::AccessibilityView::Raw);
    base_.Background(diagonal_.brush);
    bottom_.Background(fade_.brush);
    base_.Child(grain_);
    grain_resize_ = base_.SizeChanged(
        auto_revoke,
        [this, life = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!life.expired())
            UpdateGrain();
        });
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

  bool SetSpaceStyle(const SpaceStyleDisplay& style, bool animate = false) {
    const bool changed = palette_.Set(style);
    animate_ = animate && has_style_;
    has_style_ = true;
    return changed || (!animate_ && blend_.running);
  }

  bool PreviewSwipeTheme(const SpaceStyleDisplay* style) {
    animate_ = false;
    return palette_.Preview(style) || blend_.running;
  }

  void SettleMotion() {
    if (blend_.running)
      SetBackdrop(blend_.target, false);
  }

  // A scoped sample behind the editor controls or an inactive Space card.
  // Its base can reveal the local surface, never the desktop or a web page.
  void PreviewSample(const SpaceStyleDisplay& style) {
    using namespace Windows::UI::ViewManagement;
    const UISettings settings;
    const bool contrast = AccessibilitySettings().HighContrast();
    const auto system = settings.GetColorValue(UIColorType::Background);
    const bool dark = style.appearance == SpaceAppearance::kAutomatic
                          ? system.R < 128
                          : style.appearance == SpaceAppearance::kDark;
    const bool effects = !contrast && settings.AdvancedEffectsEnabled();
    surface_ = contrast ? system
               : dark   ? Color(appearance::kDarkBackground)
                        : Windows::UI::Color{255, 255, 255, 255};
    palette_.Set(style);
    SetBackdrop(Resolve(palette_.Current(), dark, effects, effects, contrast),
                false);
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
    const bool effects = !high_contrast && settings.AdvancedEffectsEnabled();
    const bool translucent = native && acrylic_ && effects;
    const bool animate = animate_ && painted_ && root.IsLoaded() &&
                         !high_contrast && !was_high_contrast_ &&
                         settings.AnimationsEnabled() &&
                         effects == had_effects_;
    // Retarget from the displayed frame, even across an appearance change.
    was_high_contrast_ = high_contrast;
    had_effects_ = effects;
    painted_ = true;
    SetBackdrop(Resolve(palette, dark, effects, translucent, high_contrast),
                animate);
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
  BackdropFrame Resolve(const SpacePalette::Values& palette,
                        bool dark,
                        bool effects,
                        bool translucent,
                        bool high_contrast) const {
    const double opacity = translucent ? palette.opacity : 1.0;
    const auto alphas = appearance::SpaceBackdropAlphas(opacity);
    BackdropFrame frame;
    frame.grain = effects ? palette.grain * .18 : 0;
    if (!high_contrast && palette.gradient_count > 1) {
      const auto colors = appearance::SpaceGradientColors(
          palette.hues, palette.saturation, dark, palette.gradient_count == 3);
      frame.first =
          Overlay(surface_, opacity, Color(colors.pair[0]), alphas.gradient);
      frame.last =
          Overlay(surface_, opacity, Color(colors.pair[1]), alphas.gradient);
      if (colors.bottom) {
        frame.bottom = Color(*colors.bottom);
        frame.bottom.A = Byte(alphas.gradient);
      }
    } else {
      auto color = surface_;
      color.A = Byte(opacity);
      if (!high_contrast && palette.tint)
        color = Overlay(surface_, opacity, *palette.tint, alphas.solid_tint);
      frame.first = frame.last = color;
    }
    return frame;
  }

  // Retain both brushes. Frame callbacks update only their colors and
  // the cached noise image's opacity, without relaying out the browser.
  struct Gradient {
    LinearGradientBrush brush;
    GradientStop first, last;

    Gradient(Windows::Foundation::Point a, Windows::Foundation::Point b) {
      brush.StartPoint(a);
      brush.EndPoint(b);
      first.Offset(0);
      last.Offset(1);
      brush.GradientStops().Append(first);
      brush.GradientStops().Append(last);
    }
  };

  void Paint() {
    const auto& frame = blend_.current;
    diagonal_.first.Color(frame.first);
    diagonal_.last.Color(frame.last);
    auto clear = frame.bottom;
    clear.A = 0;
    fade_.first.Color(frame.bottom);
    fade_.last.Color(clear);
    bottom_.Visibility(frame.bottom.A ? Visibility::Visible
                                      : Visibility::Collapsed);
    grain_.Opacity(frame.grain);
    if (frame.grain > 0 && grain_.Visibility() != Visibility::Visible) {
      grain_.Visibility(Visibility::Visible);
      UpdateGrain();
    } else if (!frame.grain) {
      grain_.Visibility(Visibility::Collapsed);
    }
  }

  void SetBackdrop(BackdropFrame next, bool animate) {
    if (animate && blend_.running && blend_.target == next)
      return;
    rendering_.revoke();
    blend_.Set(next, animate);
    Paint();
    if (!blend_.running)
      return;
    try {
      rendering_ = CompositionTarget::Rendering(
          auto_revoke,
          [this, life = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
            if (life.expired() || !blend_.running)
              return;
            blend_.Advance(BackdropTransition::Clock::now());
            Paint();
            if (!blend_.running)
              rendering_.revoke();
          });
    } catch (const hresult_error&) {
      blend_.Set(next, false);
      Paint();
    }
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
    try {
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
    } catch (const hresult_error&) {
      // A texture allocation failure never takes down the opaque fallback.
      grain_.Source(nullptr);
      grain_width_ = grain_height_ = 0;
    }
  }

  Controls::Image grain_;
  FrameworkElement::SizeChanged_revoker grain_resize_;
  int grain_width_ = 0, grain_height_ = 0;
  SpacePalette palette_;
  BackdropTransition blend_;
  Gradient diagonal_{{0, static_cast<float>(appearance::kSpaceGradientStartY)},
                     {1, static_cast<float>(appearance::kSpaceGradientEndY)}};
  Gradient fade_{
      {.5f, 1},
      {.5f, static_cast<float>(appearance::kSpaceGradientBottomFadeEndY)}};
  bool animate_ = false, has_style_ = false, painted_ = false;
  bool was_high_contrast_ = false, had_effects_ = false;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  CompositionTarget::Rendering_revoker rendering_;
  Grid detached_{nullptr};
  Border base_, bottom_;
  SidebarStyle style_;
  Windows::UI::Color command_surface_{}, surface_{};
  Windows::UI::Color caption_foreground_{};
  bool acrylic_ = false;
};

}  // namespace aven::winui

#endif
