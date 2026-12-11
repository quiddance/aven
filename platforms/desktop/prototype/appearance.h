#ifndef AVEN_DESKTOP_PROTOTYPE_APPEARANCE_H_
#define AVEN_DESKTOP_PROTOTYPE_APPEARANCE_H_

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <string_view>

namespace aven::desktop::appearance {

// AvenWindow, AvenView, and PageHost.
inline constexpr int kInitialWindowWidth = 1240;
inline constexpr int kInitialWindowHeight = 820;
inline constexpr int kMinimumWindowWidth = 560;
inline constexpr int kMinimumWindowHeight = 520;
inline constexpr int kSidebarWidth = 320;
inline constexpr int kSidebarMinWidth = 256;
inline constexpr int kSidebarMaxWidth = 480;
inline constexpr int kSidebarDividerWidth = 6;
inline constexpr int kSidebarHeaderHeight = 44;
inline constexpr int kSidebarHeaderTopInset = 4;
inline constexpr int kSidebarHeaderButtonSize = 28;
inline constexpr int kSidebarFooterReservedHeight = 52;
inline constexpr int kPageCornerRadius = 10;
inline constexpr double kSidebarBackgroundOpacity = 0.35;

// AddressBar, TabSidebar, and SidebarStyle.
inline constexpr int kAddressHeight = 36;
inline constexpr int kAddressCornerRadius = 12;
inline constexpr double kAddressBackgroundOpacity = 0.09;
inline constexpr int kTabRowHeight = 37;
inline constexpr int kTabRowCornerRadius = 11;
inline constexpr double kTabRowSelectedOpacity = 0.16;
inline constexpr double kTabRowHoverOpacity = 0.10;
inline constexpr int kSidebarButtonCornerRadius = 8;
inline constexpr double kSidebarButtonHoverOpacity = 0.08;
inline constexpr double kSidebarButtonPressedOpacity = 0.14;

// BrowserBackground and Workspace. Light surfaces use a native theme color.
struct RGB {
  double red;
  double green;
  double blue;
};

inline constexpr RGB kDarkBackground{0.025, 0.045, 0.065};
inline constexpr RGB kPrivateBackground{0.018, 0.024, 0.033};
inline constexpr RGB kDarkFallbackAccent{140.0 / 255, 167.0 / 255, 193.0 / 255};
inline constexpr RGB kLightFallbackAccent{82.0 / 255, 110.0 / 255, 137.0 / 255};
// Shared by BrowserBackground and native pane selection. Tint is an exact host
// color; gradients use the first authored hue, matching the browser accent.
template <typename Char>
inline std::optional<RGB> ParseSpaceTint(std::basic_string_view<Char> tint) {
  if (tint.size() != 7 || tint.front() != '#')
    return std::nullopt;
  uint32_t rgb = 0;
  for (const auto digit : tint.substr(1)) {
    const auto lower = digit >= 'A' && digit <= 'F' ? digit + 32 : digit;
    if (lower >= '0' && lower <= '9')
      rgb = rgb * 16 + lower - '0';
    else if (lower >= 'a' && lower <= 'f')
      rgb = rgb * 16 + lower - 'a' + 10;
    else
      return std::nullopt;
  }
  return RGB{double((rgb >> 16) & 255) / 255, double((rgb >> 8) & 255) / 255,
             double(rgb & 255) / 255};
}
inline RGB SpaceAccent(bool dark,
                       std::optional<double> hue,
                       double saturation,
                       std::optional<RGB> tint) {
  const double brightness = dark ? 0.88 : 0.57;
  if (hue) {
    const auto component = [&](double offset) {
      const double sector = std::fmod(*hue * 6 + offset, 6);
      return brightness *
             (1 -
              saturation * std::clamp(std::min(sector, 4 - sector), 0.0, 1.0));
    };
    return {component(5), component(3), component(1)};
  }
  if (tint) {
    const double maximum = std::max({tint->red, tint->green, tint->blue});
    const auto component = [&](double channel) {
      return maximum ? brightness * channel / maximum : brightness;
    };
    return {component(tint->red), component(tint->green),
            component(tint->blue)};
  }
  return dark ? kDarkFallbackAccent : kLightFallbackAccent;
}

inline constexpr double kDefaultBackgroundOpacity = 0.45;

// BrowserBackground's gradient geometry in top-down window coordinates.
inline constexpr double kSpaceGradientStartY = 0.40;
inline constexpr double kSpaceGradientEndY = 0.60;
inline constexpr double kSpaceGradientBottomFadeEndY = 0.28;

struct BackdropAlphas {
  double solid_tint;
  double gradient;
};

// The native client resolves the base opacity for its material capability.
inline constexpr BackdropAlphas SpaceBackdropAlphas(double rendered_opacity) {
  const double strength = 0.30 + 0.70 * rendered_opacity;
  return {0.12 * strength / kDefaultBackgroundOpacity, 0.52 * strength};
}

struct BackdropGradientColors {
  std::array<RGB, 2> pair;
  std::optional<RGB> bottom;
};

// Swift supplies normalized hues and saturation. The third color paints a
// separate bottom fade over the diagonal pair.
inline BackdropGradientColors SpaceGradientColors(
    const std::array<double, 3>& hues,
    double saturation,
    bool dark,
    bool third) {
  const double stop_saturation = dark ? saturation : saturation * (0.59 / 0.70);
  const double brightness = dark ? 0.78 : 0.99;
  const auto color = [stop_saturation, brightness](double hue) {
    const auto channel = [=](double offset) {
      const double sector = std::fmod(hue * 12 + offset, 12);
      const double weight =
          std::clamp(std::min(sector - 3, 9 - sector), 0.0, 1.0);
      return brightness * (1 - stop_saturation * weight);
    };
    return RGB{channel(0), channel(8), channel(4)};
  };
  return {{color(hues[0]), color(hues[1])},
          third ? std::optional{color(hues[2])} : std::nullopt};
}

// CommandBar and AvenView.commandBarOverlay.
inline constexpr int kCommandBarInputHeight = 66;
inline constexpr int kCommandBarRowHeight = 43;
inline constexpr int kCommandBarRowSpacing = 3;
inline constexpr int kCommandBarResultsPadding = 8;
inline constexpr int kCommandBarCornerRadius = 16;
inline constexpr double kCommandBarScrimOpacity = 0.12;
inline constexpr int kCommandBarOpenMilliseconds = 150;
inline constexpr int kCommandBarCloseMilliseconds = 90;

inline constexpr double CommandBarWidth(double window_width) {
  return std::min(std::max(0.0, window_width - 32),
                  std::max(600.0, std::min(740.0, window_width * 0.64)));
}

inline constexpr double CommandBarTopInset(double window_height) {
  return std::max(32.0, window_height * 0.24);
}

inline constexpr double CommandBarResultsHeight(double window_height,
                                                size_t row_count) {
  const double rows = static_cast<double>(std::max(size_t{1}, row_count));
  const double height = rows * kCommandBarRowHeight +
                        (rows - 1) * kCommandBarRowSpacing +
                        2 * kCommandBarResultsPadding;
  return std::min({height, 384.0, std::max(0.0, window_height * 0.54)});
}

}  // namespace aven::desktop::appearance

#endif  // AVEN_DESKTOP_PROTOTYPE_APPEARANCE_H_
