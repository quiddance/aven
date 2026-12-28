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

inline void SetButtonShortcutHint(const Button& button,
                                  const wchar_t* title,
                                  const hstring& label) {
  Automation::AutomationProperties::SetAcceleratorKey(button, label);
  ToolTipService::SetToolTip(
      button, box_value(label.empty() ? hstring(title)
                                      : hstring(title) + L" (" + label + L")"));
}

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
  void SetButtonHint(const Button& button,
                     const wchar_t* title,
                     const char* command) const {
    const auto label = ShortcutLabel(command);
    SetButtonShortcutHint(button, title, label);
  }

  void SetMenuHint(const MenuFlyoutItem& item,
                   const char* command,
                   const wchar_t* fallback = L"") const {
    const auto label = ShortcutLabel(command, fallback);
    item.KeyboardAcceleratorTextOverride(label);
    Automation::AutomationProperties::SetAcceleratorKey(item, label);
  }

  void SetLoading(bool loading) {
    loading_ = loading;
    if (shortcut_controls_.size() == 4)
      SetButtonHint(shortcut_controls_[3],
                    loading ? L"Stop Loading" : L"Reload",
                    loading ? "stop" : "reload");
  }

  void SetShortcutLabels(std::map<std::string, std::wstring> labels) {
    shortcut_labels_ = std::move(labels);
    if (shortcut_controls_.size() == 4) {
      SetButtonHint(shortcut_controls_[0], L"Toggle Sidebar", "sidebar");
      SetButtonHint(shortcut_controls_[1], L"Back", "back");
      SetButtonHint(shortcut_controls_[2], L"Forward", "forward");
      SetLoading(loading_);
    }
    if (address_button_)
      Automation::AutomationProperties::SetAcceleratorKey(
          address_button_, ShortcutLabel("openLocation"));
    if (copy_button_)
      SetButtonHint(copy_button_, L"Copy Link", "copyURL");
  }
  std::optional<std::map<std::string, std::wstring>> shortcut_labels_;
  std::vector<Button> shortcut_controls_;
  Button address_button_{nullptr}, copy_button_{nullptr};
  bool loading_ = false;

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
    address_button_ = address.Control();
    shortcut_controls_.assign(controls.begin(), controls.end());
    left_.Children().Append(controls[0]);
    for (size_t i = 1; i < controls.size(); ++i)
      navigation_.Children().Append(controls[i]);
    ColumnDefinition copy, action;
    copy.Width({1, GridUnitType::Auto});
    action.Width({1, GridUnitType::Auto});
    address_group_.ColumnDefinitions().Append(address_column_);
    address_group_.ColumnDefinitions().Append(copy);
    address_group_.ColumnDefinitions().Append(action);
    // Keep the Page Actions anchor fixed as Reader and pinned actions appear.
    address.Control().Height(appearance::kSidebarHeaderButtonSize);
    address.Control().Padding({13, 0, 5, 0});
    center_.Background(address.Root().Background());
    center_.CornerRadius(Radius(appearance::kSidebarButtonCornerRadius));
    address.Root().Background(nullptr);
    address_field_.ColumnDefinitions().Append(ColumnDefinition());
    address_field_.Children().Append(address.Root());
    address_group_.Children().Append(address_field_);
    center_.Child(address_group_);
    controls_ = {menu_button_, controls[0], controls[1],
                 controls[2],  controls[3], address.Control()};
    for (int i = 0; i < static_cast<int>(controls_.size()); ++i)
      controls_[i].TabIndex(i);
  }

  void AttachCopy(const Button& copy) {
    copy_button_ = copy;
    if (shortcut_labels_)
      SetButtonHint(copy, L"Copy Link", "copyURL");
    Grid::SetColumn(copy, 1);
    copy.Margin({4, 0, 0, 0});
    copy.TabIndex(static_cast<int>(controls_.size()));
    controls_.push_back(copy);
    address_group_.Children().Append(copy);
  }

  void AttachAddressAction(const Button& button) {
    ColumnDefinition slot;
    slot.Width({1, GridUnitType::Auto});
    Grid::SetColumn(button, address_field_.ColumnDefinitions().Size());
    address_field_.ColumnDefinitions().Append(slot);
    button.TabIndex(static_cast<int>(controls_.size()));
    controls_.push_back(button);
    address_field_.Children().Append(button);
  }

  void AttachPageActions(const Button& copy,
                         const StackPanel& strip,
                         const Button& reader,
                         const Button& anchor,
                         std::function<void(double)> fit) {
    ColumnDefinition slot;
    slot.Width({1, GridUnitType::Auto});
    Grid::SetColumn(strip, address_field_.ColumnDefinitions().Size());
    address_field_.ColumnDefinitions().Append(slot);
    address_field_.Children().Append(strip);
    for (const auto& item : strip.Children()) {
      auto button = item.as<Button>();
      button.TabIndex(static_cast<int>(controls_.size()));
      controls_.push_back(button);
    }
    fit_extensions_ = std::move(fit);
    reader_button_ = reader;
    AttachAddressAction(reader);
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
    if (fit_extensions_) {
      const double reader = reader_button_.Visibility() == Visibility::Visible
                                ? reader_button_.Width()
                                : 0;
      // Preserve the address and all trailing controls before admitting pins.
      fit_extensions_(group_width - accessories - reader - 70);
    }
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
  std::function<void()> open_file, share_page;
  std::function<void()> developer_mode, view_source;
  bool developer_enabled = false;
  std::function<bool(bool)> clear_archive;
  std::function<bool()> can_share;
  std::function<void()> getting_started, about, whats_new;
  std::function<bool()> archive_available, private_available;
  std::function<bool()> pinned_glance_available;
  std::wstring pinned_glance_shortcut;
  std::function<std::function<void()>()> duplicate_tab;
  std::vector<Entry> spaces, tabs;

 private:
  static constexpr double kMenuWidth = 36;
  std::function<void(double)> fit_extensions_;
  Button reader_button_{nullptr};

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
      SetMenuHint(item, "newTab", L"Ctrl+T");
      items.Append(item);
    }
    if (new_window) {
      auto item = Item(L"New Window", new_window, true);
      SetMenuHint(item, "newWindow", L"Ctrl+N");
      items.Append(item);
    }
    if (open_file) {
      auto item = Item(L"Open File…", open_file, true);
      SetMenuHint(item, "openFile", L"Ctrl+O");
      items.Append(item);
    }
    if (open_file || share_page) {
      auto share = Item(L"Share Page…", share_page, true);
      SetMenuHint(share, "sharePage");
      share.IsEnabled(share_page && can_share && can_share());
      if (!share.IsEnabled()) {
        const hstring reason(
            L"Sharing requires an available web page in a regular window");
        Automation::AutomationProperties::SetHelpText(share, reason);
        ToolTipService::SetToolTip(share, box_value(reason));
      }
      items.Append(share);
    }
    if (reopen_archive) {
      auto reopen = Item(L"Reopen Last Closed Tab", reopen_archive, true);
      SetMenuHint(reopen, "reopenTab", L"Ctrl+Shift+T");
      reopen.IsEnabled(archive_available && archive_available());
      items.Append(reopen);
    }
    if (archived_tabs) {
      auto item = Item(L"Archived Tabs", archived_tabs, true);
      SetMenuHint(item, "archive");
      items.Append(item);
    }
    if (clear_archive) {
      auto item = Item(
          L"Clear Archived Tabs…", [clear = clear_archive] { clear(true); },
          true);
      item.IsEnabled(clear_archive(false));
      SetMenuHint(item, "clearArchive");
      items.Append(item);
    }
    if (developer_mode) {
      auto item = Item(L"Developer Mode", developer_mode, true);
      SetMenuHint(item, "developerMode", L"Ctrl+Alt+D");
      if (developer_enabled) {
        item.Icon(Glyph(L"\uE73E", 12));
        Automation::AutomationProperties::SetItemStatus(item, L"On");
      }
      items.Append(item);
      if (view_source) {
        auto source = Item(L"View Page Source", view_source, true);
        SetMenuHint(source, "viewSource", L"Ctrl+U");
        items.Append(source);
      }
    }
    if (duplicate_tab) {
      const auto action = duplicate_tab();
      auto item = Item(L"Duplicate Tab", action, true);
      SetMenuHint(item, "duplicateTab");
      item.IsEnabled(static_cast<bool>(action));
      items.Append(item);
    }
    if (private_window) {
      auto item = Item(L"New Private Window", private_window);
      SetMenuHint(item, "privateWindow", L"Ctrl+Shift+N");
      item.IsEnabled(!private_available || private_available());
      items.Append(item);
    }
    if (glance) {
      auto item = Item(L"New Glance", glance, true);
      SetMenuHint(item, "glance",
                  pinned_glance_available ? pinned_glance_shortcut.c_str()
                                          : L"Ctrl+Alt+N");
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
      SetMenuHint(item, "settings", L"Ctrl+,");
      items.Append(item);
    }
    if (about)
      items.Append(Item(L"About Aven", about, true));
    if (getting_started || about || whats_new) {
      MenuFlyoutSubItem help;
      help.Text(L"Help");
      if (about)
        help.Items().Append(Item(L"Aven Info…", about, true));
      if (whats_new)
        help.Items().Append(Item(L"What’s New", whats_new, true));
      if (getting_started)
        help.Items().Append(
            Item(L"Getting Started with Aven", getting_started, true));
      items.Append(help);
    }
    auto close = Item(L"Close Window", close_window, true);
    SetMenuHint(close, "closeWindow");
    items.Append(close);
    if (quit) {
      auto item = Item(L"Quit Aven", quit, true);
      SetMenuHint(item, "quit");
      items.Append(item);
    }
  }

  Grid bar_;
  StackPanel left_;
  StackPanel navigation_;
  Border center_;
  Grid address_group_, address_field_;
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
