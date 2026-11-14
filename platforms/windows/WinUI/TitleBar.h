#ifndef AVEN_WINDOWS_WINUI_TITLE_BAR_H_
#define AVEN_WINDOWS_WINUI_TITLE_BAR_H_

#include <algorithm>
#include <array>
#include <functional>
#include <memory>
#include <string>
#include <vector>

#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>

#include "../../desktop/prototype/aven_menu_mark.h"
#include "AddressBar.h"

namespace aven::winui {

class BrowserTitleBar {
 public:
  struct Entry {
    std::wstring title;
    bool selected;
    std::function<void()> select;
  };

  explicit BrowserTitleBar(const SidebarStyle& style)
      : menu_button_(style.MakeButton(L"Aven Menu", true)) {
    bar_.Background(style.clear());
    bar_.VerticalAlignment(VerticalAlignment::Top);
    for (int i = 0; i < 5; ++i)
      bar_.ColumnDefinitions().Append(ColumnDefinition());
    left_.Orientation(Orientation::Horizontal);
    left_.Spacing(4);
    left_.VerticalAlignment(VerticalAlignment::Center);
    left_.Margin({6, 0, 4, 0});
    mark_.Width(22);
    mark_.Height(22);
    Automation::AutomationProperties::SetAccessibilityView(
        mark_, Automation::Peers::AccessibilityView::Raw);
    StackPanel menu_label;
    menu_label.Orientation(Orientation::Horizontal);
    menu_label.Spacing(2);
    menu_label.Children().Append(mark_);
    auto chevron = Glyph(L"\uE70D", 8);
    chevron.VerticalAlignment(VerticalAlignment::Center);
    chevron.Foreground(style.secondary());
    Automation::AutomationProperties::SetAccessibilityView(
        chevron, Automation::Peers::AccessibilityView::Raw);
    menu_label.Children().Append(chevron);
    menu_button_.Width(kMenuWidth);
    menu_button_.Content(menu_label);
    left_.Children().Append(menu_button_);
    Grid::SetColumn(left_, 1);
    bar_.Children().Append(left_);
    navigation_.Orientation(Orientation::Horizontal);
    navigation_.Spacing(4);
    navigation_.VerticalAlignment(VerticalAlignment::Center);
    Grid::SetColumn(navigation_, 2);
    bar_.Children().Append(navigation_);
    center_.HorizontalAlignment(HorizontalAlignment::Center);
    center_.VerticalAlignment(VerticalAlignment::Center);
    center_.MaxWidth(440);
    Grid::SetColumn(center_, 3);
    bar_.Children().Append(center_);
    menu_.Placement(
        Controls::Primitives::FlyoutPlacementMode::BottomEdgeAlignedLeft);
    menu_button_.Flyout(menu_);
    menu_.Opening([this](auto&&, auto&&) {
      if (menu_opening)
        menu_opening();
      BuildMenu();
    });
    menu_.Closed([this](auto&&, auto&&) {
      auto action = std::move(pending_);
      pending_ = {};
      if (action && std::exchange(defer_pending_, false)) {
        menu_button_.DispatcherQueue().TryEnqueue(
            [lifetime = std::weak_ptr<int>(lifetime_),
             action = std::move(action)] {
              if (!lifetime.expired())
                action();
            });
      } else if (action) {
        action();
      }
    });
  }

  void SetControls(const std::array<Button, 4>& controls,
                   const AddressBar& address) {
    left_.Children().Append(controls[0]);
    for (size_t i = 1; i < controls.size(); ++i)
      navigation_.Children().Append(controls[i]);
    address_group_.ColumnDefinitions().Append(ColumnDefinition());
    ColumnDefinition action;
    action.Width({1, GridUnitType::Auto});
    address_group_.ColumnDefinitions().Append(action);
    address_group_.Children().Append(address.Root());
    center_.Child(address_group_);
    controls_ = {menu_button_, controls[0], controls[1],
                 controls[2],  controls[3], address.Control()};
    for (int i = 0; i < static_cast<int>(controls_.size()); ++i)
      controls_[i].TabIndex(i);
  }

  void AttachPageActions(const Button& anchor) {
    Grid::SetColumn(anchor, 1);
    anchor.Margin({4, 0, 0, 0});
    anchor.TabIndex(static_cast<int>(controls_.size()));
    controls_.push_back(anchor);
    address_group_.Children().Append(anchor);
  }

  void Layout(double width,
              double left,
              double right,
              double height,
              double page_start) {
    bar_.Height(height);
    bar_.ColumnDefinitions().GetAt(0).Width({left, GridUnitType::Pixel});
    bar_.ColumnDefinitions().GetAt(1).Width({1, GridUnitType::Auto});
    bar_.ColumnDefinitions().GetAt(2).Width({1, GridUnitType::Auto});
    bar_.ColumnDefinitions().GetAt(4).Width({right, GridUnitType::Pixel});
    constexpr double leading =
        kMenuWidth + 4 * appearance::kSidebarHeaderButtonSize + 3 * 4 + 10;
    const double available = width - left - right - leading - 12;
    const double nav_gap =
        std::clamp(page_start - left -
                       (kMenuWidth + appearance::kSidebarHeaderButtonSize + 14),
                   0.0, std::max(0.0, available - 200));
    navigation_.Margin({nav_gap, 0, 0, 0});
    center_.Width(std::clamp(available - nav_gap, 0.0, 440.0));
  }

