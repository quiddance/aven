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
#include "../chromium/settings_shortcut_icon_bridge.h"
#include "AddressBar.h"
#include "DeveloperCapture.h"

namespace aven::winui {

class DeveloperBar {
 public:
  void Mount(const SidebarStyle& style, const Grid& parent) {
    bar_.VerticalAlignment(VerticalAlignment::Top);
    bar_.Visibility(Visibility::Collapsed);
    Name(bar_, L"Developer toolbar");
    bar_.Background(style.address());
    bar_.CornerRadius(Radius(6));
    auto add = [&](DeveloperAction action, const wchar_t* label,
                   const wchar_t* icon) {
      auto button = style.MakeButton(label, true);
      button.Content(NamedGlyph(icon, 15));
      button.Width(30);
      button.Height(28);
      button.Click([this, action](auto&&, auto&&) { Invoke(action); });
      return button;
    };
    auto mark = add(DeveloperAction::kToggle, L"Hide Developer Mode",
                    L"chevron.left.forwardslash.chevron.right");
    mark.HorizontalAlignment(HorizontalAlignment::Left);
    mark.VerticalAlignment(VerticalAlignment::Top);
    mark.Margin({2, 2, 0, 0});
    bar_.Children().Append(mark);
    location_ = style.MakeButton(L"Edit page address");
    location_.HorizontalAlignment(HorizontalAlignment::Stretch);
    location_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    location_.VerticalAlignment(VerticalAlignment::Top);
    location_.Height(28);
    location_.Padding({4, 0, 4, 0});
    location_.Click(
        [this](auto&&, auto&&) { Invoke(DeveloperAction::kLocation); });
    address_.FontFamily(FontFamily(L"Consolas"));
    address_.FontSize(12);
    address_.VerticalAlignment(VerticalAlignment::Center);
    address_.TextTrimming(TextTrimming::CharacterEllipsis);
    location_.Content(address_);
    bar_.Children().Append(location_);
    actions_.Orientation(Orientation::Horizontal);
    actions_.HorizontalAlignment(HorizontalAlignment::Right);
    actions_.VerticalAlignment(VerticalAlignment::Bottom);
    actions_.Margin({0, 0, 2, 2});
    actions_.Children().Append(
        add(DeveloperAction::kCopy, L"Copy URL", L"link"));
    auto divide = [&] {
      Border line;
      line.Width(1);
      line.Height(15);
      line.Margin({3, 0, 3, 0});
      line.Background(style.divider());
      actions_.Children().Append(line);
    };
    divide();
    camera_ =
        add(DeveloperAction::kVisible, L"Capture Visible Area", L"camera");
    region_ =
        add(DeveloperAction::kRegion, L"Capture a Region", L"rectangle.dashed");
    normal_ = style.secondary();
    accent_ = style.accent();
    actions_.Children().Append(camera_);
    actions_.Children().Append(region_);
    divide();
    tools_.Orientation(Orientation::Horizontal);
    tools_.Children().Append(
        add(DeveloperAction::kConsole, L"Console", L"terminal"));
    tools_.Children().Append(
        add(DeveloperAction::kNetwork, L"Network Inspector", L"network"));
    tools_.Children().Append(
        add(DeveloperAction::kInspect, L"Inspect Element", L"scope"));
    tools_.Children().Append(
        add(DeveloperAction::kPerformance, L"Performance", L"speedometer"));
    tools_.Children().Append(
        add(DeveloperAction::kSources, L"Sources", L"doc.text"));
    actions_.Children().Append(tools_);
    action_scroll_.HorizontalScrollMode(ScrollMode::Enabled);
    action_scroll_.HorizontalScrollBarVisibility(ScrollBarVisibility::Hidden);
    action_scroll_.VerticalScrollBarVisibility(ScrollBarVisibility::Disabled);
    action_scroll_.VerticalAlignment(VerticalAlignment::Bottom);
    action_scroll_.HorizontalAlignment(HorizontalAlignment::Right);
    action_scroll_.Content(actions_);
    bar_.Children().Append(action_scroll_);
    parent.Children().Append(bar_);
  }

