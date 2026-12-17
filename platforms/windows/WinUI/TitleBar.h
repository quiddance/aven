#ifndef AVEN_WINDOWS_WINUI_TITLE_BAR_H_
#define AVEN_WINDOWS_WINUI_TITLE_BAR_H_

#include <algorithm>
#include <array>
#include <cmath>
#include <functional>
#include <map>
#include <optional>
#include <memory>
#include <limits>
#include <string>
#include <vector>

#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>
#include <winrt/Windows.Graphics.h>

#include "../../desktop/prototype/aven_menu_mark.h"
#include "AddressBar.h"

namespace aven::winui {

class BrowserTitleBar {
 public:
  static constexpr int kMinimumWindowWidth = 640;

  hstring ShortcutLabel(const char* command,
                        const wchar_t* fallback = L"") const {
    if (!shortcut_labels_)
      return fallback;
    const auto found = shortcut_labels_->find(command);
    return found == shortcut_labels_->end() ? hstring()
                                            : hstring(found->second);
  }
  void SetShortcutLabels(std::map<std::string, std::wstring> labels) {
    shortcut_labels_ = std::move(labels);
    const std::array<const char*, 4> commands{"sidebar", "back", "forward",
                                              "reload"};
    const std::array<const wchar_t*, 4> titles{L"Toggle Sidebar", L"Back",
                                               L"Forward", L"Reload"};
    for (size_t i = 0; i < shortcut_controls_.size(); ++i) {
      const auto label = ShortcutLabel(commands[i]);
      Automation::AutomationProperties::SetAcceleratorKey(shortcut_controls_[i],
                                                          label);
      ToolTipService::SetToolTip(
          shortcut_controls_[i],
          box_value(label.empty() ? hstring(titles[i])
                                  : hstring(titles[i]) + L" (" + label + L")"));
    }
  }
  std::optional<std::map<std::string, std::wstring>> shortcut_labels_;
  std::vector<Button> shortcut_controls_;

  struct Entry {
    std::wstring title;
    bool selected;
    std::function<void()> select;
  };

  explicit BrowserTitleBar(const SidebarStyle& style)
      : menu_button_(style.MakeButton(L"Aven Menu", true)) {
    bar_.Background(style.clear());
    bar_.VerticalAlignment(VerticalAlignment::Top);
    for (int i = 0; i < 4; ++i)
      bar_.ColumnDefinitions().Append(ColumnDefinition());
    left_.Orientation(Orientation::Horizontal);
    left_.Spacing(4);
    left_.VerticalAlignment(VerticalAlignment::Center);
    left_.Margin({6, 0, 4, 0});
    mark_.Width(15);
    mark_.Height(15);
    Automation::AutomationProperties::SetAccessibilityView(
        mark_, Automation::Peers::AccessibilityView::Raw);
    menu_button_.Width(kMenuWidth);
    menu_button_.Content(mark_);
    left_.Children().Append(menu_button_);
    Grid::SetColumn(left_, 1);
    bar_.Children().Append(left_);
    navigation_.Orientation(Orientation::Horizontal);
    navigation_.Spacing(4);
    navigation_.VerticalAlignment(VerticalAlignment::Center);
    navigation_.HorizontalAlignment(HorizontalAlignment::Left);
    Grid::SetColumn(navigation_, 2);
    bar_.Children().Append(navigation_);
    center_.HorizontalAlignment(HorizontalAlignment::Left);
    center_.VerticalAlignment(VerticalAlignment::Center);

    Grid::SetColumn(center_, 2);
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
    shortcut_controls_.assign(controls.begin(), controls.end());
    left_.Children().Append(controls[0]);
    for (size_t i = 1; i < controls.size(); ++i)
      navigation_.Children().Append(controls[i]);
    ColumnDefinition copy, action;
    copy.Width({1, GridUnitType::Auto});
    action.Width({1, GridUnitType::Auto});
    address_group_.ColumnDefinitions().Append(copy);
    address_group_.ColumnDefinitions().Append(address_column_);
    address_group_.ColumnDefinitions().Append(action);
    address.Control().Height(appearance::kSidebarHeaderButtonSize);
    address.Root().CornerRadius(Radius(appearance::kSidebarButtonCornerRadius));
    Grid::SetColumn(address.Root(), 1);
    address_group_.Children().Append(address.Root());
    center_.Child(address_group_);
    controls_ = {menu_button_, controls[0], controls[1],
                 controls[2],  controls[3], address.Control()};
    for (int i = 0; i < static_cast<int>(controls_.size()); ++i)
      controls_[i].TabIndex(i);
  }

