#ifndef AVEN_WINDOWS_WINUI_SIDEBAR_STYLE_H_
#define AVEN_WINDOWS_WINUI_SIDEBAR_STYLE_H_

#include <cmath>
#include <cstdint>

#include <winrt/Microsoft.UI.Xaml.Automation.h>
#include <winrt/Microsoft.UI.Xaml.Controls.h>
#include <winrt/Microsoft.UI.Xaml.Media.h>
#include <winrt/Windows.UI.ViewManagement.h>

#include "../../desktop/prototype/appearance.h"

namespace aven::winui {

using namespace winrt;
using namespace Microsoft::UI::Xaml;
using namespace Microsoft::UI::Xaml::Controls;
using namespace Microsoft::UI::Xaml::Media;
namespace appearance = desktop::appearance;

inline uint8_t Byte(double fraction) {
  return static_cast<uint8_t>(std::lround(fraction * 255));
}

inline SolidColorBrush Brush(Windows::UI::Color color, double opacity = 1) {
  color.A = Byte(opacity);
  return SolidColorBrush(color);
}

inline Windows::UI::Color Color(appearance::RGB rgb) {
  return {255, Byte(rgb.red), Byte(rgb.green), Byte(rgb.blue)};
}

inline CornerRadius Radius(double radius) {
  return {radius, radius, radius, radius};
}

inline void Name(const DependencyObject& view, const hstring& name) {
  Automation::AutomationProperties::SetName(view, name);
}

inline FontIcon Glyph(const wchar_t* glyph, double size = 16) {
  FontIcon icon;
  icon.Glyph(glyph);
  icon.FontSize(size);
  return icon;
}

class SidebarStyle {
 public:
  void Apply(Windows::UI::Color primary, bool high_contrast) {
    primary_.Color(primary);
    secondary_.Color(Brush(primary, high_contrast ? 1 : 0.72).Color());
    address_.Color(
        Brush(primary, appearance::kAddressBackgroundOpacity).Color());
    selected_.Color(Brush(primary, high_contrast
                                       ? 0.35
                                       : appearance::kTabRowSelectedOpacity)
                        .Color());
    essential_selected_.Color(
        Brush(primary, high_contrast ? 0.35 : 0.20).Color());
    hover_.Color(
        Brush(primary, appearance::kSidebarButtonHoverOpacity).Color());
    header_hover_.Color(Brush(primary, 0.12).Color());
    row_hover_.Color(Brush(primary, appearance::kTabRowHoverOpacity).Color());
    pressed_.Color(
        Brush(primary, appearance::kSidebarButtonPressedOpacity).Color());
    result_.Color(Brush(primary, high_contrast ? 0.35 : 0.11).Color());
    divider_.Color(Brush(primary, 0.14).Color());
  }

  Button MakeButton(const hstring& label, bool header = false) const {
    Button button;
    Name(button, label);
    ToolTipService::SetToolTip(button, box_value(label));
    button.Background(clear_);
    button.Foreground(header ? secondary_ : primary_);
    button.CornerRadius(Radius(appearance::kSidebarButtonCornerRadius));
    button.BorderThickness({0, 0, 0, 0});
    button.FontSize(13);
    button.Padding({10, 0, 10, 0});
    if (header) {
      button.Width(appearance::kSidebarHeaderButtonSize);
      button.Height(appearance::kSidebarHeaderButtonSize);
      button.Padding({0, 0, 0, 0});
    }
    auto resources = button.Resources();
    resources.Insert(box_value(L"ButtonBackgroundPointerOver"),
                     header ? header_hover_ : hover_);
    resources.Insert(box_value(L"ButtonBackgroundPressed"), pressed_);
    resources.Insert(box_value(L"ButtonBackgroundDisabled"), clear_);
    return button;
  }

  SolidColorBrush primary() const { return primary_; }
  SolidColorBrush secondary() const { return secondary_; }
  SolidColorBrush address() const { return address_; }
  SolidColorBrush selected() const { return selected_; }
  SolidColorBrush essential_selected() const { return essential_selected_; }
  SolidColorBrush row_hover() const { return row_hover_; }
  SolidColorBrush result() const { return result_; }
  SolidColorBrush divider() const { return divider_; }
  SolidColorBrush clear() const { return clear_; }

 private:
  SolidColorBrush primary_, secondary_, address_, selected_, hover_,
      header_hover_;
  SolidColorBrush essential_selected_;
  SolidColorBrush row_hover_, pressed_, result_, divider_;
  SolidColorBrush clear_ = Brush({0, 0, 0, 0}, 0);
};

}  // namespace aven::winui

#endif
