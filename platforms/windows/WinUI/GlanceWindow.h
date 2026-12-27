#ifndef AVEN_WINDOWS_WINUI_GLANCE_WINDOW_H_
#define AVEN_WINDOWS_WINUI_GLANCE_WINDOW_H_

#include "AvenPrompt.h"
#include "../../desktop/chromium/prepared_close.h"

#include <algorithm>
#include <cmath>
#include <functional>
#include <memory>
#include <limits>
#include <string>
#include <string_view>
#include <type_traits>
#include <utility>
#include <vector>

#include <commctrl.h>
#include <microsoft.ui.xaml.window.h>
#include <winrt/Microsoft.UI.Input.h>
#include <winrt/Microsoft.UI.Xaml.Markup.h>

#include "../chromium/glance_bridge.h"
#include "AppIcon.h"
#include "AddressBar.h"
#include "CommandScrim.h"
#include "GlancePermission.h"
#include "ShortcutUi.h"
#include "WebsiteFullscreen.h"
#include "PassiveBackdrop.h"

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
    SetAppIcon(window_.AppWindow());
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
    winui::AvenPrompt::Decorate(dialog, PromptKind::kDestructive);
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
    root_.KeyboardAcceleratorPlacementMode(
        Input::KeyboardAcceleratorPlacementMode::Hidden);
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

// UI/controller lease and copied presentation only; Core owns browsing policy.
class PinnedGlanceState {
 public:
  struct Target {
    std::string id;
    std::wstring name;
    bool enabled;
    bool operator==(const Target&) const = default;
  };
  explicit PinnedGlanceState(PinnedGlanceCallbacks callbacks)
      : callbacks_(callbacks) {}
  ~PinnedGlanceState() { Retire(); }
  PinnedGlanceState(const PinnedGlanceState&) = delete;
  PinnedGlanceState& operator=(const PinnedGlanceState&) = delete;

  bool Acquire() {
    if (held_ || retired_ || callbacks_.version != kPinnedGlanceUiVersion ||
        callbacks_.size != sizeof(PinnedGlanceCallbacks) ||
        !callbacks_.context || !callbacks_.retain || !callbacks_.release ||
        !callbacks_.action || !callbacks_.navigate || !callbacks_.layout ||
        !callbacks_.prompt_result || !callbacks_.retired)
      return false;
    held_ = callbacks_.retain(callbacks_.context);
    return held_;
  }

  bool Publish(PinnedGlanceKey key, bool ownerless = false) {
    if (!held_ || retired_ || retiring_ || key_.generation ||
        (ownerless ? key.owner != nullptr : !key.owner) ||
        !key.window || !key.generation)
      return false;
    key_ = key;
    ownerless_ = ownerless;
    return true;
  }
  PinnedGlanceKey key() const { return key_; }
  bool ownerless() const { return ownerless_; }
  bool Matches(void* controller, PinnedGlanceKey key) const {
    return held_ && !retired_ && key_.generation && key_ == key &&
           callbacks_.context == controller;
  }
  bool live() const { return held_ && !retired_ && key_.generation; }
  bool retiring() const { return retiring_; }
  uint64_t prompt() const { return prompt_; }
  bool CanInteract(HWND foreground,
                   bool visible,
                   bool enabled,
                   bool iconic,
                   bool captured,
                   bool modal,
                   bool allow_busy = false) const {
    return live() && !retiring_ && !prompt_ && (!busy || allow_busy) &&
           foreground == key_.window && visible && enabled && !iconic &&
           !captured && !modal;
  }

  bool Update(const PinnedGlanceDisplay* display) {
    if (!held_ || retired_ || retiring_ || !display ||
        display->version != kPinnedGlanceUiVersion ||
        display->size != sizeof(PinnedGlanceDisplay) ||
        display->target_count > 4096 ||
        (display->target_count && !display->targets))
      return false;
    std::vector<Target> copied;
    for (size_t i = 0; i < display->target_count; ++i) {
      const auto& target = display->targets[i];
      if (!target.id || !*target.id || !target.name ||
          std::any_of(copied.begin(), copied.end(),
                      [&](const auto& row) { return row.id == target.id; }))
        return false;
      copied.push_back({target.id, target.name, target.enabled});
    }
    const std::string selected =
        display->selected_space ? display->selected_space : "";
    if (!selected.empty() &&
        std::none_of(copied.begin(), copied.end(),
                     [&](const auto& row) { return row.id == selected; }))
      return false;
    const auto text = [](const wchar_t* value) {
      return std::wstring(value ? value : L"");
    };
    auto profile_text = text(display->profile),
         address_text = text(display->address),
         committed_text = text(display->committed),
         status_text = text(display->status),
         address_key = text(display->address_shortcut),
         promote_key = text(display->promote_shortcut),
         reload_key = text(display->reload_shortcut),
         close_key = text(display->close_shortcut);
    auto selected_copy = selected;
    if (committed != committed_text || selected_space != selected ||
        promote != display->can_promote || targets != copied)
      ++promotion_revision;
    profile = std::move(profile_text);
    address = std::move(address_text);
    committed = std::move(committed_text);
    status = std::move(status_text);
    address_shortcut = std::move(address_key);
    promote_shortcut = std::move(promote_key);
    reload_shortcut = std::move(reload_key);
    close_shortcut = std::move(close_key);
    selected_space = std::move(selected_copy);
    targets = std::move(copied);
    insecure = display->insecure;
    ready = display->page_ready;
    back = display->can_back;
    forward = display->can_forward;
    reload = display->can_reload;
    edit = display->can_edit;
    promote = display->can_promote;
    busy = display->busy;
    return true;
  }