  void ApplyTheme(Windows::UI::Color foreground) {
    using Microsoft::UI::Xaml::Media::Imaging::WriteableBitmap;
    constexpr int size = desktop::kAvenMenuMarkSize;
    WriteableBitmap bitmap(size, size);
    BYTE* data = bitmap.PixelBuffer().data();
    for (const auto alpha : desktop::kAvenMenuMarkAlpha) {
      *data++ = static_cast<BYTE>(foreground.B * alpha / 255);
      *data++ = static_cast<BYTE>(foreground.G * alpha / 255);
      *data++ = static_cast<BYTE>(foreground.R * alpha / 255);
      *data++ = alpha;
    }
    bitmap.Invalidate();
    mark_.Source(bitmap);
  }

  Grid Root() const { return bar_; }
  std::vector<FrameworkElement> Controls() const {
    return {controls_.begin(), controls_.end()};
  }
  void SetBlocked(bool blocked) {
    if (blocked == blocked_)
      return;
    blocked_ = blocked;
    left_.IsHitTestVisible(!blocked);
    navigation_.IsHitTestVisible(!blocked);
    center_.IsHitTestVisible(!blocked);
    for (const auto& control : controls_)
      control.IsTabStop(!blocked);
    if (blocked)
      Dismiss();
  }
  void Dismiss() { menu_.Hide(); }

  std::function<void()> new_tab, private_window, glance, settings, close_window;
  std::function<void()> new_window, reopen_archive, menu_opening;
  std::function<bool()> archive_available;
  std::vector<Entry> spaces, tabs;

 private:
  static constexpr double kMenuWidth = 36;

  MenuFlyoutItem Item(const wchar_t* title,
                      const std::function<void()>& action,
                      bool defer = false) {
    MenuFlyoutItem item;
    item.Text(title);
    item.Click([this, action, defer](auto&&, auto&&) {
      pending_ = action;
      defer_pending_ = defer;
    });
    return item;
  }

  void BuildMenu() {
    auto items = menu_.Items();
    items.Clear();
    if (new_tab) {
      auto item = Item(L"New Tab", new_tab);
      item.KeyboardAcceleratorTextOverride(L"Ctrl+T");
      items.Append(item);
    }
    if (new_window) {
      auto item = Item(L"New Window", new_window, true);
      item.KeyboardAcceleratorTextOverride(L"Ctrl+N");
      items.Append(item);
    }
    if (reopen_archive) {
      auto reopen = Item(L"Reopen Last Closed Tab", reopen_archive, true);
      reopen.KeyboardAcceleratorTextOverride(L"Ctrl+Shift+T");
      reopen.IsEnabled(archive_available && archive_available());
      items.Append(reopen);
    }
    if (private_window) {
      auto item = Item(L"New Private Window", private_window);
      item.KeyboardAcceleratorTextOverride(L"Ctrl+Shift+N");
      items.Append(item);
    }
    if (glance) {
      auto item = Item(L"New Glance", glance, true);
      item.KeyboardAcceleratorTextOverride(L"Ctrl+Alt+N");
      items.Append(item);
    }
    if (!spaces.empty() || !tabs.empty())
      items.Append(MenuFlyoutSeparator());
    const auto append = [&](const wchar_t* name,
                            const std::vector<Entry>& rows) {
      if (rows.empty())
        return;
      MenuFlyoutSubItem submenu;
      submenu.Text(name);
      for (const auto& row : rows) {
        auto item = Item(row.title.c_str(), row.select);
        if (row.selected) {
          item.Icon(Glyph(L"\uE73E", 12));
          Automation::AutomationProperties::SetItemStatus(item, L"Selected");
        }
        submenu.Items().Append(item);
      }
      items.Append(submenu);
    };
    append(L"Spaces", spaces);
    append(L"Tabs", tabs);
    items.Append(MenuFlyoutSeparator());
    if (settings) {
      auto item = Item(L"Settings…", settings);
      item.KeyboardAcceleratorTextOverride(L"Ctrl+,");
      items.Append(item);
    }
    items.Append(Item(L"Close Window", close_window, true));
  }

  Grid bar_;
  StackPanel left_;
  StackPanel navigation_;
  Border center_;
  Grid address_group_;
  Button menu_button_;
  Image mark_;
  MenuFlyout menu_;
  std::vector<Button> controls_;
  std::function<void()> pending_;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  bool blocked_ = false;
  bool defer_pending_ = false;
};

}  // namespace aven::winui

#endif