  void Bind(ShortcutRouteKey key, const DeveloperBarDisplay* state) {
    invoke_ = {};
    enabled_ = state && state->enabled && state->invoke;
    if (state && state->invoke) {
      invoke_ = [key, ticket = state->ticket, send = state->invoke](
                    DeveloperAction action) { send(key, ticket, action); };
    }
    const hstring text(enabled_ ? state->address : L"");
    if (address_.Text() != text) {
      address_.Text(text);
      Name(location_, hstring(L"Edit page address ") + text);
      ToolTipService::SetToolTip(location_, box_value(text));
    }
    tools_.Visibility(enabled_ && state->tools_allowed ? Visibility::Visible
                                                       : Visibility::Collapsed);
  }
  std::function<void()> Toggle() const {
    if (!invoke_)
      return {};
    return [send = invoke_] { send(DeveloperAction::kToggle); };
  }
  bool enabled() const { return enabled_; }
  bool Present(ShortcutRouteKey key, const CaptureDisplay& data) {
    if (data.event == CaptureEvent::kClose) {
      if (capture_ && capture_->serial() == data.serial) {
        auto old = std::move(capture_);
        old->Close();
        region_.Foreground(normal_);
      }
      return true;
    }
    if (!enabled_ || !data.act)
      return false;
    if (!capture_) {
      if (data.event != CaptureEvent::kSelect &&
          data.event != CaptureEvent::kPreview)
        return false;
      capture_ = std::make_shared<DeveloperCapture>(
          key, data, data.region ? region_ : camera_);
    }
    region_.Foreground(
        data.event == CaptureEvent::kSelect ||
                (data.region && data.event == CaptureEvent::kHighlight)
            ? accent_
            : normal_);
    auto current = capture_;
    if (current->serial() != data.serial)
      return false;
    return current->Receive(data);
  }

  double Layout(double left,
                double top,
                double right,
                double width,
                bool browsing) {
    const bool visible = enabled_ && browsing;
    bar_.Visibility(visible ? Visibility::Visible : Visibility::Collapsed);
    if (!visible)
      return 0;
    const bool narrow = width < 440;
    const double height = narrow ? 62 : 32;
    bar_.Height(height);
    bar_.Margin({left + 4, top + 2, right + 4, 0});
    location_.Margin({32, 2, narrow ? 2.0 : 258.0, 0});
    return height + 4;
  }

 private:
  void Invoke(DeveloperAction action) {
    if (const auto send = invoke_)
      send(action);
  }
  bool enabled_ = false;
  std::function<void(DeveloperAction)> invoke_;
  Grid bar_;
  Button camera_{nullptr}, region_{nullptr};
  SolidColorBrush normal_{nullptr}, accent_{nullptr};
  std::shared_ptr<DeveloperCapture> capture_;
  Button location_;
  TextBlock address_;
  StackPanel actions_, tools_;
  ScrollViewer action_scroll_;
};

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
    address.ConfigureForTitleBar();
    center_.Background(address.Root().Background());
    center_.CornerRadius(Radius(appearance::kSidebarButtonCornerRadius));
    address.Root().Background(nullptr);
    // Pins and Reader take space from the URL without moving Page Actions.
    address_field_.ColumnDefinitions().Append(ColumnDefinition());
    address_field_.Children().Append(address.Root());
    Grid::SetColumn(address_field_, 1);
    address_group_.Children().Append(address_field_);
    center_.Child(address_group_);
    controls_ = {menu_button_, controls[0], controls[1],
                 controls[2],  controls[3], address.Control()};
    for (int i = 0; i < static_cast<int>(controls_.size()); ++i)
      controls_[i].TabIndex(i);
  }

  void AttachCopy(const Button& copy) {
    Grid::SetColumn(copy, 0);
    controls_.insert(controls_.end() - 1, copy);
    for (int i = 0; i < static_cast<int>(controls_.size()); ++i)
      controls_[i].TabIndex(i);
    address_group_.Children().InsertAt(0, copy);
  }

  void AttachPageActions(const Button& copy,
                         const std::array<Button, 3>& pins,
                         const Button& reader,
                         const Button& anchor) {
    AttachCopy(copy);
    const auto append = [this](const Button& button) {
      ColumnDefinition slot;
      slot.Width({1, GridUnitType::Auto});
      Grid::SetColumn(button, address_field_.ColumnDefinitions().Size());
      address_field_.ColumnDefinitions().Append(slot);
      button.TabIndex(static_cast<int>(controls_.size()));
      controls_.push_back(button);
      address_field_.Children().Append(button);
    };
    for (const auto& pin : pins)
      append(pin);
    append(reader);
    AttachAction(anchor);
  }

  void AttachAction(const Button& anchor) {
    Grid::SetColumn(anchor, 2);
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
  DeveloperBar developer;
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
    if (auto toggle = developer.Toggle()) {
      auto item = Item(L"Developer Mode", toggle, true);
      item.KeyboardAcceleratorTextOverride(ShortcutLabel("developerMode"));
      if (developer.enabled()) {
        item.Icon(Glyph(L"\uE73E", 12));
        Automation::AutomationProperties::SetItemStatus(item, L"On");
      }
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
  Grid address_field_;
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