  bool Send(PinnedGlanceAction action, const std::string& space = {}) {
    if (!live() || retiring_ || prompt_)
      return false;
    const auto callbacks = callbacks_;
    const auto key = key_;
    const auto copied = space;
    return callbacks.action(callbacks.context, key, action, copied.c_str());
  }
  bool Navigate(const std::wstring& text) {
    if (!live() || retiring_ || prompt_ || busy || !edit)
      return false;
    const auto callbacks = callbacks_;
    const auto key = key_;
    const auto copied = text;
    return callbacks.navigate(callbacks.context, key, copied.c_str());
  }
  void Layout(RECT bounds, bool visible) {
    if (live() && !retiring_) {
      const auto callbacks = callbacks_;
      callbacks.layout(callbacks.context, key_, bounds, visible);
    }
  }
  bool BeginPrompt(uint64_t prompt) {
    if (!live() || retiring_ || prompt_ || !prompt)
      return false;
    prompt_ = prompt;
    return true;
  }
  bool FinishPrompt(uint64_t prompt, bool allow) {
    if (!live() || retiring_ || !prompt || prompt_ != prompt)
      return false;
    prompt_ = 0;
    const auto callbacks = callbacks_;
    callbacks.prompt_result(callbacks.context, key_, prompt, allow);
    return true;
  }
  bool BeginRetire() {
    if (!held_ || retired_)
      return false;
    retiring_ = true;
    prompt_ = 0;
    return true;
  }
  void Retire() {
    if (!held_ || retired_)
      return;
    const auto callbacks = callbacks_;
    const auto key = std::exchange(key_, {});
    retired_ = true;
    retiring_ = true;
    prompt_ = 0;
    held_ = false;
    callbacks_ = {};
    if (key.generation)
      callbacks.retired(callbacks.context, key);
    callbacks.release(callbacks.context);
  }

  std::wstring profile, address, committed, status, address_shortcut,
      promote_shortcut, reload_shortcut, close_shortcut;
  std::string selected_space;
  std::vector<Target> targets;
  uint64_t promotion_revision = 0;
  bool insecure = false, ready = false, back = false, forward = false,
       reload = false, edit = false, promote = false, busy = false;

 private:
  PinnedGlanceCallbacks callbacks_;
  PinnedGlanceKey key_{};
  uint64_t prompt_ = 0;
  bool ownerless_ = false;
  bool held_ = false, retiring_ = false, retired_ = false;
};