  void AttachCopy(const Button& copy) {
    Grid::SetColumn(copy, 0);
    copy.Margin({0, 0, 4, 0});
    controls_.insert(controls_.end() - 1, copy);
    for (int i = 0; i < static_cast<int>(controls_.size()); ++i)
      controls_[i].TabIndex(i);
    address_group_.Children().InsertAt(0, copy);
  }

  void AttachPageActions(const Button& anchor, const Button& copy) {
    AttachCopy(copy);
    AttachAction(anchor);
  }

  void AttachAction(const Button& anchor) {
    Grid::SetColumn(anchor, 2);
    anchor.Margin({4, 0, 0, 0});
    anchor.TabIndex(static_cast<int>(controls_.size()));
    controls_.push_back(anchor);
    address_group_.Children().Append(anchor);
  }

  std::vector<Windows::Graphics::RectInt32> ControlRegions(
      const FrameworkElement& root,
      double scale) const {
    std::vector<Windows::Graphics::RectInt32> regions;
    for (const auto& control : controls_) {
      if (control.Visibility() != Visibility::Visible ||
          control.ActualWidth() <= 0 || control.ActualHeight() <= 0) {
        continue;
      }
      const auto bounds = control.TransformToVisual(root).TransformBounds(
          {0, 0, static_cast<float>(control.ActualWidth()),
           static_cast<float>(control.ActualHeight())});
      const int left = static_cast<int>(std::floor(bounds.X * scale));
      const int top = static_cast<int>(std::floor(bounds.Y * scale));
      regions.push_back(
          {left, top,
           static_cast<int>(std::ceil((bounds.X + bounds.Width) * scale)) -
               left,
           static_cast<int>(std::ceil((bounds.Y + bounds.Height) * scale)) -
               top});
    }
    return regions;
  }

