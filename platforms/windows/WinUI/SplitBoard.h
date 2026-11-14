#ifndef AVEN_WINDOWS_WINUI_SPLIT_BOARD_H_
#define AVEN_WINDOWS_WINUI_SPLIT_BOARD_H_

#include "SidebarStyle.h"

namespace aven::winui {

class SplitBoard {
 public:
  explicit SplitBoard(const SidebarStyle& style) {
    layer_.IsHitTestVisible(false);
    ring_.BorderThickness({4, 4, 4, 4});
    ring_.BorderBrush(Brush({255, 0, 0, 0}, 0.7));
    ring_.CornerRadius(Radius(10));
    accent_.BorderThickness({2, 2, 2, 2});
    accent_.BorderBrush(style.secondary());
    accent_.CornerRadius(Radius(6));
    ring_.Child(accent_);
    ring_.Visibility(Visibility::Collapsed);
    layer_.Children().Append(ring_);
    ghost_.Background(style.row_hover());
    ghost_.BorderBrush(style.divider());
    ghost_.BorderThickness({1, 1, 1, 1});
    ghost_.CornerRadius(Radius(10));
    TextBlock label;
    label.Text(L"Add a Tab");
    label.Foreground(style.secondary());
    label.HorizontalAlignment(HorizontalAlignment::Center);
    label.VerticalAlignment(VerticalAlignment::Center);
    ghost_.Child(label);
    Automation::AutomationProperties::SetAccessibilityView(
        ghost_, Automation::Peers::AccessibilityView::Raw);
    Automation::AutomationProperties::SetAccessibilityView(
        label, Automation::Peers::AccessibilityView::Raw);
    ghost_.Visibility(Visibility::Collapsed);
    layer_.Children().Append(ghost_);
  }

  Canvas Root() const { return layer_; }

  void Update(double x, double y, double width, double height, bool visible) {
    ring_.Visibility(visible ? Visibility::Visible : Visibility::Collapsed);
    if (!visible)
      return;
    Canvas::SetLeft(ring_, x);
    Canvas::SetTop(ring_, y);
    ring_.Width(width);
    ring_.Height(height);
  }

  void Preview(double x, double y, double width, double height) {
    ghost_.Visibility(width > 0 && height > 0 ? Visibility::Visible
                                              : Visibility::Collapsed);
    if (width <= 0 || height <= 0)
      return;
    Canvas::SetLeft(ghost_, x);
    Canvas::SetTop(ghost_, y);
    ghost_.Width(width);
    ghost_.Height(height);
  }

 private:
  Canvas layer_;
  Border ring_, accent_, ghost_;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_SPLIT_BOARD_H_