class PinnedGlanceWindow
    : public std::enable_shared_from_this<PinnedGlanceWindow> {
 public:
  PinnedGlanceWindow(PinnedGlanceCallbacks callbacks,
                     std::function<bool()> can_activate,
                     std::function<void(PinnedGlanceKey)> remove)
      : state_(callbacks),
        can_activate_(std::move(can_activate)),
        remove_(std::move(remove)),
        address_(style_) {}
  ~PinnedGlanceWindow() {
    if (opening_key_.window)
      RemoveWindowSubclass(opening_key_.window, Subclass, 2);
    RestoreSiteRegion();
    page_backdrop_.Close();
    if (window_) {
      state_.BeginRetire();
      try {
        window_.Close();
      } catch (const hresult_error&) {
      }
    }
  }

  bool Open(HWND owner,
            uint64_t generation,
            const PinnedGlanceDisplay* display,
            bool initial_editing,
            bool ownerless = false) {
    // Show may be queued. Retain the initiating foreground before creating
    // XAML controls, invoking callbacks or yielding to another application.
    opening_foreground_ = GetForegroundWindow();
    if ((ownerless ? owner != nullptr : !owner) || !state_.Acquire() ||
        !state_.Update(display))
      return false;
    window_ = Window();
    window_.Title(L"Glance — Aven");
    SetAppIcon(window_.AppWindow());
    HWND hwnd = nullptr;
    check_hresult(window_.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    // Independent top-level lifetime; the regular owner is only a label/key.
    if (!hwnd || GetWindow(hwnd, GW_OWNER))
      return false;
    opening_key_ = {owner, hwnd, generation};
    ownerless_ = ownerless;
    editing_ = initial_editing;
    Build();
    window_.Content(root_);
    InstallTitleBar();
    Theme();
    UpdateTitleMetrics();
    page_backdrop_.Open(hwnd, backdrop_);
    const auto weak = weak_from_this();
    window_.SizeChanged([weak](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->Layout();
    });
    window_.Activated([weak](auto&&, const auto& args) {
      if (args.WindowActivationState() == WindowActivationState::Deactivated) {
        if (auto self = weak.lock())
          self->website_.Exit();
      }
    });
    window_.AppWindow().Closing([weak](auto&&, const auto& args) {
      if (auto self = weak.lock(); self && !self->state_.retiring()) {
        args.Cancel(true);
        self->website_.Exit();
        if (self->window_)
          self->QueueClose();
      }
    });
    window_.Closed([weak](auto&&, auto&&) {
      if (auto self = weak.lock()) {
        const auto key = self->state_.key();
        self->website_.Exit();
        self->RestoreSiteRegion();
        self->page_backdrop_.Close();
        self->title_input_ = nullptr;
        self->window_ = nullptr;
        self->remove_(key);
        self->state_.Retire();
      }
    });
    root_.ActualThemeChanged([weak](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->Theme();
    });
    root_.Loaded([weak](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->FocusOnLoad();
    });
    header_.LayoutUpdated([weak](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->UpdateTitleRegions();
    });
    status_.SizeChanged([weak](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->Layout();
    });
    if (!SetWindowSubclass(hwnd, Subclass, 2,
                           reinterpret_cast<DWORD_PTR>(this)))
      return false;
    const auto dpi = std::max(96u, GetDpiForWindow(hwnd));
    MONITORINFO monitor{sizeof(monitor)};
    if (GetMonitorInfoW(MonitorFromWindow(owner ? owner : GetForegroundWindow(),
                                          MONITOR_DEFAULTTONEAREST),
                        &monitor)) {
      const auto& bounds = monitor.rcWork;
      const int width =
          std::min<int>(bounds.right - bounds.left, MulDiv(860, dpi, 96));
      const int height =
          std::min<int>(bounds.bottom - bounds.top, MulDiv(620, dpi, 96));
      window_.AppWindow().MoveAndResize(
          {bounds.left + (bounds.right - bounds.left - width) / 2,
           bounds.top + (bounds.bottom - bounds.top - height) / 2, width,
           height});
    }
    return true;
  }

  bool SetApplicationQuit(PreparedCloseKey key, bool pending) {
    if (!key || (application_quit_key_ && application_quit_key_ != key) ||
        (pending && composing_))
      return false;
    if (pending)
      website_.Exit();
    application_quit_key_ = pending ? key : PreparedCloseKey{};
    root_.IsHitTestVisible(!pending);
    header_.IsHitTestVisible(!pending);
    edit_.IsReadOnly(pending);
    return true;
  }
  void ActivateApplicationQuit() {
    if (window_)
      window_.Activate();
  }
  bool ShowWebsite(ShortcutRouteKey key, const WebsiteFullscreenDisplay& data) {
    using Event = WebsiteFullscreenEvent;
    const PinnedGlanceKey target{key.parent, key.window, key.generation};
    if (key.scope != 2 || !window_ || !Matches(key.context, target))
      return false;
    const bool enter = data.event == Event::kEnter;
    const bool check = enter || data.event == Event::kCheck;
    if (!website_.Show(key, data, window_.AppWindow(), chrome_,
                       check && !close_queued_ && !application_quit_key_ &&
                           !editing_ && !composing_ && !dialog_ &&
                           !setting_region_ && region_site_ &&
                           PagePresented() && CanInteract()))
      return false;
    if (enter || data.event == Event::kExit) {
      Layout();
      if (!window_ || !Matches(key.context, target) ||
          (enter && (!website_ || !region_site_)))
        return false;
    }
    return true;
  }

  void BindBrowserShortcutRouting() {
    browser_shortcut_routing_ = true;
    DisableLegacyBrowserAccelerators(root_);
  }
  bool CanBrowserShortcut(std::string_view command) const {
    if (website_)
      return !application_quit_key_ && !close_queued_ &&
             GetForegroundWindow() == state_.key().window &&
             (command == "fullscreen" || command == "dismissFeature");
    return !application_quit_key_ && browser_shortcut_routing_ &&
           CanInteract(true) && !composing_ && !state_.prompt() &&
           (IsShortcutEditing(command) || !editing_ ||
            command == "openLocation" || command == "newTab" ||
            command == "glance" || command == "closeTab" ||
            command == "closeWindow" || command == "dismissFeature" ||
            command == "minimize" || command == "fullscreen");
  }
  bool PerformBrowserShortcut(std::string_view command) {
    if (!CanBrowserShortcut(command))
      return false;
    if (website_) {
      website_.Exit();
      return true;
    }
    if (IsShortcutEditing(command))
      return PerformShortcutEditing(root_, command);
    if (PerformShortcutWindow(window_.AppWindow(), command))
      return true;
    if (command == "openLocation")
      return Edit();
    if (command == "closeTab" || command == "closeWindow") {
      QueueClose();
      return true;
    }
    if (command == "dismissFeature") {
      if (editing_)
        FinishEditing();
      else
        QueueClose();
      return true;
    }
    return false;
  }

  PinnedGlanceKey OpeningKey() const { return opening_key_; }
  bool Publish() { return state_.Publish(opening_key_, ownerless_); }
  bool Ownerless() const { return state_.ownerless(); }
  bool Matches(void* controller, PinnedGlanceKey key) const {
    return state_.Matches(controller, key);
  }
  bool Update(const PinnedGlanceDisplay* display) {
    if (!state_.Update(display))
      return false;
    Render();
    Layout();
    return state_.live();
  }
  bool SetPermission(ShortcutRouteKey key,
                     const SitePermissionDisplay* display,
                     bool auto_open,
                     GlancePermissionCallback reply) {
    if (display && auto_open)
      website_.Exit();
    if (state_.retiring() || state_.busy || state_.prompt() ||
        quick_view_presented_ || editing_ || dialog_ || !window_)
      display = nullptr;
    return permission_.Update(key, display, auto_open, reply);
  }
  const SidebarStyle& QuickViewStyle() const { return style_; }
  Microsoft::UI::Xaml::XamlRoot QuickViewRoot() const {
    return root_.XamlRoot();
  }
  bool SetQuickViewPresented(bool presented) {
    if (!state_.live() || !window_)
      return false;
    quick_view_presented_ = presented;
    if (presented)
      permission_.Clear();
    header_.IsHitTestVisible(!presented);
    for (const auto& control :
         {DependencyObject(header_), DependencyObject(status_)})
      Automation::AutomationProperties::SetAccessibilityView(
          control, presented ? Automation::Peers::AccessibilityView::Raw
                             : Automation::Peers::AccessibilityView::Content);
    return true;
  }
  bool Viewport(RECT* bounds) const {
    if (!bounds || !state_.live() || !window_)
      return false;
    RECT client{};
    if (!GetClientRect(state_.key().window, &client))
      return false;
    if (website_) {
      *bounds = client;
      return client.right > 0 && client.bottom > 0;
    }
    const auto dpi = std::max(96u, GetDpiForWindow(state_.key().window));
    const int top = static_cast<int>(std::ceil(header_height_ * dpi / 96.0)) +
                    (state_.status.empty()
                         ? 0
                         : static_cast<int>(
                               std::ceil(status_.ActualHeight() * dpi / 96.0)));
    *bounds = {0, std::min<LONG>(top, client.bottom), client.right,
               client.bottom};
    return true;
  }
  bool Show(bool request_focus) {
    if (!state_.live() || !window_)
      return false;
    ownerless_activation_pending_ = false;
    explicit_focus_pending_ = false;
    const bool admitted = request_focus && OpeningForeground();
    // Loaded can run synchronously during Show or Layout. Arm focus only
    // after both have returned, and recheck the original foreground.
    window_.AppWindow().Show(false);
    Layout();
    if (!state_.live() || !window_)
      return false;
    if (!admitted || !OpeningForeground())
      return true;
    ownerless_activation_pending_ = ownerless_;
    explicit_focus_pending_ = !root_.IsLoaded();
    return explicit_focus_pending_ || Focus();
  }
  bool OpeningForeground() const {
    const HWND foreground = GetForegroundWindow();
    return foreground == opening_foreground_ ||
           foreground == state_.key().window;
  }
  void FocusOnLoad() {
    if (!std::exchange(explicit_focus_pending_, false))
      return;
    if (!OpeningForeground()) {
      ownerless_activation_pending_ = false;
      return;
    }
    Focus();
  }
  bool Focus() {
    const bool granted = std::exchange(ownerless_activation_pending_, false);
    if (!state_.live() || state_.retiring() || state_.prompt() || state_.busy ||
        !window_ || !root_.IsLoaded() || GetCapture())
      return false;
    const auto key = state_.key();
    const HWND foreground = GetForegroundWindow();
    const bool os_activation = ownerless_ && granted && can_activate_();
    if ((foreground != key.window && foreground != key.owner &&
         !os_activation) ||
        (foreground == key.owner && !can_activate_()) ||
        !IsWindowEnabled(key.window) || !PinnedGlancePopupsClear(key.window) ||
        GetForegroundWindow() != foreground)
      return false;
    if (IsIconic(key.window))
      ShowWindow(key.window, SW_RESTORE);
    if (!window_ || (GetForegroundWindow() != foreground &&
                     GetForegroundWindow() != key.window))
      return false;
    window_.Activate();
    // WinUI activation alone does not foreground a background application.
    // Use the external-entry grant on this Glance, never the regular window.
    if (os_activation && GetForegroundWindow() == foreground &&
        foreground != key.window && state_.live() && !state_.retiring() &&
        !state_.prompt() && !state_.busy && !GetCapture() && can_activate_() &&
        IsWindowEnabled(key.window) && PinnedGlancePopupsClear(key.window) &&
        GetForegroundWindow() == foreground)
      SetForegroundWindow(key.window);
    if (!CanInteract())
      return false;
    if (editing_) {
      if (!composing_)
        edit_.Focus(FocusState::Programmatic);
    } else if (state_.ready) {
      state_.Send(PinnedGlanceAction::kFocusPage);
    }
    return state_.live();
  }
  bool Edit() {
    if (!CanInteract() || !state_.edit || composing_)
      return false;
    editing_ = true;
    edit_.Text(state_.committed);
    edit_.Visibility(Visibility::Visible);
    edit_frame_.Visibility(Visibility::Visible);
    address_.Root().Visibility(Visibility::Collapsed);
    edit_.Focus(FocusState::Programmatic);
    edit_.SelectAll();
    return true;
  }
  bool Prompt(uint64_t prompt, bool reload) {
    if (!prompt) {
      if (!state_.prompt())
        return false;
      // Acknowledge only after ShowAsync closes the thread's current dialog.
      if (!std::exchange(prompt_cancelled_, true)) {
        const auto dialog = dialog_;
        if (dialog)
          dialog.Hide();
      }
      return true;
    }
    website_.Exit();
    if (!CanInteract(true) || dialog_ || !root_.XamlRoot() ||
        prompt_serial_ == std::numeric_limits<uint64_t>::max() ||
        !state_.BeginPrompt(prompt))
      return false;
    const auto serial = active_prompt_serial_ = ++prompt_serial_;
    prompt_cancelled_ = false;
    try {
      Render();
      Layout();
      if (!CurrentPrompt(prompt, serial) || !window_)
        return false;
      if (prompt_cancelled_) {
        CompletePrompt(prompt, serial, false);
        return true;
      }
      ContentDialog dialog;
      dialog.XamlRoot(root_.XamlRoot());
      dialog.Title(box_value(L"This page may have unsaved changes."));
      winui::AvenPrompt::Decorate(dialog, PromptKind::kDestructive);
      dialog.PrimaryButtonText(reload ? L"Reload" : L"Leave Page");
      dialog.CloseButtonText(L"Stay on Page");
      dialog.DefaultButton(ContentDialogButton::Close);
      if (!CurrentPrompt(prompt, serial))
        return false;
      if (prompt_cancelled_) {
        CompletePrompt(prompt, serial, false);
        return true;
      }
      dialog_ = dialog;
      auto result = dialog.ShowAsync();
      result.Completed([weak = weak_from_this(), prompt, serial](
                           const auto& complete, auto status) {
        if (auto self = weak.lock();
            self && self->CurrentPrompt(prompt, serial)) {
          bool allow = false;
          try {
            allow = status == Windows::Foundation::AsyncStatus::Completed &&
                    complete.GetResults() == ContentDialogResult::Primary;
          } catch (const hresult_error&) {
          }
          self->CompletePrompt(prompt, serial, allow);
        }
      });
    } catch (const hresult_error&) {
      CompletePrompt(prompt, serial, false);
      return false;
    }
    return true;
  }
  bool Retire() {
    website_.Exit();
    if (!window_ || !state_.BeginRetire())
      return false;
    RestoreSiteRegion();
    active_prompt_serial_ = 0;
    prompt_cancelled_ = false;
    auto dialog = std::exchange(dialog_, nullptr);
    if (dialog)
      dialog.Hide();
    // Closed clears window_ synchronously. Keep the WinUI window alive
    // until its own Close call has unwound.
    const auto closing = window_;
    closing.Close();
    return !state_.live();
  }

 private:
  bool CurrentPrompt(uint64_t prompt, uint64_t serial) const {
    return state_.live() && prompt && serial && state_.prompt() == prompt &&
           active_prompt_serial_ == serial;
  }
  void CompletePrompt(uint64_t prompt, uint64_t serial, bool allow) {
    if (!CurrentPrompt(prompt, serial))
      return;
    dialog_ = nullptr;
    active_prompt_serial_ = 0;
    const bool cancelled = std::exchange(prompt_cancelled_, false);
    state_.FinishPrompt(prompt, allow && !cancelled);
    if (state_.live() && prompt_serial_ == serial && !active_prompt_serial_) {
      Render();
      if (state_.live() && prompt_serial_ == serial && !active_prompt_serial_)
        Layout();
    }
  }
  bool CanInteract(bool allow_busy = false) const {
    const HWND hwnd = state_.key().window;
    return (!quick_view_presented_ || allow_busy) && root_.IsLoaded() &&
           state_.CanInteract(GetForegroundWindow(), IsWindowVisible(hwnd),
                              IsWindowEnabled(hwnd), IsIconic(hwnd),
                              GetCapture() != nullptr,
                              !PinnedGlancePopupsClear(hwnd), allow_busy);
  }
  void QueueClose() {
    if (close_queued_ || !state_.live() || state_.retiring())
      return;
    close_queued_ =
        window_.DispatcherQueue().TryEnqueue([weak = weak_from_this()] {
          if (auto self = weak.lock()) {
            self->close_queued_ = false;
            self->state_.Send(PinnedGlanceAction::kRequestClose);
          }
        });
  }
  void FinishEditing() {
    editing_ = false;
    edit_.Visibility(Visibility::Collapsed);
    edit_frame_.Visibility(Visibility::Collapsed);
    address_.Root().Visibility(Visibility::Visible);
    if (CanInteract() && state_.ready)
      state_.Send(PinnedGlanceAction::kFocusPage);
  }
  static constexpr double kHeaderHeight = kCaptionHeight;

  void UseSystemTitleBar() {
    using Microsoft::UI::Input::NonClientRegionKind;
    if (auto input = std::exchange(title_input_, nullptr)) {
      for (auto kind :
           {NonClientRegionKind::Caption, NonClientRegionKind::Passthrough}) {
        try {
          input.ClearRegionRects(kind);
        } catch (const hresult_error&) {
        }
      }
    }
    title_caption_ = {};
    title_regions_.clear();
    window_.AppWindow().TitleBar().ExtendsContentIntoTitleBar(false);
  }

  void InstallTitleBar() {
    using namespace Microsoft::UI::Windowing;
    try {
      const auto app = window_.AppWindow();
      const auto presenter = app.Presenter().as<OverlappedPresenter>();
      presenter.IsMinimizable(false);
      presenter.IsMaximizable(false);
      if (!AppWindowTitleBar::IsCustomizationSupported())
        return;
      title_input_ =
          Microsoft::UI::Input::InputNonClientPointerSource::GetForWindowId(
              app.Id());
      if (!title_input_)
        return;
      app.TitleBar().ExtendsContentIntoTitleBar(true);
      app.TitleBar().PreferredHeightOption(TitleBarHeightOption::Standard);
    } catch (const hresult_error&) {
      UseSystemTitleBar();
    }
  }

  void UpdateTitleMetrics() {
    double left = 0, right = 0;
    header_height_ = kHeaderHeight;
    if (title_input_) {
      try {
        const double scale =
            std::max(96u, GetDpiForWindow(opening_key_.window)) / 96.0;
        const auto title = window_.AppWindow().TitleBar();
        left = title.LeftInset() / scale;
        right = title.RightInset() / scale;
        header_height_ = std::max(header_height_, title.Height() / scale);
      } catch (const hresult_error&) {
        UseSystemTitleBar();
      }
    }
    header_.Height(header_height_);
    header_.Padding({left + 12, 0, right + 8, 0});
    status_.Margin({16, header_height_, 16, 0});
  }

  void UpdateTitleRegions() {
    using Microsoft::UI::Input::NonClientRegionKind;
    if (!title_input_ || !window_ || !root_.XamlRoot())
      return;
    try {
      if (website_.ClearTitle(title_input_, title_caption_, title_regions_))
        return;
      RECT client{};
      if (!GetClientRect(opening_key_.window, &client))
        return;
      const double scale = root_.XamlRoot().RasterizationScale();
      const auto title = window_.AppWindow().TitleBar();
      const int left = title.LeftInset();
      const int right =
          std::max(left, static_cast<int>(client.right) - title.RightInset());
      const int height =
          std::clamp(static_cast<int>(std::ceil(header_height_ * scale)), 0,
                     static_cast<int>(client.bottom));
      const Windows::Graphics::RectInt32 caption{left, 0, right - left, height};
      std::vector<Windows::Graphics::RectInt32> regions;
      for (const FrameworkElement& control :
           {FrameworkElement(address_.Root()), FrameworkElement(edit_),
            FrameworkElement(permission_.Anchor()), FrameworkElement(promote_),
            FrameworkElement(choose_)}) {
        if (control.Visibility() != Visibility::Visible ||
            control.ActualWidth() <= 0 || control.ActualHeight() <= 0)
          continue;
        const auto rect = control.TransformToVisual(root_).TransformBounds(
            {0, 0, static_cast<float>(control.ActualWidth()),
             static_cast<float>(control.ActualHeight())});
        const int x = std::clamp(static_cast<int>(std::floor(rect.X * scale)),
                                 left, right);
        const int y =
            std::clamp(static_cast<int>(std::floor(rect.Y * scale)), 0, height);
        const int end = std::clamp(
            static_cast<int>(std::ceil((rect.X + rect.Width) * scale)), left,
            right);
        const int bottom = std::clamp(
            static_cast<int>(std::ceil((rect.Y + rect.Height) * scale)), 0,
            height);
        if (x < end && y < bottom)
          regions.push_back({x, y, end - x, bottom - y});
      }
      if (caption == title_caption_ && regions == title_regions_)
        return;
      title_input_.SetRegionRects(NonClientRegionKind::Caption, {&caption, 1});
      if (regions.empty())
        title_input_.ClearRegionRects(NonClientRegionKind::Passthrough);
      else
        title_input_.SetRegionRects(NonClientRegionKind::Passthrough, regions);
      title_caption_ = caption;
      title_regions_ = std::move(regions);
    } catch (const hresult_error&) {
      UseSystemTitleBar();
      UpdateTitleMetrics();
    }
  }

  // Adoption can retire this XAML root. Defer until Click or Closed has
  // unwound, but discard the command if the page or menu changed meanwhile.
  void QueuePromotion(std::string space) {
    const auto revision = state_.promotion_revision;
    window_.DispatcherQueue().TryEnqueue(
        [weak = weak_from_this(), space = std::move(space), revision] {
          const auto self = weak.lock();
          if (!self || !self->CanInteract() || !self->state_.promote ||
              self->state_.promotion_revision != revision)
            return;
          const auto& targets = self->state_.targets;
          if (std::any_of(targets.begin(), targets.end(), [&](const auto& row) {
                return row.id == space && row.enabled;
              }))
            self->state_.Send(PinnedGlanceAction::kOpenInSpace, space);
        });
  }

  void ConfigureFocus(const Button& button) {
    button.UseSystemFocusVisuals(false);
    button.GotFocus([focus = style_.hover(), clear = style_.clear()](
                        const auto& sender, auto&&) {
      const auto control = sender.template as<Button>();
      control.Background(control.FocusState() == FocusState::Pointer ? clear
                                                                     : focus);
    });
    button.LostFocus([clear = style_.clear()](const auto& sender, auto&&) {
      sender.template as<Button>().Background(clear);
    });
  }

  void Build() {
    using namespace Microsoft::UI::Xaml::Input;
    using namespace Windows::System;
    // Use the same compact caption as the main browser, with separate native
    // theme surfaces for window chrome and the empty/transparent page area.
    root_ =
        Markup::XamlReader::Load(
            LR"(<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Background="{ThemeResource SolidBackgroundFillColorSecondaryBrush}"/>)")
            .as<Grid>();
    header_ =
        Markup::XamlReader::Load(
            LR"(<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Background="{ThemeResource SolidBackgroundFillColorBaseBrush}"/>)")
            .as<Grid>();
    header_.BorderBrush(style_.divider());
    header_.BorderThickness({0, 0, 0, 1});
    header_.Height(kHeaderHeight);
    header_.Padding({12, 0, 12, 0});
    header_.VerticalAlignment(VerticalAlignment::Top);
    ColumnDefinition leading, location, promotion;
    leading.Width({1, GridUnitType::Auto});
    promotion.Width({1, GridUnitType::Auto});
    header_.ColumnDefinitions().Append(leading);
    header_.ColumnDefinitions().Append(location);
    header_.ColumnDefinitions().Append(promotion);
    StackPanel controls;
    controls.Orientation(Orientation::Horizontal);
    controls.Spacing(4);
    controls.VerticalAlignment(VerticalAlignment::Center);
    profile_.FontSize(13);
    profile_.MaxWidth(96);
    profile_.TextTrimming(TextTrimming::CharacterEllipsis);
    profile_.VerticalAlignment(VerticalAlignment::Center);
    controls.Children().Append(profile_);
    controls.Children().Append(permission_.Anchor());
    header_.Children().Append(controls);
    Grid field;
    field.Margin({8, 0, 8, 0});
    field.VerticalAlignment(VerticalAlignment::Center);
    address_.Control().Click([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->Edit();
    });
    address_.Control().Height(appearance::kSidebarHeaderButtonSize);
    address_.Root().CornerRadius(
        Radius(appearance::kSidebarButtonCornerRadius));
    field.Children().Append(address_.Root());
    Name(edit_, L"Glance address");
    edit_.PlaceholderText(L"Search or Enter URL…");
    edit_.MaxLength(8192);
    edit_.MinHeight(0);
    edit_.Height(appearance::kSidebarHeaderButtonSize);
    edit_.FontSize(13);
    // Native single-line text uses the same balanced insets as Find in Page.
    edit_.Padding({10, 4, 10, 4});
    edit_.BorderThickness({0, 0, 0, 0});
    edit_.Background(style_.clear());
    edit_.Foreground(style_.primary());
    edit_.UseSystemFocusVisuals(false);
    for (const auto* resource :
         {L"TextControlBackgroundPointerOver", L"TextControlBackgroundFocused",
          L"TextControlBorderBrush", L"TextControlBorderBrushPointerOver",
          L"TextControlBorderBrushFocused", L"TextControlElevationBorderBrush",
          L"TextControlElevationBorderFocusedBrush"}) {
      edit_.Resources().Insert(box_value(resource), style_.clear());
    }
    edit_frame_.Background(style_.address());
    edit_frame_.CornerRadius(Radius(appearance::kSidebarButtonCornerRadius));
    edit_frame_.Child(edit_);
    edit_.GotFocus([frame = make_weak(edit_frame_), focus = style_.selected()](
                       auto&&, auto&&) {
      if (const auto border = frame.get())
        border.Background(focus);
    });
    edit_.LostFocus([frame = make_weak(edit_frame_), normal = style_.address()](
                        auto&&, auto&&) {
      if (const auto border = frame.get())
        border.Background(normal);
    });
    edit_.CornerRadius(Radius(appearance::kSidebarButtonCornerRadius));
    edit_.VerticalContentAlignment(VerticalAlignment::Center);
    edit_.Text(state_.committed);
    edit_.TextCompositionStarted([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->composing_ = true;
    });
    edit_.TextCompositionEnded([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->composing_ = false;
    });
    edit_.PreviewKeyDown(
        [weak = weak_from_this()](auto&&, const KeyRoutedEventArgs& event) {
          const auto self = weak.lock();
          if (!self || !self->CanInteract() || self->composing_)
            return;
          if (event.Key() == VirtualKey::Enter) {
            event.Handled(true);
            const auto text = std::wstring(self->edit_.Text());
            if (self->state_.Navigate(text) && self->state_.live())
              self->FinishEditing();
          } else if (!self->browser_shortcut_routing_ &&
                     event.Key() == VirtualKey::Escape && self->state_.ready) {
            event.Handled(true);
            self->FinishEditing();
          }
        });
    field.Children().Append(edit_frame_);
    Grid::SetColumn(field, 1);
    header_.Children().Append(field);
    promote_ = style_.MakeButton(L"Open in Space");
    promote_label_.MaxWidth(160);
    promote_label_.TextTrimming(TextTrimming::CharacterEllipsis);
    promote_label_.FontSize(13);
    promote_.Content(promote_label_);
    promote_.Height(appearance::kSidebarHeaderButtonSize);
    const double radius = appearance::kSidebarButtonCornerRadius;
    promote_.CornerRadius({radius, 0, 0, radius});
    promote_.Click([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock();
          self && self->CanInteract() && self->promote_.IsEnabled()) {
        self->QueuePromotion(self->state_.selected_space);
      }
    });
    choose_ = style_.MakeButton(L"Choose Space", true);
    choose_.Content(Glyph(L"\uE70D", 10));
    choose_.CornerRadius({0, radius, radius, 0});
    choose_.Flyout(targets_);
    for (const auto& button : {address_.Control(), promote_, choose_})
      ConfigureFocus(button);
    targets_.Closed([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock(); self && !self->pending_space_.empty()) {
        self->QueuePromotion(std::exchange(self->pending_space_, {}));
      }
    });
    StackPanel destination;
    destination.Orientation(Orientation::Horizontal);
    destination.VerticalAlignment(VerticalAlignment::Center);
    destination.Children().Append(promote_);
    Border divider;
    divider.Width(1);
    divider.Height(16);
    divider.Background(style_.divider());
    divider.IsHitTestVisible(false);
    Automation::AutomationProperties::SetAccessibilityView(
        divider, Automation::Peers::AccessibilityView::Raw);
    destination.Children().Append(divider);
    destination.Children().Append(choose_);
    // A single visual split control keeps independent native action/menu
    // targets, including their distinct disabled and keyboard-focus states.
    Border split;
    split.Background(style_.address());
    split.CornerRadius(Radius(radius));
    split.VerticalAlignment(VerticalAlignment::Center);
    split.Child(destination);
    Grid::SetColumn(split, 2);
    header_.Children().Append(split);
    backdrop_.IsHitTestVisible(false);
    Automation::AutomationProperties::SetAccessibilityView(
        backdrop_, Automation::Peers::AccessibilityView::Raw);
    root_.Children().Append(chrome_);
    chrome_.Children().Append(header_);
    status_.FontSize(15);
    status_.TextAlignment(TextAlignment::Center);
    status_.TextWrapping(TextWrapping::Wrap);
    status_.VerticalAlignment(VerticalAlignment::Top);
    status_.Margin({16, kHeaderHeight, 16, 0});
    Automation::AutomationProperties::SetLiveSetting(
        status_, Automation::Peers::AutomationLiveSetting::Polite);
    chrome_.Children().Append(status_);
    Theme();
    Render();
  }
  void Render() {
    Name(root_, L"Glance browser");
    Automation::AutomationProperties::SetHelpText(
        root_, hstring(L"Close Glance " + state_.close_shortcut));
    profile_.Text(state_.profile);
    Name(profile_, hstring(L"Profile: " + state_.profile));
    address_.Update(state_.address.empty() ? hstring(L"Search or Enter URL…")
                                           : hstring(state_.address),
                    state_.insecure);
    Automation::AutomationProperties::SetHelpText(
        address_.Control(),
        hstring(L"Edit Address " + state_.address_shortcut));
    status_.Text(state_.status);
    status_.Visibility(state_.status.empty() ? Visibility::Collapsed
                                             : Visibility::Visible);
    const bool available =
        !state_.busy && !state_.prompt() && !state_.retiring();
    if (!available || editing_)
      permission_.Clear();
    address_.Control().IsEnabled(available && state_.edit);
    edit_.IsEnabled(available && state_.edit);
    address_.Root().Visibility(editing_ ? Visibility::Collapsed
                                        : Visibility::Visible);
    edit_.Visibility(editing_ ? Visibility::Visible : Visibility::Collapsed);
    edit_frame_.Visibility(edit_.Visibility());
    std::wstring selected;
    bool enabled = false;
    const bool rebuild = rendered_revision_ != state_.promotion_revision ||
                         rendered_available_ != (available && state_.promote);
    if (rebuild) {
      pending_space_.clear();
      targets_.Hide();
      targets_.Items().Clear();
    }
    for (const auto& target : state_.targets) {
      if (target.id == state_.selected_space) {
        selected = target.name;
        enabled = target.enabled;
      }
      if (rebuild) {
        MenuFlyoutItem item;
        item.Text(target.name);
        item.IsEnabled(available && state_.promote && target.enabled);
        item.Click([weak = weak_from_this(), id = target.id,
                    revision = state_.promotion_revision](auto&&, auto&&) {
          if (auto self = weak.lock();
              self && self->state_.promotion_revision == revision)
            self->pending_space_ = id;
        });
        targets_.Items().Append(item);
      }
    }
    rendered_revision_ = state_.promotion_revision;
    rendered_available_ = available && state_.promote;
    const std::wstring label =
        selected.empty() ? L"Open in Space" : L"Open in " + selected;
    promote_label_.Text(label);
    Name(promote_, hstring(label));
    ToolTipService::SetToolTip(
        promote_, box_value(hstring(label + L" " + state_.promote_shortcut)));
    promote_.IsEnabled(available && state_.promote && enabled);
    choose_.IsEnabled(available && state_.promote && !state_.targets.empty());
  }
  void Theme() {
    const auto foreground = colors_.GetColorValue(
        Windows::UI::ViewManagement::UIColorType::Foreground);
    style_.Apply(foreground, access_.HighContrast());
    // The passive sibling under Chromium must match the content surface,
    // without tinting opaque pages or painting over their input aperture.
    backdrop_.Background(root_.Background());
    if (title_input_) {
      const auto title = window_.AppWindow().TitleBar();
      const auto color = [](Windows::UI::Color value) {
        return box_value(value)
            .as<Windows::Foundation::IReference<Windows::UI::Color>>();
      };
      title.ButtonForegroundColor(color(foreground));
      title.ButtonInactiveForegroundColor(color(foreground));
      title.ButtonBackgroundColor(color({0, 0, 0, 0}));
      title.ButtonInactiveBackgroundColor(color({0, 0, 0, 0}));
    }
    profile_.Foreground(style_.primary());
    status_.Foreground(style_.secondary());
  }
  static constexpr wchar_t kSiteClass[] =
      L"Microsoft.UI.Content.DesktopChildSiteBridge";

  bool OwnsLayoutChild(HWND child, std::wstring_view name) const {
    const HWND owner = opening_key_.window;
    DWORD process = 0;
    wchar_t actual[64]{};
    return window_ && owner && GetAncestor(owner, GA_ROOT) == owner && child &&
           GetParent(child) == owner &&
           GetWindowThreadProcessId(child, &process) == GetCurrentThreadId() &&
           process == GetCurrentProcessId() &&
           GetWindowThreadProcessId(owner, nullptr) == GetCurrentThreadId() &&
           GetClassNameW(child, actual, 64) && actual == name;
  }

  HWND FindLayoutChild(std::wstring_view name) const {
    HWND match = nullptr;
    for (HWND child = GetWindow(opening_key_.window, GW_CHILD); child;
         child = GetWindow(child, GW_HWNDNEXT)) {
      if (OwnsLayoutChild(child, name)) {
        if (match)
          return nullptr;
        match = child;
      }
    }
    return match;
  }

  bool SetSiteRegion(HWND site, HRGN region) {
    if (setting_region_ || !OwnsLayoutChild(site, kSiteClass))
      return false;
    const auto weak = weak_from_this();
    const bool live_at_entry = !weak.expired();
    setting_region_ = true;
    const bool installed = SetWindowRgn(site, region, TRUE) != 0;
    if (!live_at_entry || !weak.expired())
      setting_region_ = false;
    return installed;
  }

  void RestoreSiteRegion() {
    const HWND site = region_site_;
    if (!site)
      return;
    if (!OwnsLayoutChild(site, kSiteClass)) {
      region_site_ = nullptr;
      return;
    }
    const auto weak = weak_from_this();
    const bool live_at_entry = !weak.expired();
    const bool restored = SetSiteRegion(site, nullptr);
    if (live_at_entry && weak.expired())
      return;
    if (restored && region_site_ == site)
      region_site_ = nullptr;
  }

  bool PagePresented() const {
    const HWND owner = state_.key().window;
    return window_ && state_.live() && !state_.retiring() &&
           owner == opening_key_.window && state_.ready && !state_.busy &&
           !state_.prompt() && IsWindowVisible(owner) && !IsIconic(owner);
  }

  bool PresentPinnedPage(const RECT& expected) {
    if (!PagePresented())
      return false;
    const auto weak = weak_from_this();
    const auto key = state_.key();
    const HWND site = FindLayoutChild(kSiteClass);
    const HWND viewport = FindLayoutChild(L"Chrome_WidgetWin_1");
    RECT island{}, page{}, client{};
    if (!site || !viewport || !IsWindowVisible(viewport) ||
        !IsWindowEnabled(viewport) || !GetWindowRect(site, &island) ||
        !GetWindowRect(viewport, &page) || page.left >= page.right ||
        page.top >= page.bottom || island.left >= island.right ||
        island.top >= island.bottom)
      return false;
    client = page;
    SetLastError(ERROR_SUCCESS);
    if ((!MapWindowPoints(nullptr, key.window,
                          reinterpret_cast<POINT*>(&client), 2) &&
         GetLastError() != ERROR_SUCCESS) ||
        !EqualRect(&client, &expected))
      return false;
    if (region_site_ != site) {
      RestoreSiteRegion();
      if (weak.expired() || region_site_ || state_.key() != key ||
          !PagePresented())
        return false;
    }
    const auto release = [](HRGN region) { DeleteObject(region); };
    using Region =
        std::unique_ptr<std::remove_pointer_t<HRGN>, decltype(release)>;
    Region page_region(CreateRectRgn(0, 0, 0, 0), release);
    Region chrome(
        CreateRectRgn(0, 0, page.right - page.left, page.bottom - page.top),
        release);
    if (!page_region || !chrome)
      return false;
    if (GetWindowRgn(viewport, page_region.get()) == ERROR) {
      if (!SetRectRgn(page_region.get(), 0, 0, page.right - page.left,
                      page.bottom - page.top))
        return false;
    } else if (CombineRgn(page_region.get(), page_region.get(), chrome.get(),
                          RGN_AND) == ERROR) {
      return false;
    }
    if (!SetRectRgn(chrome.get(), 0, 0, island.right - island.left,
                    island.bottom - island.top) ||
        OffsetRgn(page_region.get(), page.left - island.left,
                  page.top - island.top) == ERROR ||
        CombineRgn(chrome.get(), chrome.get(), page_region.get(), RGN_DIFF) ==
            ERROR)
      return false;
    // As in the private host, never replace an unknown preexisting site clip.
    if (GetWindowRgn(site, page_region.get()) != ERROR &&
        (!region_site_ || EqualRgn(chrome.get(), page_region.get())))
      return region_site_ == site;
    if (!SetSiteRegion(site, chrome.get()))
      return false;
    chrome.release();  // Win32 owns the installed region.
    if (weak.expired())
      return false;
    region_site_ = site;
    RECT current{};
    return state_.key() == key && PagePresented() && Viewport(&current) &&
           EqualRect(&current, &expected) &&
           OwnsLayoutChild(site, kSiteClass) &&
           FindLayoutChild(L"Chrome_WidgetWin_1") == viewport;
  }

  void Layout() {
    if (setting_region_ || !window_)
      return;
    if (website_) {
      if (!PagePresented()) {
        website_.Exit();
        return;
      }
      website_.Resize();
      if (!website_ || !window_)
        return;
    } else {
      UpdateTitleMetrics();
    }
    UpdateTitleRegions();
    page_backdrop_.Resize();
    RECT bounds{};
    if (!Viewport(&bounds)) {
      RestoreSiteRegion();
      return;
    }
    const auto weak = weak_from_this();
    const auto key = state_.key();
    const bool presented = PagePresented();
    if (!presented)
      RestoreSiteRegion();
    if (weak.expired() || state_.key() != key)
      return;
    state_.Layout(bounds, presented);
    if (weak.expired())
      return;
    RECT current{};
    if (state_.key() != key || !PagePresented() || !Viewport(&current) ||
        !PresentPinnedPage(current)) {
      if (auto self = weak.lock()) {
        self->RestoreSiteRegion();
        self->website_.Exit();
      }
    }
  }
  static LRESULT CALLBACK Subclass(HWND hwnd,
                                   UINT message,
                                   WPARAM first,
                                   LPARAM second,
                                   UINT_PTR id,
                                   DWORD_PTR value) {
    auto* self = reinterpret_cast<PinnedGlanceWindow*>(value);
    const auto weak = self->weak_from_this();
    if (message == WM_KEYDOWN && first == VK_ESCAPE && self->website_) {
      if (auto owner = weak.lock())
        owner->website_.Exit();
      return 0;
    }
    if (message == WM_THEMECHANGED || message == WM_SETTINGCHANGE)
      self->Theme();
    if (message == WM_NCDESTROY)
      RemoveWindowSubclass(hwnd, Subclass, id);
    const auto result = DefSubclassProc(hwnd, message, first, second);
    if (message == WM_GETMINMAXINFO && second) {
      auto* limits = reinterpret_cast<MINMAXINFO*>(second);
      const auto dpi = std::max(96u, GetDpiForWindow(hwnd));
      limits->ptMinTrackSize = {MulDiv(560, dpi, 96), MulDiv(360, dpi, 96)};
    }
    if (message == WM_DPICHANGED || message == WM_WINDOWPOSCHANGED ||
        message == WM_SHOWWINDOW) {
      if (auto window = weak.lock())
        window->Layout();
    }
    return result;
  }

  PinnedGlanceState state_;
  std::function<bool()> can_activate_;
  bool ownerless_ = false, ownerless_activation_pending_ = false;
  std::function<void(PinnedGlanceKey)> remove_;
  PinnedGlanceKey opening_key_{};
  HWND opening_foreground_ = nullptr;
  bool browser_shortcut_routing_ = false;
  HWND region_site_ = nullptr;
  PreparedCloseKey application_quit_key_;
  bool quick_view_presented_ = false;
  bool setting_region_ = false;
  Window window_{nullptr};
  WebsitePresentation website_;
  Grid root_, chrome_, header_;
  Border backdrop_;
  PassiveBackdrop page_backdrop_;
  SidebarStyle style_;
  AddressBar address_;
  TextBox edit_;
  Border edit_frame_;
  GlancePermission permission_{style_};
  TextBlock profile_, status_, promote_label_;
  Button promote_{nullptr}, choose_{nullptr};
  Microsoft::UI::Input::InputNonClientPointerSource title_input_{nullptr};
  Windows::Graphics::RectInt32 title_caption_{};
  std::vector<Windows::Graphics::RectInt32> title_regions_;
  double header_height_ = kHeaderHeight;
  MenuFlyout targets_;
  ContentDialog dialog_{nullptr};
  Windows::UI::ViewManagement::UISettings colors_;
  Windows::UI::ViewManagement::AccessibilitySettings access_;
  std::string pending_space_;
  uint64_t rendered_revision_ = 0;
  uint64_t prompt_serial_ = 0, active_prompt_serial_ = 0;
  bool editing_ = true, composing_ = false, close_queued_ = false,
       explicit_focus_pending_ = false, rendered_available_ = false,
       prompt_cancelled_ = false;
};

}  // namespace aven::winui

#endif
