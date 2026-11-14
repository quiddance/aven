#ifndef AVEN_WINDOWS_WINUI_GLANCE_WINDOW_H_
#define AVEN_WINDOWS_WINUI_GLANCE_WINDOW_H_

#include <algorithm>
#include <functional>
#include <memory>
#include <string>
#include <utility>

#include <commctrl.h>
#include <microsoft.ui.xaml.window.h>

#include "../chromium/glance_bridge.h"
#include "AddressBar.h"

namespace aven::winui {

class GlanceWindow : public std::enable_shared_from_this<GlanceWindow> {
 public:
  GlanceWindow(GlanceCallbacks callbacks,
               std::function<void(void*, GlanceKey, bool)> closed)
      : callbacks_(callbacks), closed_(std::move(closed)), address_(style_) {}

  ~GlanceWindow() {
    if (window_)
      window_.Close();
  }

  bool Open(HWND owner, uint64_t generation, const wchar_t* profile) {
    window_ = Window();
    window_.Title(L"Glance — Aven");
    HWND hwnd = nullptr;
    check_hresult(window_.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    SetWindowLongPtrW(hwnd, GWLP_HWNDPARENT, reinterpret_cast<LONG_PTR>(owner));
    if (GetWindow(hwnd, GW_OWNER) != owner) {
      window_.Close();
      window_ = nullptr;
      return false;
    }
    key_ = {hwnd, generation};
    Build(profile);
    window_.Content(root_);
    const auto weak = weak_from_this();
    window_.SizeChanged([weak](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->Layout();
    });
    window_.Activated([weak](auto&&, const WindowActivatedEventArgs& args) {
      if (auto self = weak.lock();
          self && self->editing_ &&
          args.WindowActivationState() != WindowActivationState::Deactivated) {
        self->edit_.Focus(FocusState::Programmatic);
      }
    });
    window_.AppWindow().Closing([weak](auto&&, const auto& args) {
      if (auto self = weak.lock(); self && !self->closing_) {
        args.Cancel(true);
        self->window_.DispatcherQueue().TryEnqueue([weak] {
          if (auto window = weak.lock(); window && !window->closing_)
            window->Send(Action::kCloseWindow);
        });
      }
    });
    window_.Closed([weak](auto&&, auto&&) {
      if (auto self = weak.lock()) {
        const auto key = std::exchange(self->key_, {});
        self->window_ = nullptr;
        self->closed_(self->callbacks_.context, key, self->return_focus_);
      }
    });
    SetWindowSubclass(hwnd, MinimumSize, 1, 0);
    const auto dpi = std::max(96u, GetDpiForWindow(hwnd));
    MONITORINFO monitor{sizeof(monitor)};
    if (GetMonitorInfoW(MonitorFromWindow(owner, MONITOR_DEFAULTTONEAREST),
                        &monitor)) {
      const auto& rc = monitor.rcWork;
      const int width = std::min<int>(rc.right - rc.left, MulDiv(860, dpi, 96));
      const int height =
          std::min<int>(rc.bottom - rc.top, MulDiv(620, dpi, 96));
      window_.AppWindow().MoveAndResize(
          {rc.left + (rc.right - rc.left - width) / 2,
           rc.top + (rc.bottom - rc.top - height) / 2, width, height});
    }
    Activate();
    Layout();
    return true;
  }

  GlanceKey key() const { return key_; }

  void Activate() {
    if (!key_.window || closing_)
      return;
    if (IsIconic(key_.window))
      ShowWindow(key_.window, SW_RESTORE);
    window_.Activate();
    const auto foreground = GetForegroundWindow();
    const auto owner = GetWindow(key_.window, GW_OWNER);
    if (foreground && owner && foreground != key_.window &&
        GetWindowThreadProcessId(owner, nullptr) == GetCurrentThreadId() &&
        GetAncestor(foreground, GA_ROOTOWNER) == owner)
      SetActiveWindow(key_.window);
    if (editing_) {
      edit_.Focus(FocusState::Programmatic);
      window_.DispatcherQueue().TryEnqueue([weak = weak_from_this()] {
        const auto self = weak.lock();
        if (!self || !self->editing_ || self->closing_ || !self->key_)
          return;
        const auto foreground = GetForegroundWindow();
        const auto owner = GetWindow(self->key_.window, GW_OWNER);
        if (foreground && owner && foreground != self->key_.window &&
            GetWindowThreadProcessId(owner, nullptr) == GetCurrentThreadId() &&
            GetAncestor(foreground, GA_ROOTOWNER) == owner) {
          SetActiveWindow(self->key_.window);
        }
        if (GetForegroundWindow() != self->key_.window)
          return;
        self->edit_.Focus(FocusState::Programmatic);
      });
    }
  }

  void Close() {
    if (!window_ || closing_)
      return;
    closing_ = window_.DispatcherQueue().TryEnqueue([weak = weak_from_this()] {
      if (auto self = weak.lock(); self && self->window_) {
        const auto closing = self->window_;
        const auto hwnd = self->key_.window;
        const auto foreground = GetForegroundWindow();
        self->return_focus_ =
            foreground == hwnd ||
            (foreground && GetWindow(foreground, GW_OWNER) == hwnd);
        const auto owner = GetWindow(hwnd, GW_OWNER);
        if (self->return_focus_ && owner && IsWindowVisible(owner) &&
            !IsIconic(owner) &&
            GetWindowThreadProcessId(owner, nullptr) == GetCurrentThreadId())
          SetActiveWindow(owner);
        closing.Close();
      }
    });
  }

  void Edit() { EditAddress(); }

  void Update(GlancePage page) {
    address_text_ = page.address;
    committed_ = page.committed;
    address_.Update(address_text_.empty() ? hstring(L"Search or Enter URL…")
                                          : hstring(address_text_),
                    page.insecure);
    status_.Text(page.status);
    status_.Visibility(*page.status ? Visibility::Visible
                                    : Visibility::Collapsed);
    ready_ = page.ready;
    back_.IsEnabled(page.back);
    forward_.IsEnabled(page.forward);
    reload_.IsEnabled(page.ready);
    Layout();
  }

  void Unload(uint64_t prompt, bool reload) {
    if (!prompt) {
      if (dialog_)
        dialog_.Hide();
      return;
    }
    if (dialog_ || !root_.XamlRoot()) {
      callbacks_.unload_result(callbacks_.context, key_, prompt, false);
      return;
    }
    prompt_ = prompt;
    header_.Visibility(Visibility::Collapsed);
    Layout();
    ContentDialog dialog;
    dialog.XamlRoot(root_.XamlRoot());
    dialog.Title(box_value(L"This page may have unsaved changes."));
    dialog.PrimaryButtonText(reload ? L"Reload" : L"Leave Page");
    dialog.CloseButtonText(L"Stay on Page");
    dialog.DefaultButton(ContentDialogButton::Close);
    dialog_ = dialog;
    try {
      auto result = dialog.ShowAsync();
      result.Completed([weak = weak_from_this(), prompt](const auto& action,
                                                         auto status) {
        const auto self = weak.lock();
        if (self && self->prompt_ == prompt)
          self->FinishPrompt(
              prompt, status == Windows::Foundation::AsyncStatus::Completed &&
                          action.GetResults() == ContentDialogResult::Primary);
      });
    } catch (const hresult_error&) {
      FinishPrompt(prompt, false);
    }
  }

 private:
  static constexpr int kHeaderHeight = 40;

  static LRESULT CALLBACK MinimumSize(HWND hwnd,
                                      UINT event,
                                      WPARAM first,
                                      LPARAM second,
                                      UINT_PTR id,
                                      DWORD_PTR) {
    const auto result = DefSubclassProc(hwnd, event, first, second);
    if (event == WM_GETMINMAXINFO) {
      auto* limits = reinterpret_cast<MINMAXINFO*>(second);
      const auto dpi = std::max(96u, GetDpiForWindow(hwnd));
      limits->ptMinTrackSize = {MulDiv(480, dpi, 96), MulDiv(360, dpi, 96)};
    } else if (event == WM_NCDESTROY) {
      RemoveWindowSubclass(hwnd, MinimumSize, id);
    }
    return result;
  }

  void Send(Action action) {
    callbacks_.action(callbacks_.context, key_, action);
  }

  Button Navigation(const wchar_t* name, const wchar_t* glyph, Action action) {
    auto button = style_.MakeButton(name, true);
    button.Content(Glyph(glyph));
    button.IsEnabled(false);
    button.Click([this, action](auto&&, auto&&) { Send(action); });
    return button;
  }

  void Build(const wchar_t* profile) {
    using namespace Microsoft::UI::Xaml::Input;
    using namespace Windows::System;
    const auto foreground = colors_.GetColorValue(
        Windows::UI::ViewManagement::UIColorType::Foreground);
    const auto background = colors_.GetColorValue(
        Windows::UI::ViewManagement::UIColorType::Background);
    style_.Apply(foreground, access_.HighContrast());
    root_.Background(Brush(background));
    header_.Height(kHeaderHeight);
    header_.VerticalAlignment(VerticalAlignment::Top);
    header_.Padding({12, 0, 12, 0});
    StackPanel controls;
    controls.Orientation(Orientation::Horizontal);
    controls.Spacing(4);
    controls.VerticalAlignment(VerticalAlignment::Center);
    TextBlock identifier;
    identifier.Text(profile);
    identifier.Foreground(style_.primary());
    identifier.MaxWidth(120);
    identifier.TextTrimming(TextTrimming::CharacterEllipsis);
    identifier.VerticalAlignment(VerticalAlignment::Center);
    identifier.Margin({0, 0, 8, 0});
    Name(identifier, hstring(std::wstring(L"Profile: ") + profile));
    controls.Children().Append(identifier);
    back_ = Navigation(L"Back", L"\uE72B", Action::kBack);
    forward_ = Navigation(L"Forward", L"\uE72A", Action::kForward);
    reload_ = Navigation(L"Reload", L"\uE72C", Action::kReload);
    for (const auto& button : {back_, forward_, reload_})
      controls.Children().Append(button);
    ColumnDefinition leading, content;
    leading.Width({1, GridUnitType::Auto});
    header_.ColumnDefinitions().Append(leading);
    header_.ColumnDefinitions().Append(content);
    header_.Children().Append(controls);
    Grid location;
    location.Margin({8, 0, 0, 0});
    location.VerticalAlignment(VerticalAlignment::Center);
    address_.Control().Click([this](auto&&, auto&&) { EditAddress(); });
    location.Children().Append(address_.Root());
    Name(edit_, L"Glance address");
    edit_.PlaceholderText(L"Search or Enter URL…");
    edit_.MaxLength(8192);
    edit_.Loaded([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock(); self && self->editing_ &&
                                   GetForegroundWindow() == self->key_.window) {
        self->edit_.Focus(FocusState::Programmatic);
      }
    });
    edit_.TextCompositionStarted([this](auto&&, auto&&) { composing_ = true; });
    edit_.TextCompositionEnded([this](auto&&, auto&&) { composing_ = false; });
    edit_.PreviewKeyDown([this](auto&&, const KeyRoutedEventArgs& event) {
      if (prompt_ || composing_)
        return;
      if (event.Key() == VirtualKey::Enter) {
        event.Handled(true);
        if (callbacks_.navigate(callbacks_.context, key_, edit_.Text().c_str()))
          FinishEditing();
      } else if (event.Key() == VirtualKey::Escape && ready_) {
        event.Handled(true);
        FinishEditing();
      }
    });
    location.Children().Append(edit_);
    Grid::SetColumn(location, 1);
    header_.Children().Append(location);
    root_.Children().Append(header_);
    status_.Foreground(style_.secondary());
    status_.FontSize(15);
    status_.Text(L"Search or enter a URL.");
    Automation::AutomationProperties::SetLiveSetting(
        status_, Automation::Peers::AutomationLiveSetting::Polite);
    status_.HorizontalAlignment(HorizontalAlignment::Stretch);
    status_.VerticalAlignment(VerticalAlignment::Top);
    status_.TextAlignment(TextAlignment::Center);
    status_.TextWrapping(TextWrapping::Wrap);
    status_.Margin({16, kHeaderHeight, 16, 0});
    root_.Children().Append(status_);
    const auto shortcut = [this](VirtualKey key, auto invoke) {
      KeyboardAccelerator accelerator;
      accelerator.Key(key);
      accelerator.Modifiers(VirtualKeyModifiers::Control);
      accelerator.Invoked([this, invoke](auto&&, const auto& event) {
        if (!prompt_)
          invoke();
        event.Handled(true);
      });
      root_.KeyboardAccelerators().Append(accelerator);
    };
    shortcut(VirtualKey::L, [this] { EditAddress(); });
    shortcut(VirtualKey::W, [this] { Send(Action::kCloseWindow); });
    shortcut(VirtualKey::R, [this] { Send(Action::kReload); });
    EditAddress();
  }