  void Layout(double width,
              double left,
              double right,
              double height,
              double page_left,
              double page_right) {
    bar_.Height(height);
    bar_.ColumnDefinitions().GetAt(0).Width({left, GridUnitType::Pixel});
    bar_.ColumnDefinitions().GetAt(1).Width({1, GridUnitType::Auto});
    bar_.ColumnDefinitions().GetAt(3).Width({right, GridUnitType::Pixel});
    constexpr double leading =
        kMenuWidth + appearance::kSidebarHeaderButtonSize + 4 + 10;
    constexpr double address_width = 240;
    constexpr double gap = 12;
    const auto unconstrained = Windows::Foundation::Size{
        std::numeric_limits<float>::infinity(), static_cast<float>(height)};
    navigation_.Measure(unconstrained);
    address_column_.Width({address_width, GridUnitType::Pixel});
    address_group_.Measure(unconstrained);
    const double navigation_width =
        navigation_.DesiredSize().Width - navigation_.Margin().Left;
    const double accessories =
        address_group_.DesiredSize().Width - address_width;
    const double start = left + leading + gap;
    const double end = std::max(start, width - right - gap);
    const double group_width =
        std::min(address_width + accessories,
                 std::max(0.0, end - start - navigation_width - gap));
    const double navigation_x =
        std::clamp(page_left, start,
                   std::max(start, end - navigation_width - gap - group_width));
    const double group_x = std::clamp(
        (page_left + page_right - group_width) / 2,
        navigation_x + navigation_width + gap,
        std::max(navigation_x + navigation_width + gap, end - group_width));
    navigation_.Margin({navigation_x - left - leading, 0, 0, 0});
    address_column_.Width(
        {std::max(0.0, group_width - accessories), GridUnitType::Pixel});
    center_.Width(group_width);
    center_.Margin({group_x - left - leading, 0, 0, 0});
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

  std::function<void()> new_tab, private_window, glance, settings, close_window, quit;
  std::function<void()> new_window, reopen_archive, archived_tabs, menu_opening;
  std::function<bool()> archive_available, private_available;
  std::function<bool()> pinned_glance_available;
  std::wstring pinned_glance_shortcut;
  std::function<std::function<void()>()> duplicate_tab;
  std::function<uint64_t(uint64_t)> share_page;
  std::function<bool(bool)> clear_archive;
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
      item.KeyboardAcceleratorTextOverride(ShortcutLabel("newTab", L"Ctrl+T"));
      items.Append(item);
    }
    if (new_window) {
      auto item = Item(L"New Window", new_window, true);
      item.KeyboardAcceleratorTextOverride(
          ShortcutLabel("newWindow", L"Ctrl+N"));
      items.Append(item);
    }
    if (reopen_archive) {
      auto reopen = Item(L"Reopen Last Closed Tab", reopen_archive, true);
      reopen.KeyboardAcceleratorTextOverride(
          ShortcutLabel("reopenTab", L"Ctrl+Shift+T"));
      reopen.IsEnabled(archive_available && archive_available());
      items.Append(reopen);
    }
    if (archived_tabs)
      items.Append(Item(L"Archived Tabs", archived_tabs, true));
    if (clear_archive) {
      auto item = Item(
          L"Clear Archived Tabs…", [clear = clear_archive] { clear(true); },
          true);
      item.IsEnabled(clear_archive(false));
      item.KeyboardAcceleratorTextOverride(ShortcutLabel("clearArchive"));
      items.Append(item);
    }
    if (duplicate_tab) {
      const auto action = duplicate_tab();
      auto item = Item(L"Duplicate Tab", action, true);
      item.IsEnabled(static_cast<bool>(action));
      items.Append(item);
    }
    if (share_page) {
      const auto ticket = share_page(0);
      auto item = Item(
          L"Share Page…",
          [share = share_page, ticket] {
            if (ticket)
              share(ticket);
          },
          true);
      item.IsEnabled(ticket != 0);
      item.KeyboardAcceleratorTextOverride(ShortcutLabel("sharePage"));
      items.Append(item);
    }
    if (private_window) {
      auto item = Item(L"New Private Window", private_window);
      item.KeyboardAcceleratorTextOverride(
          ShortcutLabel("privateWindow", L"Ctrl+Shift+N"));
      item.IsEnabled(!private_available || private_available());
      items.Append(item);
    }
    if (glance) {
      auto item = Item(L"New Glance", glance, true);
      item.KeyboardAcceleratorTextOverride(ShortcutLabel(
          "glance", pinned_glance_available ? pinned_glance_shortcut.c_str()
                                            : L"Ctrl+Alt+N"));
      if (pinned_glance_available)
        item.IsEnabled(pinned_glance_available());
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
      item.KeyboardAcceleratorTextOverride(
          ShortcutLabel("settings", L"Ctrl+,"));
      items.Append(item);
    }
    auto close = Item(L"Close Window", close_window, true);
    close.KeyboardAcceleratorTextOverride(ShortcutLabel("closeWindow"));
    items.Append(close);
    if (quit) {
      auto item = Item(L"Quit Aven", quit, true);
      item.KeyboardAcceleratorTextOverride(ShortcutLabel("quit"));
      items.Append(item);
    }
  }

  Grid bar_;
  StackPanel left_;
  StackPanel navigation_;
  Border center_;
  Grid address_group_;
  ColumnDefinition address_column_;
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
