#ifndef AVEN_WINDOWS_WINUI_SETTINGS_WINDOW_H_
#define AVEN_WINDOWS_WINUI_SETTINGS_WINDOW_H_

#include <algorithm>
#include <functional>
#include <utility>

#include <microsoft.ui.xaml.window.h>
#include <winrt/Microsoft.UI.Windowing.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Windows.System.h>

#include "../chromium/ui_bridge.h"
#include "SidebarStyle.h"

namespace aven::winui {

class SettingsWindow {
 public:
  bool Open(HWND owner,
            SettingsValues values,
            void* context,
            bool (*apply)(void*, Setting, bool),
            std::function<void()> closed) {
    if (window_) {
      Update(values);
      window_.Activate();
      return true;
    }
    try {
      window_ = Window();
      window_.Title(L"Aven Settings");
      HWND handle = nullptr;
      check_hresult(window_.as<::IWindowNative>()->get_WindowHandle(&handle));
      SetWindowLongPtrW(handle, GWLP_HWNDPARENT,
                        reinterpret_cast<LONG_PTR>(owner));
      if (GetWindow(handle, GW_OWNER) != owner) {
        Close();
        return false;
      }
      auto app_window = window_.AppWindow();
      app_window.IsShownInSwitchers(false);
      if (auto presenter =
              app_window.Presenter()
                  .try_as<Microsoft::UI::Windowing::OverlappedPresenter>()) {
        presenter.IsMaximizable(false);
        presenter.IsMinimizable(false);
      }
      context_ = context;
      apply_ = apply;
      Build();
      Update(values);
      window_.Content(root_);
      closed_token_ = window_.Closed(
          [this, owner, closed = std::move(closed), handle](auto&&, auto&&) {
            const HWND foreground = GetForegroundWindow();
            const bool restore_focus =
                foreground == owner || foreground == handle ||
                (foreground && GetAncestor(foreground, GA_ROOTOWNER) == owner);
            closed_token_ = {};
            window_ = nullptr;
            Reset();
            if (restore_focus)
              closed();
          });
      RECT work{};
      MONITORINFO monitor{sizeof(monitor)};
      if (GetMonitorInfoW(MonitorFromWindow(owner, MONITOR_DEFAULTTONEAREST),
                          &monitor)) {
        work = monitor.rcWork;
      } else {
        GetWindowRect(owner, &work);
      }
      const UINT dpi = std::max(96u, GetDpiForWindow(owner));
      const int width = std::min(MulDiv(880, dpi, 96),
                                 static_cast<int>(work.right - work.left));
      const int height = std::min(MulDiv(670, dpi, 96),
                                  static_cast<int>(work.bottom - work.top));
      app_window.MoveAndResize(
          {work.left + (work.right - work.left - width) / 2,
           work.top + (work.bottom - work.top - height) / 2, width, height});
      window_.Activate();
      return true;
    } catch (const hresult_error&) {
      Close();
      return false;
    }
  }

  void Update(SettingsValues values) {
    values_ = values;
    if (!window_ || !dock_)
      return;
    updating_ = true;
    dock_.SelectedIndex(values.sidebar_right ? 1 : 0);
    full_url_.IsOn(values.show_full_url);
    quick_view_.IsOn(values.quick_view_shift_click);
    updating_ = false;
  }

  void Close() {
    if (!window_)
      return;
    RevokeClosed();
    const auto window = std::exchange(window_, Window{nullptr});
    window.Close();
    Reset();
  }

 private:
  static TextBlock Label(const wchar_t* text, double size, bool heading) {
    TextBlock label;
    label.Text(text);
    label.FontSize(size);
    label.TextWrapping(TextWrapping::Wrap);
    if (heading) {
      label.FontWeight(Windows::UI::Text::FontWeight{600});
      Automation::AutomationProperties::SetHeadingLevel(
          label, Automation::Peers::AutomationHeadingLevel::Level2);
    }
    return label;
  }

