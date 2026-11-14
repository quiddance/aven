#ifndef AVEN_WINDOWS_WINUI_PRIVATE_WINDOW_H_
#define AVEN_WINDOWS_WINUI_PRIVATE_WINDOW_H_

#include <algorithm>
#include <functional>
#include <memory>
#include <utility>

#include <microsoft.ui.xaml.window.h>
#include <winrt/Microsoft.UI.Windowing.h>
#include <winrt/Windows.UI.ViewManagement.h>

#include "../chromium/private_window_bridge.h"
#include "AddressBar.h"
#include "CommandBar.h"

namespace aven::winui {

class PrivateWindow : public std::enable_shared_from_this<PrivateWindow> {
 public:
  PrivateWindow(PrivateWindowCallbacks callbacks, std::function<void()> retire)
      : callbacks_(callbacks), retire_(std::move(retire)), address_(style_) {}

  bool Open(HWND owner, uint64_t generation, bool right) {
    window_ = Window();
    window_.Title(L"Aven — Private Browsing");
    HWND hwnd = nullptr;
    check_hresult(window_.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    SetWindowLongPtrW(hwnd, GWLP_HWNDPARENT, reinterpret_cast<LONG_PTR>(owner));
    if (GetWindow(hwnd, GW_OWNER) != owner) {
      window_.Close();
      window_ = nullptr;
      return false;
    }
    key_ = {hwnd, generation};
    auto app_window = window_.AppWindow();
    app_window.IsShownInSwitchers(false);
    Build(right);
    window_.Content(root_);
    const auto weak = weak_from_this();
    window_.SizeChanged([weak](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->Layout();
    });
    window_.Activated([weak](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->ApplyTheme();
    });
    SetWindowSubclass(hwnd, WindowSubclass, 1,
                      reinterpret_cast<DWORD_PTR>(this));
    app_window.Closing([weak](auto&&, const auto& args) {
      if (auto self = weak.lock(); self && !self->close_queued_) {
        args.Cancel(true);
        if (!self->close_request_queued_) {
          self->close_request_queued_ =
              self->window_.DispatcherQueue().TryEnqueue([weak] {
                if (auto current = weak.lock(); current && current->window_) {
                  current->close_request_queued_ = false;
                  if (!current->close_queued_)
                    current->Send(Action::kCloseWindow);
                }
              });
        }
      }
    });
    window_.Closed([weak](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->OnClosed();
    });

    RECT work{};
    MONITORINFO monitor{sizeof(monitor)};
    if (GetMonitorInfoW(MonitorFromWindow(owner, MONITOR_DEFAULTTONEAREST),
                        &monitor))
      work = monitor.rcWork;
    RECT source{};
    if (GetWindowRect(owner, &source) && work.right > work.left &&
        work.bottom > work.top) {
      const auto dpi = GetDpiForWindow(owner);
      const auto width =
          std::min<int>(work.right - work.left, MulDiv(1000, dpi, 96));
      const auto height =
          std::min<int>(work.bottom - work.top, MulDiv(720, dpi, 96));
      const auto offset = MulDiv(44, dpi, 96);
      const auto x =
          std::clamp<int>(source.left + offset, work.left, work.right - width);
      const auto y =
          std::clamp<int>(source.top + offset, work.top, work.bottom - height);
      app_window.MoveAndResize({x, y, width, height});
    }
    Activate();
    Layout();
    return true;
  }

  PrivateWindowKey key() const { return key_; }

  void AbortOpen() {
    if (key_.window)
      RemoveWindowSubclass(key_.window, WindowSubclass, 1);
    key_ = {};
    if (command_)
      command_->Close();
    if (auto window = std::exchange(window_, nullptr)) {
      close_queued_ = true;
      try {
        window.Close();
      } catch (const hresult_error&) {
      }
    }
  }

  void Activate() {
    if (window_) {
      if (IsIconic(key_.window))
        ShowWindow(key_.window, SW_RESTORE);
      window_.Activate();
    }
  }

  bool ShowInSwitchers(bool show) {
    if (!window_)
      return false;
    try {
      const auto app_window = window_.AppWindow();
      app_window.IsShownInSwitchers(show);
      return app_window.IsShownInSwitchers() == show;
    } catch (const hresult_error&) {
      return false;
    }
  }

  void Close() {
    if (!window_ || close_queued_)
      return;
    close_queued_ =
        window_.DispatcherQueue().TryEnqueue([weak = weak_from_this()] {
          if (auto self = weak.lock(); self && self->window_) {
            const auto closing = self->window_;
            const auto key = self->key_;
            const auto foreground = GetForegroundWindow();
            self->return_focus_ =
                foreground == key.window ||
                (foreground && GetWindow(foreground, GW_OWNER) == key.window);
            const auto owner = GetWindow(key.window, GW_OWNER);
            if (self->return_focus_ && owner && IsWindowVisible(owner) &&
                !IsIconic(owner) &&
                GetWindowThreadProcessId(owner, nullptr) ==
                    GetCurrentThreadId()) {
              // Activate the visible owner before destroying the foreground
              // window, while both still share the foreground thread.
              SetActiveWindow(owner);
            }
            if (self->key_ == key)
              closing.Close();
          }
        });
  }

  void Update(PrivateWindowPage page) {
    mounted_ = page.mounted;
    search_.IsEnabled(page.ready);
    address_.Control().IsEnabled(page.ready);
    back_.IsEnabled(page.back);
    forward_.IsEnabled(page.forward);
    reload_.IsEnabled(mounted_);
    address_.Update(page.address, page.insecure);
    if (!mounted_)
      Name(address_.Control(), L"Open Location");
    tab_.Content(box_value(page.title));
    Name(tab_, *page.title ? page.title : L"Private tab");
    ToolTipService::SetToolTip(tab_, box_value(page.title));
    tab_.Visibility(mounted_ ? Visibility::Visible : Visibility::Collapsed);
    empty_.Visibility(mounted_ ? Visibility::Collapsed : Visibility::Visible);
    status_.Text(page.status);
    status_.Visibility(*page.status ? Visibility::Visible
                                    : Visibility::Collapsed);
    Layout();
  }

  void Sidebar(bool visible) {
    sidebar_visible_ = visible;
    Layout();
  }

  void ShowCommand(const wchar_t* text) {
    if (!command_ || prompt_)
      return;
    if (text)
      command_->Open(text);
    else
      command_->Dismiss(false);
  }

  void Unload(uint64_t token, bool reload) {
    if (!token) {
      prompt_ = 0;
      if (auto closing = std::exchange(dialog_, nullptr))
        closing.Hide();
      BlockBrowsing(command_open_);
      Layout();
      return;
    }
    if (!window_ || prompt_)
      return;
    prompt_ = token;
    command_->Dismiss(false);
    BlockBrowsing(true);
    Layout();
    ContentDialog dialog;
    dialog.XamlRoot(root_.XamlRoot());
    dialog.RequestedTheme(root_.RequestedTheme());
    dialog.Title(box_value(reload ? L"Reload this private page?"
                                  : L"Leave this private page?"));
    dialog.Content(box_value(L"Changes you made may not be saved."));
    dialog.PrimaryButtonText(reload ? L"Reload" : L"Leave Page");
    dialog.CloseButtonText(L"Stay on Page");
    dialog.DefaultButton(ContentDialogButton::Close);
    dialog_ = dialog;
    try {
      auto operation = dialog.ShowAsync();
      operation.Completed([weak = weak_from_this(), token](const auto& complete,
                                                           const auto status) {
        if (auto self = weak.lock()) {
          const bool allow =
              status == Windows::Foundation::AsyncStatus::Completed &&
              complete.GetResults() == ContentDialogResult::Primary;
          self->FinishPrompt(token, allow);
        }
      });
    } catch (const hresult_error&) {
      FinishPrompt(token, false);
    }
  }

 private:
  static LRESULT CALLBACK WindowSubclass(HWND hwnd,
                                         UINT message,
                                         WPARAM wparam,
                                         LPARAM lparam,
                                         UINT_PTR id,
                                         DWORD_PTR state) {
    auto* window = reinterpret_cast<PrivateWindow*>(state);
    if (message == WM_SETTINGCHANGE || message == WM_THEMECHANGED)
      window->ApplyTheme();
    if (message == WM_NCDESTROY)
      RemoveWindowSubclass(hwnd, WindowSubclass, id);
    return DefSubclassProc(hwnd, message, wparam, lparam);
  }

  Button Control(const wchar_t* glyph, const wchar_t* name, Action action) {
    auto button = style_.MakeButton(name, true);
    button.Content(Glyph(glyph));
    button.Click([this, action](auto&&, auto&&) { Send(action); });
    return button;
  }

  void Build(bool right) {
    right_ = right;
    using Windows::System::VirtualKey;
    using Windows::System::VirtualKeyModifiers;
    root_.Children().Append(browsing_);
    browsing_.ColumnDefinitions().Append(leading_);
    browsing_.ColumnDefinitions().Append(trailing_);
    browsing_.RowDefinitions().Append(header_row_);
    browsing_.RowDefinitions().Append(RowDefinition());
    header_row_.Height({appearance::kSidebarHeaderHeight, GridUnitType::Pixel});

    StackPanel heading_controls;
    heading_controls.Orientation(Orientation::Horizontal);
    heading_controls.Margin({10, 4, 10, 0});
    heading_controls.Spacing(4);
    heading_controls.VerticalAlignment(VerticalAlignment::Center);
    heading_controls.Children().Append(
        Control(L"\uE700", L"Toggle Sidebar (Ctrl+S)", Action::kToggleSidebar));
    back_ = Control(L"\uE72B", L"Back", Action::kBack);
    forward_ = Control(L"\uE72A", L"Forward", Action::kForward);
    reload_ = Control(L"\uE72C", L"Reload", Action::kReload);
    for (const auto& button : {back_, forward_, reload_})
      heading_controls.Children().Append(button);
    Grid::SetColumnSpan(heading_controls, 2);
    heading_controls.HorizontalAlignment(right ? HorizontalAlignment::Right
                                               : HorizontalAlignment::Left);
    browsing_.Children().Append(heading_controls);

    sidebar_.Margin({10, 4, 10, 8});
    sidebar_.Spacing(8);
    Grid::SetColumn(sidebar_, right ? 1 : 0);
    Grid::SetRow(sidebar_, 1);
    browsing_.Children().Append(sidebar_);
    address_.Control().Click(
        [this](auto&&, auto&&) { Send(Action::kLocation); });
    sidebar_.Children().Append(address_.Root());
    TextBlock heading;
    heading.Text(L"Private Browsing");
    heading.FontSize(12);
    heading.FontWeight(Windows::UI::Text::FontWeight{600});
    heading.Foreground(style_.secondary());
    heading.Margin({8, 5, 0, 0});
    Automation::AutomationProperties::SetHeadingLevel(
        heading, Automation::Peers::AutomationHeadingLevel::Level1);
    sidebar_.Children().Append(heading);
    tab_ = style_.MakeButton(L"Private tab");
    tab_.HorizontalAlignment(HorizontalAlignment::Stretch);
    tab_.HorizontalContentAlignment(HorizontalAlignment::Left);
    tab_.Height(appearance::kTabRowHeight);
    tab_.Background(style_.selected());
    Automation::AutomationProperties::SetItemStatus(tab_, L"Selected");
    tab_.Click([this](auto&&, auto&&) { Send(Action::kSelect); });
    sidebar_.Children().Append(tab_);

    Grid page;
    Grid::SetColumn(page, right ? 0 : 1);
    Grid::SetRow(page, 1);
    browsing_.Children().Append(page);
    empty_.HorizontalAlignment(HorizontalAlignment::Center);
    empty_.VerticalAlignment(VerticalAlignment::Center);
    empty_.Spacing(16);
    empty_.Margin({12, 12, 12, 12});
    auto globe = Glyph(L"\uE774", 30);
    globe.Foreground(style_.secondary());
    empty_.Children().Append(globe);
    TextBlock title;
    title.Text(L"Private Browsing");
    title.FontSize(17);
    title.Foreground(style_.primary());
    title.TextAlignment(TextAlignment::Center);
    empty_.Children().Append(title);
    TextBlock explanation;
    explanation.Text(
        L"Cookies and browsing activity are cleared when this window closes.");
    explanation.FontSize(12);
    explanation.TextAlignment(TextAlignment::Center);
    explanation.TextWrapping(TextWrapping::Wrap);
    explanation.Foreground(style_.secondary());
    empty_.Children().Append(explanation);
    search_ = style_.MakeButton(L"Search or enter a URL");
    search_.Content(box_value(L"Search or enter a URL"));
    search_.HorizontalAlignment(HorizontalAlignment::Center);
    search_.Click([this](auto&&, auto&&) { Send(Action::kNewTab); });
    empty_.Children().Append(search_);
    page.Children().Append(empty_);
    status_.Foreground(style_.primary());
    status_.IsHitTestVisible(false);
    status_.Margin({8, 4, 8, 0});
    status_.TextWrapping(TextWrapping::Wrap);
    Automation::AutomationProperties::SetLiveSetting(
        status_, Automation::Peers::AutomationLiveSetting::Polite);
    sidebar_.Children().Append(status_);

    command_ = std::make_unique<CommandBar>(
        callbacks_.browser, style_,
        [this](bool shown, bool restore_focus) {
          command_open_ = shown;
          BlockBrowsing(shown || prompt_);
          Layout();
          if (!shown && restore_focus && !prompt_) {
            if (mounted_)
              Send(Action::kSelect);
            else
              search_.Focus(FocusState::Programmatic);
          }
        },
        key_.window);
    root_.Children().Append(command_->Root());
    Shortcut(VirtualKey::T, VirtualKeyModifiers::Control, Action::kNewTab);
    Shortcut(VirtualKey::L, VirtualKeyModifiers::Control, Action::kLocation);
    Shortcut(VirtualKey::W, VirtualKeyModifiers::Control, Action::kClose);
    Shortcut(VirtualKey::R, VirtualKeyModifiers::Control, Action::kReload);
    Shortcut(VirtualKey::S, VirtualKeyModifiers::Control,
             Action::kToggleSidebar);
    Shortcut(VirtualKey::N,
             VirtualKeyModifiers::Control | VirtualKeyModifiers::Shift,
             Action::kSelect);
    Update({L"", L"Search or enter a URL", L"", false, false, false, false,
            false});
    ApplyTheme();
  }

  void Shortcut(Windows::System::VirtualKey key,
                Windows::System::VirtualKeyModifiers modifiers,
                Action action) {
    Input::KeyboardAccelerator shortcut;
    shortcut.Key(key);
    shortcut.Modifiers(modifiers);
    shortcut.Invoked([this, action](auto&&, const auto& args) {
      if (prompt_ || (command_ && command_->composing()))
        return;
      Send(action);
      args.Handled(true);
    });
    root_.KeyboardAccelerators().Append(shortcut);
  }

  void Send(Action action) {
    if (key_.window)
      callbacks_.browser.action(callbacks_.browser.context, action, 0);
  }

  void Layout() {
    if (!key_.window || !command_)
      return;
    RECT bounds{};
    if (!GetClientRect(key_.window, &bounds))
      return;
    const auto dpi = std::max(96u, GetDpiForWindow(key_.window));
    const double scale = dpi / 96.0;
    const auto sidebar =
        sidebar_visible_
            ? std::min<double>(appearance::kSidebarWidth,
                               std::max(0.0, bounds.right / scale - 240))
            : 0.0;
    (right_ ? trailing_ : leading_).Width({sidebar, GridUnitType::Pixel});
    (right_ ? leading_ : trailing_).Width({1, GridUnitType::Star});
    sidebar_.Visibility(sidebar > 0 ? Visibility::Visible
                                    : Visibility::Collapsed);
    const int rail = static_cast<int>(std::lround(sidebar * scale));
    const int top = MulDiv(appearance::kSidebarHeaderHeight, dpi, 96);
    command_->Resize(bounds.right / scale, bounds.bottom / scale);
    command_->RepositionScrim();
    callbacks_.browser.layout(
        callbacks_.browser.context, right_ ? 0 : rail, top,
        std::max(0, static_cast<int>(bounds.right) - rail),
        std::max(0, static_cast<int>(bounds.bottom) - top),
        mounted_ && !prompt_ && !command_open_);
  }

  void ApplyTheme() {
    using namespace Windows::UI::ViewManagement;
    const bool high_contrast = access_.HighContrast();
    root_.RequestedTheme(high_contrast ? ElementTheme::Default
                                       : ElementTheme::Dark);
    const auto foreground = high_contrast
                                ? colors_.GetColorValue(UIColorType::Foreground)
                                : Windows::UI::Color{255, 245, 247, 250};
    const auto background = high_contrast
                                ? colors_.GetColorValue(UIColorType::Background)
                                : Color(appearance::kPrivateBackground);
    root_.Background(Brush(background));
    style_.Apply(foreground, high_contrast);
    if (command_)
      command_->ApplyTheme(high_contrast ? background
                                         : Windows::UI::Color{255, 26, 30, 38});
    if (dialog_)
      dialog_.RequestedTheme(root_.RequestedTheme());
  }

  void FinishPrompt(uint64_t token, bool allow) {
    if (!key_.window || prompt_ != token)
      return;
    dialog_ = nullptr;
    BlockBrowsing(command_open_);
    prompt_ = 0;
    callbacks_.unload_result(callbacks_.browser.context, key_, token, allow);
    Layout();
  }

  void BlockBrowsing(bool blocked) {
    browsing_.IsHitTestVisible(!blocked && !close_queued_);
    browsing_.TabFocusNavigation(blocked
                                     ? Input::KeyboardNavigationMode::Cycle
                                     : Input::KeyboardNavigationMode::Local);
    Automation::AutomationProperties::SetAccessibilityView(
        browsing_, blocked ? Automation::Peers::AccessibilityView::Raw
                           : Automation::Peers::AccessibilityView::Content);
  }

  void OnClosed() {
    const auto key = std::exchange(key_, {});
    if (key.window)
      RemoveWindowSubclass(key.window, WindowSubclass, 1);
    if (command_)
      command_->Close();
    window_ = nullptr;
    if (key.window) {
      retire_();
      callbacks_.closed(callbacks_.browser.context, key, return_focus_);
    }
  }

  const PrivateWindowCallbacks callbacks_;
  const std::function<void()> retire_;
  Window window_{nullptr};
  PrivateWindowKey key_{};
  Grid root_, browsing_;
  ColumnDefinition leading_, trailing_;
  RowDefinition header_row_;
  StackPanel sidebar_, empty_;
  SidebarStyle style_;
  AddressBar address_;
  TextBlock status_;
  Button back_{nullptr}, forward_{nullptr}, reload_{nullptr}, tab_{nullptr};
  Button search_{nullptr};
  ContentDialog dialog_{nullptr};
  Windows::UI::ViewManagement::AccessibilitySettings access_;
  Windows::UI::ViewManagement::UISettings colors_;
  std::unique_ptr<CommandBar> command_;
  uint64_t prompt_ = 0;
  bool mounted_ = false;
  bool right_ = false;
  bool command_open_ = false;
  bool sidebar_visible_ = true;
  bool close_queued_ = false;
  bool close_request_queued_ = false;
  bool return_focus_ = false;
};

}  // namespace aven::winui

#endif