  void EditAddress() {
    editing_ = true;
    edit_.Text(committed_);
    address_.Root().Visibility(Visibility::Collapsed);
    edit_.Visibility(Visibility::Visible);
    edit_.Focus(FocusState::Programmatic);
    edit_.SelectAll();
  }

  void FinishEditing() {
    editing_ = false;
    edit_.Visibility(Visibility::Collapsed);
    address_.Root().Visibility(Visibility::Visible);
    Send(Action::kDismiss);
  }

  void Layout() {
    if (!key_.window)
      return;
    RECT bounds{};
    if (!GetClientRect(key_.window, &bounds))
      return;
    const auto dpi = std::max(96u, GetDpiForWindow(key_.window));
    const int top =
        MulDiv(kHeaderHeight + (status_.Text().empty() ? 0 : 24), dpi, 96);
    callbacks_.layout(callbacks_.context, key_, 0, top, bounds.right,
                      std::max(0L, bounds.bottom - top), ready_ && !prompt_);
  }

  void FinishPrompt(uint64_t prompt, bool allow) {
    dialog_ = nullptr;
    prompt_ = 0;
    header_.Visibility(Visibility::Visible);
    callbacks_.unload_result(callbacks_.context, key_, prompt, allow);
    Layout();
  }

  GlanceCallbacks callbacks_;
  std::function<void(void*, GlanceKey, bool)> closed_;
  GlanceKey key_;
  Window window_{nullptr};
  Grid root_, header_;
  SidebarStyle style_;
  AddressBar address_;
  TextBox edit_;
  TextBlock status_;
  Button back_{nullptr}, forward_{nullptr}, reload_{nullptr};
  ContentDialog dialog_{nullptr};
  Windows::UI::ViewManagement::UISettings colors_;
  Windows::UI::ViewManagement::AccessibilitySettings access_;
  std::wstring address_text_, committed_;
  uint64_t prompt_ = 0;
  bool editing_ = true;
  bool composing_ = false;
  bool ready_ = false;
  bool closing_ = false;
  bool return_focus_ = false;
};

}  // namespace aven::winui

#endif