  void Build() {
    root_ = Grid();
    ColumnDefinition sidebar;
    sidebar.Width({208, GridUnitType::Pixel});
    root_.ColumnDefinitions().Append(sidebar);
    root_.ColumnDefinitions().Append(ColumnDefinition());

    StackPanel sidebar_content;
    sidebar_content.Margin({16, 18, 16, 12});
    sidebar_content.Spacing(12);
    sidebar_content.Children().Append(Label(L"Aven Settings", 18, true));
    ListBox sections;
    sections.BorderThickness({0, 0, 0, 0});
    sections.Padding({0, 0, 0, 0});
    Name(sections, L"Settings sections");
    ListBoxItem general;
    general.Content(box_value(L"General"));
    sections.Items().Append(general);
    ListBoxItem browsing;
    browsing.Content(Label(L"Browsing", 12, true));
    browsing.IsEnabled(false);
    sections.Items().Append(browsing);
    ListBoxItem links;
    links.Content(box_value(L"Links"));
    sections.Items().Append(links);
    sidebar_content.Children().Append(sections);
    root_.Children().Append(sidebar_content);

    ScrollViewer scroll;
    scroll.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    Grid::SetColumn(scroll, 1);
    StackPanel pane;
    pane.Margin({24, 20, 24, 20});
    pane.Spacing(16);
    scroll.Content(pane);
    root_.Children().Append(scroll);

    StackPanel general_controls;
    general_controls.Spacing(13);
    general_controls.Children().Append(Label(L"General", 24, true));
    general_controls.Children().Append(
        Label(L"Sidebar and address bar", 15, true));
    dock_ = RadioButtons();
    dock_.Header(box_value(L"Sidebar position"));
    Name(dock_, L"Sidebar position");
    dock_.MaxColumns(2);
    dock_.Items().Append(box_value(L"Left"));
    dock_.Items().Append(box_value(L"Right"));
    dock_.SelectionChanged([this](auto&&, auto&&) {
      if (dock_.SelectedIndex() >= 0)
        Apply(Setting::kSidebarRight, dock_.SelectedIndex() == 1);
    });
    general_controls.Children().Append(dock_);
    full_url_ = ToggleSwitch();
    full_url_.Header(box_value(L"Show full URL in the address bar"));
    Name(full_url_, L"Show full URL in the address bar");
    full_url_.Toggled([this](auto&&, auto&&) {
      Apply(Setting::kShowFullURL, full_url_.IsOn());
    });
    general_controls.Children().Append(full_url_);
    pane.Children().Append(general_controls);

    StackPanel link_controls;
    link_controls.Spacing(13);
    link_controls.Children().Append(Label(L"Links", 24, true));
    link_controls.Children().Append(Label(L"Quick View", 15, true));
    quick_view_ = ToggleSwitch();
    quick_view_.Header(box_value(L"Shift-click opens Quick View"));
    Name(quick_view_, L"Shift-click opens Quick View");
    quick_view_.Toggled([this](auto&&, auto&&) {
      Apply(Setting::kQuickViewShiftClick, quick_view_.IsOn());
    });
    link_controls.Children().Append(quick_view_);
    pane.Children().Append(link_controls);

    error_ = Label(L"", 13, false);
    Automation::AutomationProperties::SetLiveSetting(
        error_, Automation::Peers::AutomationLiveSetting::Polite);
    error_.Visibility(Visibility::Collapsed);
    pane.Children().Append(error_);
    sections.SelectionChanged(
        [general_controls, link_controls, scroll](const auto& sender, auto&&) {
          const bool links = sender.template as<ListBox>().SelectedIndex() == 2;
          general_controls.Visibility(links ? Visibility::Collapsed
                                            : Visibility::Visible);
          link_controls.Visibility(links ? Visibility::Visible
                                         : Visibility::Collapsed);
          scroll.ChangeView(nullptr, 0.0, nullptr, true);
        });
    sections.SelectedIndex(0);

    Button close;
    close.Content(box_value(L"Close Settings"));
    close.HorizontalAlignment(HorizontalAlignment::Left);
    close.Click([weak = make_weak(window_)](auto&&, auto&&) {
      if (const auto window = weak.get())
        window.Close();
    });
    pane.Children().Append(close);
    Shortcut(Windows::System::VirtualKey::Escape,
             Windows::System::VirtualKeyModifiers::None);
    Shortcut(Windows::System::VirtualKey::W,
             Windows::System::VirtualKeyModifiers::Control);
    sections.Loaded([weak = make_weak(general)](auto&&, auto&&) {
      if (const auto first = weak.get())
        first.Focus(FocusState::Programmatic);
    });
  }

  void Apply(Setting setting, bool value) {
    if (updating_ || !apply_)
      return;
    const bool saved = apply_(context_, setting, value);
    if (!saved)
      Update(values_);
    error_.Text(saved ? L"" : L"Could not save this setting.");
    error_.Visibility(saved ? Visibility::Collapsed : Visibility::Visible);
  }

  void Shortcut(Windows::System::VirtualKey key,
                Windows::System::VirtualKeyModifiers modifiers) {
    Microsoft::UI::Xaml::Input::KeyboardAccelerator shortcut;
    shortcut.Key(key);
    shortcut.Modifiers(modifiers);
    shortcut.Invoked([weak = make_weak(window_)](auto&&, const auto& args) {
      args.Handled(true);
      if (const auto window = weak.get())
        window.Close();
    });
    root_.KeyboardAccelerators().Append(shortcut);
  }

  void RevokeClosed() {
    if (closed_token_) {
      window_.Closed(closed_token_);
      closed_token_ = {};
    }
  }

  void Reset() {
    context_ = nullptr;
    apply_ = nullptr;
    root_ = nullptr;
    dock_ = nullptr;
    full_url_ = nullptr;
    quick_view_ = nullptr;
    error_ = nullptr;
  }

  Window window_{nullptr};
  Grid root_{nullptr};
  RadioButtons dock_{nullptr};
  ToggleSwitch full_url_{nullptr};
  ToggleSwitch quick_view_{nullptr};
  TextBlock error_{nullptr};
  event_token closed_token_{};
  SettingsValues values_{};
  void* context_ = nullptr;
  bool (*apply_)(void*, Setting, bool) = nullptr;
  bool updating_ = false;
};

}  // namespace aven::winui

#endif
