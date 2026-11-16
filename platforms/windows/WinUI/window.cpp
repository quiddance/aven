#include "../chromium/ui_bridge.h"
#include "../chromium/download_library_bridge.h"
#include "../chromium/inline_tab_rename_bridge.h"
#include "../chromium/space_picker_bridge.h"
#include "../chromium/regular_child_bridge.h"
#include "../chromium/page_actions_bridge.h"
#include "../chromium/primary_placement_bridge.h"
#include "../chromium/space_editor_bridge.h"
#include "../chromium/pinned_browser_bridge.h"
#include "../chromium/pinned_return_bridge.h"
#include "../chromium/pinned_sidebar_bridge.h"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <filesystem>
#include <iterator>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <type_traits>
#include <unordered_map>
#include <utility>
#include <vector>

#include <commctrl.h>
#include <microsoft.ui.xaml.window.h>
#undef GetCurrentTime
#include <winrt/Microsoft.UI.Composition.SystemBackdrops.h>
#include <winrt/Microsoft.UI.Content.h>
#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Microsoft.UI.Input.h>
#include <winrt/Microsoft.UI.Interop.h>
#include <winrt/Microsoft.UI.Windowing.h>
#include <winrt/Microsoft.UI.Xaml.h>
#include <winrt/Microsoft.UI.Xaml.Automation.h>
#include <winrt/Microsoft.UI.Xaml.Controls.h>
#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Xaml.Hosting.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Microsoft.UI.Xaml.Markup.h>
#include <winrt/Microsoft.UI.Xaml.Media.h>
#include <winrt/Microsoft.UI.Xaml.XamlTypeInfo.h>
#include <winrt/Microsoft.Windows.ApplicationModel.Resources.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Graphics.h>
#include <winrt/Windows.System.h>
#include <winrt/Windows.UI.h>
#include <winrt/Windows.UI.ViewManagement.h>
#include <winrt/Windows.UI.Xaml.Interop.h>

#include "AvenView.h"
#include "GlanceWindow.h"
#include "PrivateWindow.h"
#include "SettingsWindow.h"

namespace aven {
namespace {

using namespace winrt;
using namespace Microsoft::UI::Xaml;
using namespace Microsoft::UI::Xaml::Controls;
using namespace Microsoft::UI::Xaml::Controls::Primitives;
using namespace Microsoft::UI::Xaml::Hosting;
using namespace Microsoft::UI::Xaml::Input;
using namespace Microsoft::UI::Xaml::Media;
using Microsoft::UI::Xaml::Automation::AutomationProperties;
using Windows::System::VirtualKey;
using Windows::System::VirtualKeyModifiers;

HINSTANCE module;
using Launch = void (*)(void*);
Launch launch;
void* launch_context;
thread_local bool regular_window_application_active;
thread_local bool regular_window_application_quitting;
thread_local bool pinned_browser_application;

void ReportStartupError(const hresult_error& error) {
  wchar_t message[1024];
  swprintf_s(message, L"WinUI startup failed (0x%08X): %s",
             static_cast<unsigned>(error.code().value),
             error.message().c_str());
  OutputDebugStringW(message);
  MessageBoxW(nullptr, message, L"Aven", MB_OK | MB_ICONERROR);
}

void ActivateRuntime(HANDLE& activation, ULONG_PTR& cookie) {
  ACTCTXW context{};
  context.cbSize = sizeof(context);
  context.dwFlags = ACTCTX_FLAG_HMODULE_VALID | ACTCTX_FLAG_RESOURCE_NAME_VALID;
  context.hModule = module;
  context.lpResourceName = MAKEINTRESOURCEW(2);
  activation = CreateActCtxW(&context);
  if (activation == INVALID_HANDLE_VALUE ||
      !ActivateActCtx(activation, &cookie))
    throw_last_error();
}

// The XAML runtime stays active while the host dispatches window messages.
struct RuntimeScope {
  ~RuntimeScope() {
    if (initialized_apartment)
      uninit_apartment();
    if (cookie)
      DeactivateActCtx(0, cookie);
    if (activation != INVALID_HANDLE_VALUE)
      ReleaseActCtx(activation);
  }
  HANDLE activation = INVALID_HANDLE_VALUE;
  ULONG_PTR cookie = 0;
  bool initialized_apartment = false;
};

struct ApplicationHost
    : ApplicationT<ApplicationHost, Markup::IXamlMetadataProvider> {
  ApplicationHost() {
    ResourceManagerRequested([](auto&&,
                                const ResourceManagerRequestedEventArgs& args) {
      wchar_t executable[MAX_PATH];
      const auto length = GetModuleFileNameW(nullptr, executable, MAX_PATH);
      if (!length)
        throw_last_error();
      if (length == MAX_PATH)
        throw_hresult(HRESULT_FROM_WIN32(ERROR_INSUFFICIENT_BUFFER));
      const auto resources = std::filesystem::path(executable).parent_path() /
                             L"Microsoft.UI.Xaml.Controls.pri";
      args.CustomResourceManager(
          Microsoft::Windows::ApplicationModel::Resources::ResourceManager(
              resources.c_str()));
    });
  }

  Markup::IXamlType GetXamlType(
      const Windows::UI::Xaml::Interop::TypeName& type) {
    return provider_.GetXamlType(type);
  }

  Markup::IXamlType GetXamlType(const hstring& name) {
    return provider_.GetXamlType(name);
  }

  com_array<Markup::XmlnsDefinition> GetXmlnsDefinitions() {
    return provider_.GetXmlnsDefinitions();
  }

  void OnLaunched(const LaunchActivatedEventArgs&) {
    DispatcherShutdownMode(
        Microsoft::UI::Xaml::DispatcherShutdownMode::OnExplicitShutdown);
    UnhandledException([](auto&&, const UnhandledExceptionEventArgs& error) {
      OutputDebugStringW(error.Message().c_str());
    });
    Resources().MergedDictionaries().Append(XamlControlsResources());
    regular_window_application_active = true;
    launch(launch_context);
  }

 private:
  XamlTypeInfo::XamlControlsXamlMetaDataProvider provider_;
};

std::optional<RECT> FitPrimaryFrame(const RECT& frame, UINT dpi) {
  MONITORINFO monitor{sizeof(monitor)};
  if (!GetMonitorInfoW(MonitorFromRect(&frame, MONITOR_DEFAULTTONEAREST),
                       &monitor)) {
    return std::nullopt;
  }
  const auto work = monitor.rcWork;
  const LONG work_width = work.right - work.left;
  const LONG work_height = work.bottom - work.top;
  if (work_width <= 0 || work_height <= 0)
    return std::nullopt;
  namespace appearance = desktop::appearance;
  const LONG min_width = std::min<LONG>(
      work_width,
      std::max(1, MulDiv(appearance::kMinimumWindowWidth, dpi, 96)));
  const LONG min_height = std::min<LONG>(
      work_height,
      std::max(1, MulDiv(appearance::kMinimumWindowHeight, dpi, 96)));
  const auto width = static_cast<LONG>(std::clamp<int64_t>(
      int64_t{frame.right} - frame.left, min_width, work_width));
  const auto height = static_cast<LONG>(std::clamp<int64_t>(
      int64_t{frame.bottom} - frame.top, min_height, work_height));
  const LONG x = std::clamp(frame.left, work.left, work.right - width);
  const LONG y = std::clamp(frame.top, work.top, work.bottom - height);
  return RECT{x, y, x + width, y + height};
}

bool IsChildBackdropStyle(const SpaceStyleDisplay& style) {
  const auto unit = [](double value) { return value >= 0 && value <= 1; };
  return style.tint && unit(style.effective_opacity) &&
         (style.appearance == SpaceAppearance::kAutomatic ||
          style.appearance == SpaceAppearance::kLight ||
          style.appearance == SpaceAppearance::kDark) &&
         (style.gradient_count == 0 || style.gradient_count == 2 ||
          style.gradient_count == 3) &&
         unit(style.hue) && unit(style.second_hue) && unit(style.third_hue) &&
         unit(style.saturation);
}

class AvenWindow {
 public:
  explicit AvenWindow(UiCallbacks callbacks) : callbacks_(callbacks) {}

  ~AvenWindow() {
    Close();
    if (pinned_input_module_)
      FreeLibrary(pinned_input_module_);
    if (dispatcher_)
      dispatcher_.ShutdownQueue();
  }

  HWND Open(std::weak_ptr<AvenWindow> regular_window = {}) {
    if (launch) {
      native_ = Microsoft::UI::Xaml::Window();
      check_hresult(native_.as<::IWindowNative>()->get_WindowHandle(&hwnd_));
      native_.Title(L"Aven");
      custom_title_bar_ = Microsoft::UI::Windowing::AppWindowTitleBar::
          IsCustomizationSupported();
      if (custom_title_bar_) {
        try {
          using namespace Microsoft::UI::Input;
          title_input_ = InputNonClientPointerSource::GetForWindowId(
              native_.AppWindow().Id());
          custom_title_bar_ = title_input_ != nullptr;
          if (custom_title_bar_)
            native_.ExtendsContentIntoTitleBar(true);
        } catch (const hresult_error&) {
          UseSystemTitleBar();
        }
      }
      Build();
      native_.Content(view_->Root());
      if (custom_title_bar_) {
        try {
          native_.SetTitleBar(view_->TitleBar());
        } catch (const hresult_error&) {
          UseSystemTitleBar();
        }
      }
      SetWindowSubclass(hwnd_, WindowSubclass, 1,
                        reinterpret_cast<DWORD_PTR>(this));
      if (callbacks_.clip_page)
        sidebar_pointer_timer_ = SetTimer(hwnd_, 1, 25, nullptr);
      view_->InstallBackdrop(native_);
      ApplyTheme();
      if (regular_window.expired()) {
        native_.SizeChanged([this](auto&&, auto&&) { Resize(); });
        native_.Activated([this](auto&&, const WindowActivatedEventArgs& args) {
          if (view_ && args.WindowActivationState() ==
                           WindowActivationState::Deactivated)
            view_->Deactivate();
        });
        native_.AppWindow().Closing([this](auto&&, const auto& args) {
          args.Cancel(true);
          Microsoft::UI::Dispatching::DispatcherQueue::GetForCurrentThread()
              .TryEnqueue([this] {
                callbacks_.action(callbacks_.context, Action::kCloseWindow, 0);
              });
        });
        native_.Closed([this](auto&&, auto&&) {
          hwnd_ = nullptr;
          callbacks_.closed(callbacks_.context);
          const auto queue = Microsoft::UI::Dispatching::DispatcherQueue::
              GetForCurrentThread();
          if (queue) {
            queue.EnqueueEventLoopExit();
          } else {
            PostQuitMessage(0);
          }
        });
      }
      const UINT dpi = std::max(96u, GetDpiForWindow(hwnd_));
      namespace appearance = desktop::appearance;
      RECT work{};
      const int width = MulDiv(appearance::kInitialWindowWidth, dpi, 96);
      const int height = MulDiv(appearance::kInitialWindowHeight, dpi, 96);
      if (SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0)) {
        const int fitted_width =
            std::min(width, static_cast<int>(work.right - work.left));
        const int fitted_height =
            std::min(height, static_cast<int>(work.bottom - work.top));
        native_.AppWindow().MoveAndResize(
            {work.left + (work.right - work.left - fitted_width) / 2,
             work.top + (work.bottom - work.top - fitted_height) / 2,
             fitted_width, fitted_height});
      } else {
        native_.AppWindow().Resize({width, height});
      }
      if (!regular_window.expired())
        BindRegularClose(std::move(regular_window));
      native_.Activate();
      Resize();
      return hwnd_;
    }
    ActivateRuntime(runtime_.activation, runtime_.cookie);
    init_apartment(apartment_type::single_threaded);
    runtime_.initialized_apartment = true;
    using Microsoft::UI::Dispatching::DispatcherQueue;
    using Microsoft::UI::Dispatching::DispatcherQueueController;
    if (!DispatcherQueue::GetForCurrentThread())
      dispatcher_ = DispatcherQueueController::CreateOnCurrentThread();

    WNDCLASSW type{};
    type.hInstance = module;
    type.lpfnWndProc = Procedure;
    type.lpszClassName = L"AvenWinUIHost";
    type.hCursor = LoadCursor(nullptr, IDC_ARROW);
    if (!RegisterClassW(&type) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS)
      throw_last_error();
    hwnd_ = CreateWindowExW(0, type.lpszClassName, L"Aven", WS_OVERLAPPEDWINDOW,
                            CW_USEDEFAULT, CW_USEDEFAULT, 1120, 740, nullptr,
                            nullptr, module, this);
    if (!hwnd_)
      throw_last_error();
    ShowWindow(hwnd_, SW_SHOW);
    island_ = DesktopWindowXamlSource();
    island_.Initialize(Microsoft::UI::GetWindowIdFromWindow(hwnd_));
    island_initialized_ = true;
    site_ = island_.SiteBridge();
    Build();
    island_.Content(view_->Root());
    ApplyTheme();
    site_.Show();
    Resize();
    return hwnd_;
  }

  HWND OpenBrowserIsland(HWND regular_parent = nullptr,
                         const std::optional<RECT>& primary_frame = {},
                         const SpaceStyleDisplay* child_style = nullptr) {
    regular_child_parent_ = regular_parent;
    primary_lifetime_ = std::make_shared<int>(0);
    WNDCLASSW type{};
    type.hInstance = module;
    type.lpfnWndProc = PrimaryProcedure;
    type.lpszClassName = regular_parent ? L"AvenRegularChildIslandWindow"
                                        : L"AvenPrimaryIslandWindow";
    type.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    type.hbrBackground = GetSysColorBrush(COLOR_WINDOW);
    if (!RegisterClassW(&type) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS)
      throw_last_error();

    const auto dpi = GetDpiForSystem();
    namespace appearance = desktop::appearance;
    int width = MulDiv(appearance::kInitialWindowWidth, dpi, 96);
    int height = MulDiv(appearance::kInitialWindowHeight, dpi, 96);
    int x = CW_USEDEFAULT;
    int y = CW_USEDEFAULT;
    RECT work{};
    if (SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0)) {
      width = std::min(width, static_cast<int>(work.right - work.left));
      height = std::min(height, static_cast<int>(work.bottom - work.top));
      x = work.left + (work.right - work.left - width) / 2;
      y = work.top + (work.bottom - work.top - height) / 2;
    }
    const auto fitted = primary_frame && !regular_parent
                            ? FitPrimaryFrame(*primary_frame, 0)
                            : std::nullopt;
    if (fitted) {
      x = fitted->left;
      y = fitted->top;
      width = fitted->right - fitted->left;
      height = fitted->bottom - fitted->top;
    }
    if (!CreateWindowExW(0, type.lpszClassName,
                         regular_parent ? L"Aven — New Window" : L"Aven",
                         WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN, x, y, width,
                         height, nullptr, nullptr, module, this)) {
      if (FAILED(primary_open_error_))
        throw_hresult(primary_open_error_);
      throw_last_error();
    }
    if (fitted) {
      const auto target = FitPrimaryFrame(*fitted, GetDpiForWindow(hwnd_));
      if (target && !EqualRect(&*fitted, &*target)) {
        if (!SetWindowPos(hwnd_, nullptr, target->left, target->top,
                          target->right - target->left,
                          target->bottom - target->top,
                          SWP_NOACTIVATE | SWP_NOZORDER)) {
          throw_last_error();
        }
      }
    }
    if (!PresentPrimaryPages(nullptr, 0))
      throw_hresult(E_FAIL);

    using Microsoft::UI::GetWindowIdFromWindow;
    using Microsoft::UI::Windowing::AppWindow;
    using Microsoft::UI::Windowing::AppWindowTitleBar;
    try {
      primary_app_window_ =
          AppWindow::GetFromWindowId(GetWindowIdFromWindow(hwnd_));
      if (primary_app_window_ &&
          AppWindowTitleBar::IsCustomizationSupported()) {
        title_input_ =
            Microsoft::UI::Input::InputNonClientPointerSource::GetForWindowId(
                primary_app_window_.Id());
        custom_title_bar_ = title_input_ != nullptr;
        if (custom_title_bar_)
          Caption().ExtendsContentIntoTitleBar(true);
      }
    } catch (const hresult_error&) {
      UseSystemTitleBar();
    }
    SetWindowSubclass(hwnd_, WindowSubclass, 1,
                      reinterpret_cast<DWORD_PTR>(this));
    if (callbacks_.clip_page)
      sidebar_pointer_timer_ = SetTimer(hwnd_, 1, 25, nullptr);
    if (child_style)
      view_->SetSpaceBackdrop(*child_style);
    ApplyTheme();
    ShowWindow(hwnd_, SW_SHOW);
    Resize();
    primary_ready_ = true;
    RememberPrimaryFrame();
    return hwnd_;
  }

  void TrackPrimaryPlacement(void* context, PrimaryPlacementApi::Moved moved) {
    placement_context_ = context;
    placement_moved_ = moved;
  }

  bool PrimaryNormalFrame(HWND owner, RECT* frame) {
    if (!frame || hwnd_ != owner || !placement_moved_ || !primary_ready_ ||
        GetWindowThreadProcessId(owner, nullptr) != GetCurrentThreadId()) {
      return false;
    }
    RememberPrimaryFrame();
    if (!primary_normal_frame_)
      return false;
    *frame = *primary_normal_frame_;
    return true;
  }

  bool PresentPrimaryPages(const HWND* pages, size_t count) {
    if (!primary_lifetime_ || !hwnd_ || !site_)
      return false;
    const HWND site = Microsoft::UI::GetWindowFromWindowId(site_.WindowId());
    RECT island{};
    if (!site || GetParent(site) != hwnd_ || !GetWindowRect(site, &island))
      return false;
    const auto delete_region = [](HRGN region) { DeleteObject(region); };
    using Region =
        std::unique_ptr<std::remove_pointer_t<HRGN>, decltype(delete_region)>;
    Region page_region(CreateRectRgn(0, 0, 0, 0), delete_region);
    if (!page_region)
      return false;
    if (!count) {
      return GetWindowRgn(site, page_region.get()) == ERROR ||
             SetWindowRgn(site, nullptr, TRUE) != 0;
    }
    Region chrome(CreateRectRgn(0, 0, island.right - island.left,
                                island.bottom - island.top),
                  delete_region);
    if (!chrome)
      return false;
    for (size_t i = 0; i < count; ++i) {
      const HWND page = pages[i];
      RECT viewport{};
      if (page == site || GetParent(page) != hwnd_ || !IsWindowVisible(page) ||
          GetWindowThreadProcessId(page, nullptr) != GetCurrentThreadId() ||
          !GetWindowRect(page, &viewport)) {
        return false;
      }
      if (GetWindowRgn(page, page_region.get()) == ERROR) {
        if (!SetRectRgn(page_region.get(), 0, 0, viewport.right - viewport.left,
                        viewport.bottom - viewport.top)) {
          return false;
        }
      } else if (pinned_browser_owner_ && callbacks_.clip_page) {
        Region bounds(CreateRectRgn(0, 0, viewport.right - viewport.left,
                                    viewport.bottom - viewport.top),
                      delete_region);
        if (!bounds || CombineRgn(page_region.get(), page_region.get(),
                                  bounds.get(), RGN_AND) == ERROR) {
          return false;
        }
      }
      if (OffsetRgn(page_region.get(), viewport.left - island.left,
                    viewport.top - island.top) == ERROR ||
          CombineRgn(chrome.get(), chrome.get(), page_region.get(), RGN_DIFF) ==
              ERROR) {
        return false;
      }
    }
    if (GetWindowRgn(site, page_region.get()) != ERROR &&
        EqualRgn(chrome.get(), page_region.get())) {
      return true;
    }
    if (!SetWindowRgn(site, chrome.get(), TRUE))
      return false;
    chrome.release();  // Win32 owns the region after successful installation.
    return true;
  }

  bool IsPrimaryIsland() const { return !!primary_lifetime_; }

  bool UsePinnedBrowserLifetime() {
    pinned_browser_owner_ = true;
    pinned_input_module_ =
        LoadLibraryExW(L"Microsoft.UI.Windowing.Core.dll", nullptr,
                       LOAD_LIBRARY_SEARCH_APPLICATION_DIR);
    if (pinned_input_module_) {
      pinned_pretranslate_ = reinterpret_cast<decltype(pinned_pretranslate_)>(
          GetProcAddress(pinned_input_module_, "ContentPreTranslateMessage"));
    }
    return pinned_pretranslate_ != nullptr;
  }

  bool OwnsForegroundPinnedPrimary(HWND owner, void* context) const {
    return primary_ready_ && !regular_child_parent_ && !primary_close_queued_ &&
           OwnsPinnedTabFocus(context, owner) &&
           GetForegroundWindow() == owner && IsWindowEnabled(owner);
  }

  bool CancelPinnedSidebarReveal(HWND owner, void* context) {
    if (!pinned_browser_owner_ || !callbacks_.clip_page || !primary_ready_ ||
        !owner || owner != hwnd_ || callbacks_.context != context || !view_ ||
        GetWindowThreadProcessId(owner, nullptr) != GetCurrentThreadId()) {
      return false;
    }
    view_->CancelFailedPinnedSidebarReveal();
    return true;
  }

  bool PreTranslatePinnedMessage(void* context,
                                 HWND owner,
                                 HWND viewport,
                                 const MSG* message) {
    if (!pinned_pretranslate_ || !pinned_browser_owner_ || !primary_ready_ ||
        callbacks_.context != context || !owner || owner != hwnd_ || !site_ ||
        !view_ || !viewport || GetParent(viewport) != owner || !message ||
        !message->hwnd) {
      return false;
    }
    const DWORD ui_thread = GetCurrentThreadId();
    if (regular_child_parent_ &&
        (!regular_callbacks_armed_ || regular_close_queued_ ||
         GetWindowThreadProcessId(viewport, nullptr) != ui_thread ||
         !(GetWindowLongPtrW(viewport, GWL_STYLE) & WS_CHILD))) {
      return false;
    }
    HWND target = message->hwnd;
    if (target == owner) {
      if (message->message < WM_KEYFIRST || message->message > WM_KEYLAST)
        return false;
      target = GetFocus();
    }
    DWORD process = 0;
    if (!target || target == viewport || IsChild(viewport, target) ||
        GetWindowThreadProcessId(target, &process) != ui_thread ||
        process != GetCurrentProcessId()) {
      return false;
    }
    try {
      const HWND site = Microsoft::UI::GetWindowFromWindowId(site_.WindowId());
      if (!site || viewport == site || GetParent(site) != owner ||
          GetWindowThreadProcessId(site, nullptr) != ui_thread) {
        return false;
      }
      if (target != site && !IsChild(site, target)) {
        const HWND popup = GetAncestor(target, GA_ROOT);
        wchar_t name[96]{};
        if (!popup || popup == owner || !PrimaryOwnsActivation(popup) ||
            !IsWindowVisible(popup) ||
            !GetClassNameW(popup, name, std::size(name)) ||
            std::wstring_view(name) !=
                L"Microsoft.UI.Content.PopupWindowSiteBridge") {
          return false;
        }
        const auto root = view_->Root().XamlRoot();
        if (!root ||
            VisualTreeHelper::GetOpenPopupsForXamlRoot(root).Size() == 0)
          return false;
      }
      return pinned_pretranslate_(message) != FALSE;
    } catch (const hresult_error& error) {
      OutputDebugStringW(error.message().c_str());
      return false;
    }
  }

  bool BindPinnedTabFocus(void* context,
                          HWND owner,
                          HWND viewport,
                          PinnedTabFocusApi::FocusPage focus_page) {
    if (!OwnsPinnedTabFocus(context, owner) || !viewport)
      return false;
    if (!focus_page) {
      if (viewport != pinned_focus_viewport_)
        return false;
      UnbindPinnedTabFocus();
      return true;
    }
    if (!pinned_pretranslate_ || !primary_ready_ || !island_ || !site_ ||
        pinned_focus_viewport_ || GetParent(viewport) != owner ||
        GetWindowThreadProcessId(viewport, nullptr) != GetCurrentThreadId()) {
      return false;
    }

    try {
      const HWND site = Microsoft::UI::GetWindowFromWindowId(site_.WindowId());
      if (!site || site == viewport || GetParent(site) != owner ||
          GetWindowThreadProcessId(site, nullptr) != GetCurrentThreadId()) {
        return false;
      }
      pinned_take_focus_ = island_.TakeFocusRequested(
          auto_revoke, [this, context, owner, viewport, site, focus_page](
                           auto&&, const auto& args) {
            try {
              if (!CanTraversePinnedTabFocus(owner, viewport) ||
                  !IsIslandTabFocused(site)) {
                return;
              }
              const auto reason = args.Request().Reason();
              if (reason == XamlSourceFocusNavigationReason::First ||
                  reason == XamlSourceFocusNavigationReason::Last) {
                focus_page(context,
                           reason == XamlSourceFocusNavigationReason::Last);
              }
            } catch (const hresult_error& error) {
              OutputDebugStringW(error.message().c_str());
            }
          });
      pinned_focus_site_ = site;
      pinned_focus_viewport_ = viewport;
      return true;
    } catch (const hresult_error& error) {
      OutputDebugStringW(error.message().c_str());
      return false;
    }
  }

  bool EnterPinnedTabFocus(void* context,
                           HWND owner,
                           HWND viewport,
                           bool reverse) {
    if (!OwnsPinnedTabFocus(context, owner))
      return false;
    try {
      const HWND focus = GetFocus();
      if (!CanTraversePinnedTabFocus(owner, viewport) || !focus ||
          (focus != viewport && !IsChild(viewport, focus))) {
        return false;
      }
      const auto reason = reverse ? XamlSourceFocusNavigationReason::Last
                                  : XamlSourceFocusNavigationReason::First;
      entering_pinned_tab_focus_ = true;
      bool moved =
          island_.NavigateFocus(XamlSourceFocusNavigationRequest(reason))
              .WasFocusMoved();
      entering_pinned_tab_focus_ = false;
      return moved && GetForegroundWindow() == owner &&
             IsIslandTabFocused(pinned_focus_site_);
    } catch (const hresult_error& error) {
      entering_pinned_tab_focus_ = false;
      OutputDebugStringW(error.message().c_str());
      return false;
    }
  }

  bool RetirePinnedBrowser(void* context, HWND owner, bool notify) {
    if (!pinned_browser_owner_ || callbacks_.context != context ||
        (notify && (!owner || hwnd_ != owner))) {
      return false;
    }
    if (!notify)
      primary_ready_ = false;
    Close();
    return !hwnd_;
  }

  void Update(const TabDisplay* tabs,
              size_t count,
              const wchar_t* address,
              bool back,
              bool forward,
              bool loading,
              bool has_page) {
    view_->Update(tabs, count, address, back, forward, loading, has_page);
  }

  void OpenCommand(bool new_tab, const wchar_t* text) {
    view_->OpenCommandBar(
        new_tab, text,
        pinned_browser_owner_ && primary_ready_ ? hwnd_ : nullptr);
  }

  void RefreshCommandResults() {
    if (view_)
      view_->RefreshCommandResults();
  }

  void UpdateSplitCommandPreview(bool adding,
                                 double x,
                                 double y,
                                 double width,
                                 double height) {
    if (view_)
      view_->UpdateSplitCommandPreview(adding, x, y, width, height);
  }

  void ToggleSidebar() { view_->ToggleSidebar(); }

  void UpdateWorkspace(const SidebarRowDisplay* rows, size_t count) {
    view_->UpdateWorkspace(rows, count);
  }

  void UpdateSplitTabs(const TabDisplay* tabs,
                       size_t count,
                       const TabSplitDisplay* groups,
                       size_t group_count,
                       void* context,
                       SplitTabAction action) {
    if (view_)
      view_->UpdateSplitTabs(tabs, count, groups, group_count, context, action);
  }

  bool UpdatePinnedSidebar(HWND owner,
                           const SidebarRowDisplay* rows,
                           size_t count,
                           const PinnedSidebarTarget* targets,
                           size_t target_count,
                           void* context,
                           PinnedSidebarDispatch action) {
    if (!OwnsPinnedTabFocus(context, owner) || !primary_ready_ ||
        primary_close_queued_ || !view_ || callbacks_.workspace_action ||
        (count && (!rows || !action)) || (target_count && !targets)) {
      return false;
    }
    view_->UpdatePinnedSidebar({rows, count}, {targets, target_count}, context,
                               count ? action : nullptr);
    return true;
  }

  bool ConfigurePinnedSidebarPreferences(HWND owner,
                                         void* context,
                                         bool visible,
                                         bool right,
                                         SavePinnedSidebarPreference save) {
    if (!OwnsPinnedTabFocus(context, owner) || !view_ ||
        callbacks_.workspace_action ||
        (save && (!primary_ready_ || primary_close_queued_))) {
      return false;
    }
    return view_->ConfigurePinnedSidebarPreferences(context, visible, right,
                                                    save);
  }

  void UpdateSpacePicker(const SidebarRowDisplay* rows,
                         size_t count,
                         void* context,
                         SelectSpaceFromPicker select) {
    if (view_ && !callbacks_.workspace_action)
      view_->UpdateSpacePicker(rows, count, context, select);
  }

  void FocusEmptyPage() {
    if (view_ && !callbacks_.workspace_action && hwnd_ &&
        GetForegroundWindow() == hwnd_) {
      view_->FocusEmptyPage();
    }
  }

  void UpdateSpaceStyle(const SpaceStyleDisplay& style) {
    if (view_->UpdateSpaceStyle(style))
      ApplyTheme();
  }

  bool QuickViewViewport(HWND target, RECT& viewport) const {
    return view_ && view_->QuickViewViewport(target, viewport);
  }

  HWND OpenQuickView(void* context,
                     void (*close)(void*),
                     const RECT& source,
                     bool external_actions = false) {
    return view_
               ? view_->OpenQuickView(context, close, source, external_actions)
               : nullptr;
  }

  void PositionQuickView(const RECT& source) {
    if (view_)
      view_->PositionQuickView(source);
  }

  void SetQuickViewOrigin(const wchar_t* origin) {
    if (view_)
      view_->SetQuickViewOrigin(origin);
  }

  void SetQuickViewPrompt(bool presented) {
    if (view_)
      view_->SetQuickViewPrompt(presented);
  }

  void CloseQuickView() {
    if (view_)
      view_->CloseQuickView();
  }

  void BindQuickViewPromotion(void* context, void (*promote)(void*)) {
    if (view_)
      view_->BindQuickViewPromotion(context, promote);
  }

  void UpdateQuickViewPromotion(bool ready, const wchar_t* error) {
    if (view_)
      view_->UpdateQuickViewPromotion(ready, error);
  }

  void BindRecentTabs(void* context, RecentTabsActionCallback action) {
    if (view_)
      view_->BindRecentTabs(context, action);
  }

  bool OpenRecentTabs() { return view_ && view_->OpenRecentTabs(); }

  void UpdateRecentTabs(const RecentTabDisplay* rows, size_t count) {
    if (view_)
      view_->UpdateRecentTabs(rows, count);
  }

  void CloseRecentTabs() {
    if (view_)
      view_->CloseRecentTabs();
  }

  void BindSettings(void* context, void (*open)(void*)) {
    if (Windowed() && view_)
      view_->BindSettings(context, open);
  }

  bool OpenSettings(SettingsValues values,
                    void* context,
                    bool (*apply)(void*, Setting, bool),
                    void (*closed)(void*)) {
    return Windowed() && hwnd_ && view_ && view_->PrepareSettings() &&
           settings_.Open(hwnd_, values, context, apply,
                          [this, context, closed] {
                            if (view_ && !view_->HasPage())
                              view_->FocusEmptyPage();
                            else
                              closed(context);
                          });
  }

  void UpdateSettings(SettingsValues values) { settings_.Update(values); }

  void BindWebsiteProfiles(WebsiteProfileSettingsCallbacks callbacks) {
    settings_.BindWebsiteProfiles(callbacks);
  }

  void BindArchive(void* context, ArchiveActionCallback action) {
    if (view_)
      view_->BindArchive(context, action);
  }

  void BindDownloadLibrary(void* context, DownloadLibraryCallback action) {
    if (view_)
      view_->BindDownloadLibrary(context, action);
  }

  void SetDownloadLibraryAvailable(bool available) {
    if (view_)
      view_->SetDownloadLibraryAvailable(available);
  }

  void BindLibraryRail(void* context, LibrarySectionCallback action) {
    if (view_)
      view_->BindLibraryRail(context, action);
  }

  void SelectLibrarySection(LibrarySection section, const wchar_t* query) {
    if (view_)
      view_->SelectLibrarySection(section, query);
  }

  void CloseLibrary(bool focus_empty) {
    if (view_)
      view_->CloseLibrary(focus_empty);
  }

  bool OpenDownloadLibrary() {
    return Windowed() && hwnd_ && view_ && !settings_.open() &&
           view_->OpenDownloadLibrary();
  }

  void CloseDownloadLibrary(bool focus_empty) {
    if (view_)
      view_->CloseDownloadLibrary(focus_empty);
  }

  void UpdateDownloadLibrary(const CompletedDownloadDisplay* rows,
                             size_t count,
                             const wchar_t* message,
                             bool more,
                             const uint64_t* reveal_tokens = nullptr,
                             const double* started = nullptr) {
    if (view_)
      view_->UpdateDownloadLibrary(rows, count, message, more, reveal_tokens,
                                   started);
  }

  void BindReopenArchive(void* context,
                         void (*reopen)(void*),
                         bool (*available)(void*)) {
    if (view_)
      view_->BindReopenArchive(context, reopen, available);
  }

  bool CanReopenArchive() const {
    return Windowed() && hwnd_ && view_ && view_->CanReopenArchive() &&
           !settings_.open();
  }

  void ReopenArchiveStatus(const wchar_t* message) {
    if (view_)
      view_->ReopenArchiveStatus(message);
  }

  bool OpenArchive() { return view_ && view_->OpenArchive(); }

  void CloseArchive() {
    if (view_)
      view_->CloseArchive();
  }

  void UpdateArchive(const ArchiveRowDisplay* rows,
                     size_t count,
                     const wchar_t* message,
                     bool restoring) {
    if (view_)
      view_->UpdateArchive(rows, count, message, restoring);
  }

  void ShowWorkspaceStatus(const wchar_t* message) {
    view_->ShowWorkspaceStatus(message);
  }

  bool ShowFind(bool focus) { return view_->ShowFind(focus); }
  void HideFind() { view_->HideFind(); }
  void UpdateFind(int total, int active) { view_->UpdateFind(total, active); }
  void UpdateDownloads(const DownloadDisplay* rows,
                       size_t count,
                       size_t active,
                       double progress) {
    view_->UpdateDownloads(rows, count, active, progress);
  }

  void UpdateSplitRing(double x,
                       double y,
                       double width,
                       double height,
                       bool visible) {
    view_->UpdateSplitRing(x, y, width, height, visible);
  }

  void ConfirmUnload(bool is_reload,
                     void* context,
                     void (*resolved)(void*, bool),
                     const wchar_t* page_origin = nullptr) {
    if (!view_ || !view_->Root().XamlRoot() || unload_dialog_) {
      resolved(context, false);
      return;
    }
    ContentDialog dialog;
    dialog.XamlRoot(view_->Root().XamlRoot());
    dialog.Title(
        box_value(is_reload ? L"Reload this page?" : L"Leave this page?"));
    constexpr auto warning = L"Changes you made may not be saved.";
    if (page_origin && *page_origin) {
      StackPanel content;
      content.Spacing(4);
      TextBlock message;
      message.Text(warning);
      message.TextWrapping(TextWrapping::Wrap);
      content.Children().Append(message);
      TextBlock page;
      page.Text(hstring(std::wstring(L"Page: ") + page_origin));
      page.TextWrapping(TextWrapping::Wrap);
      content.Children().Append(page);
      dialog.Content(content);
    } else {
      dialog.Content(box_value(warning));
    }
    dialog.PrimaryButtonText(is_reload ? L"Reload" : L"Leave");
    dialog.CloseButtonText(L"Stay");
    dialog.DefaultButton(ContentDialogButton::Close);
    unload_dialog_ = dialog;
    view_->SetUnloadPromptPresented(true);
    try {
      auto operation = dialog.ShowAsync();
      operation.Completed(
          [this, context, resolved](const auto& completed, const auto status) {
            const bool approved =
                status == Windows::Foundation::AsyncStatus::Completed &&
                completed.GetResults() == ContentDialogResult::Primary;
            unload_dialog_ = nullptr;
            if (view_)
              view_->SetUnloadPromptPresented(false);
            resolved(context, approved);
          });
    } catch (const hresult_error&) {
      unload_dialog_ = nullptr;
      view_->SetUnloadPromptPresented(false);
      resolved(context, false);
    }
  }

  void CancelUnload() {
    if (unload_dialog_)
      unload_dialog_.Hide();
  }

  void RequestClose() {
    if (primary_lifetime_ && hwnd_) {
      const auto queue =
          Microsoft::UI::Dispatching::DispatcherQueue::GetForCurrentThread();
      const auto lifetime = std::weak_ptr<int>(primary_lifetime_);
      if (queue && queue.TryEnqueue([this, lifetime] {
            if (lifetime.lock())
              Close();
          })) {
        return;
      }
    }
    if (native_ && hwnd_) {
      native_.DispatcherQueue().TryEnqueue([this] { Close(); });
      return;
    }
    Close();
  }

  HWND hwnd() const { return hwnd_; }

  bool SetVisibilityForPrivateWindow(bool visible, bool activate) {
    if (!hwnd_)
      return false;
    try {
      const auto window = native_ ? native_.AppWindow() : primary_app_window_;
      if (!window)
        return false;
      if (visible)
        window.Show(activate);
      else
        window.Hide();
      return window.IsVisible() == visible &&
             (IsWindowVisible(hwnd_) != FALSE) == visible;
    } catch (const hresult_error&) {
      return false;
    }
  }

  void BindGlance(void* context, void (*open)(void*)) {
    if (view_)
      view_->BindGlance(context, open);
  }

  void BindPrivate(void* context, void (*open)(void*)) {
    if (Windowed() && view_)
      view_->BindPrivate(context, open);
  }

  bool CanOpenPrivate() const {
    return Windowed() && view_ && view_->CanOpenPrivate() && !settings_.open();
  }
  void BindPageActions(void* context, PageActionCallback action) {
    if (Windowed() && view_)
      view_->BindPageActions(context, action);
  }

  void UpdatePageActions(const PageActionDisplay* display) {
    if (view_)
      view_->UpdatePageActions(display);
  }

  void SetPageActionDevTools(bool available) {
    if (view_)
      view_->SetPageActionDevTools(available);
  }

  bool OpenPageActions() {
    return Windowed() && view_ && !settings_.open() && view_->OpenPageActions();
  }

  bool PageActionsOpen() const { return view_ && view_->PageActionsOpen(); }

  bool CanRestorePageFocus(HWND owner) const {
    return owner && owner == hwnd_ && Windowed() && view_ &&
           !settings_.open() && !unload_dialog_ && view_->CanRestorePageFocus();
  }

  bool CanUsePageHistory(HWND owner) const {
    return owner && owner == hwnd_ && view_ && !settings_.open() &&
           !unload_dialog_ && view_->CanUsePageHistory();
  }

  bool EnableSpaceEditorAutosave(HWND owner) {
    return owner && owner == hwnd_ && IsPrimaryIsland() && view_ &&
           view_->EnableSpaceEditorAutosave();
  }

  bool BindPinnedSpaceEditor(HWND owner,
                             void* context,
                             CanEditPinnedSpace can_edit) {
    if (!OwnsPinnedTabFocus(context, owner) || !view_ ||
        callbacks_.workspace_action || !callbacks_.edit_space_style ||
        (can_edit && (!primary_ready_ || primary_close_queued_))) {
      return false;
    }
    if (can_edit) {
      if (!EnableSpaceEditorAutosave(owner))
        return false;
      if (!sidebar_pointer_timer_)
        sidebar_pointer_timer_ = SetTimer(owner, 1, 25, nullptr);
      if (!sidebar_pointer_timer_)
        return false;
    }
    if (can_edit) {
      view_->BindPinnedSpaceEditor(context, can_edit, [this, owner] {
        return hwnd_ == owner && primary_ready_ && !primary_close_queued_ &&
               IsWindowEnabled(owner) &&
               PrimaryOwnsActivation(GetForegroundWindow());
      });
    } else {
      view_->BindPinnedSpaceEditor(context, nullptr, {});
    }
    return true;
  }

  void BindOrdinaryTabReorder(HWND owner,
                              OrdinaryTabReorderCallbacks callbacks) {
    if (owner && owner == hwnd_ && IsPrimaryIsland() && view_ &&
        callbacks.generation && callbacks.move) {
      view_->BindOrdinaryTabReorder(owner, callbacks);
    }
  }

  void BindInlineTabRename(HWND owner, InlineTabRenameCallbacks callbacks) {
    if (owner && owner == hwnd_ && IsPrimaryIsland() && view_ &&
        callbacks.begin && callbacks.finish) {
      view_->BindInlineTabRename(owner, callbacks);
    }
  }

  void UpdatePinnedReturns(HWND owner,
                           std::span<const PinnedReturnDisplay> rows,
                           void* context,
                           RequestPinnedReturn request) {
    if (!view_ || owner != hwnd_)
      return;
    if (pinned_browser_owner_ && (!OwnsPinnedTabFocus(context, owner) ||
                                  !primary_ready_ || primary_close_queued_)) {
      return;
    }
    view_->UpdatePinnedReturns(owner, rows, context, request);
  }

  bool FinishSpaceEdit(HWND owner) {
    return owner && owner == hwnd_ && view_ &&
           (!pinned_browser_owner_ ||
            (primary_ready_ && GetWindowThreadProcessId(owner, nullptr) ==
                                   GetCurrentThreadId())) &&
           view_->FinishSpaceEdit();
  }

  void ClosePageActions() {
    if (view_)
      view_->ClosePageActions();
  }

  void BindRegularChild(void* context, void (*open)(void*)) {
    if (Windowed() && view_)
      view_->BindRegularChild(context, open);
  }

  void BindShowTabInWindow(void* context, CanShowTabInWindow can_show) {
    if (Windowed() && view_) {
      view_->BindShowTabInWindow([context, can_show](const char* id) {
        return can_show(context, id);
      });
    }
  }

  void ConfigureRegularChild(HWND parent, bool right, bool sidebar_visible) {
    regular_child_parent_ = parent;
    if (native_)
      native_.Title(L"Aven — New Window");
    RECT source{}, work{};
    MONITORINFO display{sizeof(MONITORINFO)};
    if (GetWindowRect(parent, &source) &&
        GetMonitorInfoW(MonitorFromWindow(parent, MONITOR_DEFAULTTONEAREST),
                        &display)) {
      work = display.rcWork;
      const int offset = MulDiv(22, GetDpiForWindow(parent), 96);
      if (source.left + offset >= work.left &&
          source.top + offset >= work.top &&
          source.right + offset <= work.right &&
          source.bottom + offset <= work.bottom) {
        const auto app_window =
            native_ ? native_.AppWindow() : primary_app_window_;
        if (app_window) {
          app_window.MoveAndResize({source.left + offset, source.top + offset,
                                    source.right - source.left,
                                    source.bottom - source.top});
        } else {
          SetWindowPos(hwnd_, nullptr, source.left + offset,
                       source.top + offset, source.right - source.left,
                       source.bottom - source.top,
                       SWP_NOACTIVATE | SWP_NOZORDER);
        }
      }
    }
    view_->ConfigureRegularChild(right, sidebar_visible);
    Resize();
  }

  void SetRegularChildCommand(bool open, const wchar_t* address) {
    if (!view_ || !hwnd_)
      return;
    if (!open) {
      view_->CloseRegularChildCommand();
      return;
    }
    if (!pinned_browser_owner_) {
      view_->OpenCommandBar(true, address);
      return;
    }
    const HWND owner = hwnd_;
    try {
      if (!CanFocusPinnedChild(owner))
        return;
      const bool blank = !view_->HasPage();
      view_->OpenCommandBar(true, address, owner);
      if (!blank || !CanFocusPinnedChild(owner) || view_->HasPage())
        return;

      // The inline TextBox must participate in layout before entering XAML.
      const HWND site = Microsoft::UI::GetWindowFromWindowId(site_.WindowId());
      if (!site || GetParent(site) != owner ||
          GetWindowThreadProcessId(site, nullptr) != GetCurrentThreadId() ||
          !IsWindowVisible(site) || !IsWindowEnabled(site)) {
        return;
      }
      const auto owns_site_focus = [owner, site] {
        const HWND focus = GetFocus();
        return GetParent(site) == owner &&
               (focus == site || IsChild(site, focus));
      };
      if (!owns_site_focus()) {
        const auto root = view_->Root().XamlRoot();
        const auto content = root ? root.ContentIsland() : nullptr;
        if (!content)
          return;
        using Microsoft::UI::Input::InputFocusController;
        const auto focus_controller =
            InputFocusController::GetForIsland(content);
        if (!focus_controller || !focus_controller.TrySetFocus() ||
            !focus_controller.HasFocus()) {
          return;
        }
      }
      if (!CanFocusPinnedChild(owner) || !owns_site_focus())
        return;
      const HWND native_focus = GetFocus();
      const auto lifetime = std::weak_ptr<int>(primary_lifetime_);
      view_->FocusPinnedChildCommand(
          [this, lifetime, owner, site, native_focus] {
            return !lifetime.expired() && CanFocusPinnedChild(owner) &&
                   !view_->HasPage() && GetParent(site) == owner &&
                   (native_focus == site || IsChild(site, native_focus)) &&
                   GetFocus() == native_focus && IsWindowVisible(site) &&
                   IsWindowEnabled(site);
          });
    } catch (const hresult_error& error) {
      OutputDebugStringW(error.message().c_str());
    }
  }

  bool RefreshPinnedChildCommand(void* context) {
    const HWND owner = hwnd_;
    return context && OwnsPinnedTabFocus(context, owner) &&
           CanUsePinnedChildCommand(owner) &&
           view_->RefreshPinnedChildCommand();
  }

  bool SetPinnedChildBackdrop(void* context, const SpaceStyleDisplay& style) {
    if (!context || !OwnsPinnedTabFocus(context, hwnd_) ||
        !regular_child_parent_ || !regular_callbacks_armed_ ||
        !primary_ready_ || regular_close_queued_ || primary_close_queued_ ||
        !view_ || !island_ || !IsChildBackdropStyle(style)) {
      return false;
    }
    if (view_->SetSpaceBackdrop(style))
      ApplyTheme();
    return true;
  }

  void ActivateRegularChild(const AvenWindow* primary) {
    if (pinned_browser_owner_) {
      const HWND owner = hwnd_;
      const HWND parent = regular_child_parent_;
      const auto child_ready = [this, owner] {
        return owner && hwnd_ == owner && primary_ready_ &&
               regular_callbacks_armed_ && !regular_close_queued_ &&
               !primary_close_queued_ && IsWindowEnabled(owner);
      };
      const DWORD thread = GetCurrentThreadId();
      if (!parent || !primary || primary->hwnd_ != parent ||
          !primary->pinned_browser_owner_ || !primary->primary_ready_ ||
          primary->primary_close_queued_ || !child_ready() ||
          GetWindowThreadProcessId(parent, nullptr) != thread ||
          GetWindowThreadProcessId(owner, nullptr) != thread) {
        return;
      }
      const HWND foreground = GetForegroundWindow();
      if (foreground != owner &&
          (foreground != parent || !IsWindowEnabled(parent))) {
        return;
      }
      if (IsIconic(owner))
        ShowWindow(owner, SW_RESTORE);
      else if (!IsWindowVisible(owner))
        ShowWindow(owner, SW_SHOWNOACTIVATE);
      if (child_ready() && IsWindowVisible(owner) && !IsIconic(owner) &&
          GetForegroundWindow() == parent && IsWindowEnabled(parent)) {
        SetActiveWindow(owner);
      }
      return;
    }
    if (native_ && hwnd_)
      native_.Activate();
    else if (primary_lifetime_ && hwnd_)
      ShowWindow(hwnd_, IsIconic(hwnd_) ? SW_RESTORE : SW_SHOW);
  }

  bool can_retire_regular_window() const {
    return regular_closed_ && !regular_callbacks_armed_;
  }
  void ArmRegularCallbacks() { regular_callbacks_armed_ = true; }

  bool RequestRegularClose(std::weak_ptr<AvenWindow> owner) {
    if (!Windowed() || !hwnd_)
      return false;
    if (regular_close_queued_)
      return true;
    const auto queue =
        Microsoft::UI::Dispatching::DispatcherQueue::GetForCurrentThread();
    regular_close_queued_ = queue && queue.TryEnqueue([owner] {
      if (const auto window = owner.lock(); window && window->hwnd_) {
        const auto foreground = GetForegroundWindow();
        const auto parent = window->regular_child_parent_;
        if (parent && foreground &&
            (foreground == window->hwnd_ ||
             GetWindow(foreground, GW_OWNER) == window->hwnd_) &&
            IsWindowVisible(parent) && !IsIconic(parent) &&
            GetWindowThreadProcessId(parent, nullptr) == GetCurrentThreadId()) {
          SetActiveWindow(parent);
        }
        window->Close();
      }
    });
    return regular_close_queued_;
  }

  void Close() {
    settings_.Close();
    if (sidebar_pointer_timer_ && hwnd_) {
      KillTimer(hwnd_, sidebar_pointer_timer_);
      sidebar_pointer_timer_ = 0;
    }
    if (primary_lifetime_) {
      const bool notify = std::exchange(primary_ready_, false);
      UnbindPinnedTabFocus();
      if (view_) {
        if (unload_dialog_)
          unload_dialog_.Hide();
        view_->CloseCommandOverlay();
      }
      if (hwnd_ && !DestroyWindow(hwnd_)) {
        primary_ready_ = notify;
        OutputDebugStringW(L"Could not retire the primary browser HWND.\n");
        return;
      }
      view_.reset();
      primary_lifetime_.reset();
      if (regular_child_parent_) {
        regular_closed_ = true;
        if (notify && regular_callbacks_armed_)
          callbacks_.closed(callbacks_.context);
        regular_callbacks_armed_ = false;
      } else if (notify) {
        callbacks_.closed(callbacks_.context);
        // Chromium releases the outer App loop after its own loop returns.
        if (pinned_browser_owner_)
          return;
        const auto queue =
            Microsoft::UI::Dispatching::DispatcherQueue::GetForCurrentThread();
        if (queue)
          queue.EnqueueEventLoopExit();
        else
          PostQuitMessage(0);
      }
      return;
    }
    if (view_) {
      if (unload_dialog_)
        unload_dialog_.Hide();
      view_->CloseCommandOverlay();
      view_->Root().LayoutUpdated(layout_updated_);
      view_->Root().ActualThemeChanged(theme_changed_);
      if (native_ && hwnd_)
        native_.Content(nullptr);
      else if (island_initialized_)
        island_.Content(nullptr);
      view_.reset();
    }
    if (native_) {
      if (hwnd_)
        native_.Close();
      return;
    }
    if (island_initialized_) {
      if (site_)
        site_.Hide();
      island_.Close();
      site_ = nullptr;
      island_initialized_ = false;
      island_ = nullptr;
    }
    if (hwnd_)
      DestroyWindow(hwnd_);
  }

 private:
  bool CanFocusPinnedChild(HWND owner) const {
    return GetForegroundWindow() == owner && CanUsePinnedChildCommand(owner);
  }

  bool CanUsePinnedChildCommand(HWND owner) const {
    return regular_child_parent_ && regular_callbacks_armed_ &&
           !regular_close_queued_ && !primary_close_queued_ && primary_ready_ &&
           view_ && island_ && site_ && hwnd_ == owner &&
           IsWindowVisible(owner) && IsWindowEnabled(owner) &&
           !settings_.open() && view_->CanOpenPinnedChildCommand();
  }

  bool OwnsPinnedTabFocus(void* context, HWND owner) const {
    return pinned_browser_owner_ && callbacks_.context == context && owner &&
           owner == hwnd_ &&
           GetWindowThreadProcessId(owner, nullptr) == GetCurrentThreadId();
  }

  bool CanTraversePinnedTabFocus(HWND owner, HWND viewport) const {
    return !entering_pinned_tab_focus_ && !primary_close_queued_ &&
           primary_ready_ && viewport && viewport == pinned_focus_viewport_ &&
           GetParent(viewport) == owner && IsWindowVisible(viewport) &&
           IsWindowEnabled(viewport) && IsWindowEnabled(owner) &&
           GetForegroundWindow() == owner && CanRestorePageFocus(owner);
  }

  bool IsIslandTabFocused(HWND site) const {
    const HWND focus = GetFocus();
    if (!site || !focus || (focus != site && !IsChild(site, focus)) ||
        !island_.HasFocus()) {
      return false;
    }
    const auto root = view_->Root().XamlRoot();
    return root && FocusManager::GetFocusedElement(root);
  }

  void UnbindPinnedTabFocus() {
    pinned_focus_viewport_ = nullptr;
    pinned_focus_site_ = nullptr;
    pinned_take_focus_.revoke();
  }

  bool RememberPrimaryFrame() {
    if (!placement_moved_ || !primary_ready_ || !IsWindowVisible(hwnd_) ||
        IsIconic(hwnd_) || IsZoomed(hwnd_)) {
      return false;
    }
    using Microsoft::UI::Windowing::AppWindowPresenterKind;
    if (primary_app_window_) {
      const auto presenter = primary_app_window_.Presenter();
      if (presenter && presenter.Kind() == AppWindowPresenterKind::FullScreen)
        return false;
    }
    RECT frame{};
    if (!GetWindowRect(hwnd_, &frame) || IsRectEmpty(&frame))
      return false;
    primary_normal_frame_ = frame;
    return true;
  }

  void BindRegularClose(std::weak_ptr<AvenWindow> owner) {
    native_.SizeChanged([owner](auto&&, auto&&) {
      if (const auto window = owner.lock())
        window->Resize();
    });
    native_.Activated([owner](auto&&, const WindowActivatedEventArgs& args) {
      if (const auto window = owner.lock();
          window && window->view_ &&
          args.WindowActivationState() == WindowActivationState::Deactivated) {
        window->view_->Deactivate();
      }
    });
    native_.AppWindow().Closing([owner](auto&&, const auto& args) {
      args.Cancel(true);
      const auto window = owner.lock();
      if (!window || !window->regular_callbacks_armed_ ||
          window->regular_close_queued_ || window->regular_decision_queued_)
        return;
      window->regular_decision_queued_ =
          window->native_.DispatcherQueue().TryEnqueue([owner] {
            const auto target = owner.lock();
            if (!target || !target->hwnd_)
              return;
            if (!target->regular_close_queued_) {
              target->callbacks_.action(target->callbacks_.context,
                                        Action::kCloseWindow, 0);
            }
            target->regular_decision_queued_ = false;
          });
    });
    native_.Closed([owner](auto&&, auto&&) {
      if (const auto window = owner.lock()) {
        window->hwnd_ = nullptr;
        if (window->regular_callbacks_armed_)
          window->callbacks_.closed(window->callbacks_.context);
        window->regular_callbacks_armed_ = false;
        window->regular_closed_ = true;
      }
    });
  }

  void Build() {
    const bool native = Windowed();
    view_callbacks_ = callbacks_;
    view_callbacks_.context = this;
    view_callbacks_.action = [](void* context, Action action, size_t index) {
      auto& host = *static_cast<AvenWindow*>(context);
      host.callbacks_.action(host.callbacks_.context, action, index);
    };
    view_callbacks_.resolve = [](void* context, const wchar_t* text,
                                 bool* valid) {
      auto& host = *static_cast<AvenWindow*>(context);
      return host.callbacks_.resolve(host.callbacks_.context, text, valid);
    };
    view_callbacks_.submit = [](void* context) {
      auto& host = *static_cast<AvenWindow*>(context);
      host.callbacks_.submit(host.callbacks_.context);
    };
    view_callbacks_.layout = [](void* context, int x, int y, int width,
                                int height, bool visible) {
      auto& host = *static_cast<AvenWindow*>(context);
      if (!host.hwnd_)
        return;
      const double scale = host.Scale();
      const auto pixels = [scale](int value) {
        return static_cast<int>(std::round(value * scale));
      };
      host.callbacks_.layout(host.callbacks_.context, pixels(x), pixels(y),
                             pixels(width), pixels(height), visible);
    };
    if (callbacks_.clip_page) {
      view_callbacks_.clip_page = [](void* context, double leading,
                                     double trailing) {
        auto& host = *static_cast<AvenWindow*>(context);
        host.callbacks_.clip_page(host.callbacks_.context, leading, trailing);
      };
    }
    if (callbacks_.workspace_action) {
      view_callbacks_.workspace_action =
          [](void* context, WorkspaceCommand action, const char* id,
             const wchar_t* value) {
            auto& host = *static_cast<AvenWindow*>(context);
            host.callbacks_.workspace_action(host.callbacks_.context, action,
                                             id, value);
          };
    }
    if (callbacks_.command_results && callbacks_.command_submit) {
      view_callbacks_.command_results = [](void* context, const wchar_t* query,
                                           int move, bool clear_provider,
                                           void* sink, CommandResults results) {
        auto& host = *static_cast<AvenWindow*>(context);
        host.callbacks_.command_results(host.callbacks_.context, query, move,
                                        clear_provider, sink, results);
      };
      view_callbacks_.command_submit = [](void* context, size_t index,
                                          bool use_index, bool provider_only) {
        auto& host = *static_cast<AvenWindow*>(context);
        return host.callbacks_.command_submit(host.callbacks_.context, index,
                                              use_index, provider_only);
      };
    }
    if (callbacks_.edit_space_style) {
      view_callbacks_.edit_space_style = [](void* context,
                                            const SpaceStyleDisplay& style) {
        auto& host = *static_cast<AvenWindow*>(context);
        return host.callbacks_.edit_space_style(host.callbacks_.context, style);
      };
    }
    if (callbacks_.find && callbacks_.dismiss_find) {
      view_callbacks_.find = [](void* context, const wchar_t* query,
                                bool forward, bool next) {
        auto& host = *static_cast<AvenWindow*>(context);
        host.callbacks_.find(host.callbacks_.context, query, forward, next);
      };
      view_callbacks_.dismiss_find = [](void* context) {
        auto& host = *static_cast<AvenWindow*>(context);
        host.callbacks_.dismiss_find(host.callbacks_.context);
      };
    }
    if (callbacks_.download_action) {
      view_callbacks_.download_action = [](void* context, DownloadAction action,
                                           uint64_t id) {
        auto& host = *static_cast<AvenWindow*>(context);
        host.callbacks_.download_action(host.callbacks_.context, action, id);
      };
    }
    view_ = std::make_unique<winui::AvenView>(
        view_callbacks_, native ? hwnd_ : nullptr,
        pinned_browser_owner_ && callbacks_.clip_page);
    theme_changed_ = view_->Root().ActualThemeChanged(
        [this](auto&&, auto&&) { ApplyTheme(); });
    layout_updated_ = view_->Root().LayoutUpdated(
        [this](auto&&, auto&&) { UpdateTitleBarRegions(); });
  }

  void ApplyTheme() {
    if (!view_)
      return;
    view_->ApplyTheme();
    if (!custom_title_bar_)
      return;
    auto title = Caption();
    const auto foreground = view_->CaptionForeground();
    const auto boxed = [](Windows::UI::Color color) {
      return box_value(color)
          .as<Windows::Foundation::IReference<Windows::UI::Color>>();
    };
    title.ButtonForegroundColor(boxed(foreground));
    title.ButtonBackgroundColor(boxed({0, 0, 0, 0}));
    title.ButtonInactiveBackgroundColor(boxed({0, 0, 0, 0}));
  }

  double Scale() const { return std::max(96u, GetDpiForWindow(hwnd_)) / 96.0; }

  bool Windowed() const { return native_ || primary_lifetime_; }

  Microsoft::UI::Windowing::AppWindowTitleBar Caption() const {
    return (native_ ? native_.AppWindow() : primary_app_window_).TitleBar();
  }

  void Resize() {
    if (!view_ || !hwnd_)
      return;
    RECT rect{};
    GetClientRect(hwnd_, &rect);
    if (site_ && rect.right > 0 && rect.bottom > 0) {
      site_.MoveAndResize({0, 0, rect.right, rect.bottom});
      site_.MoveInZOrderAtBottom();
    }
    const double scale = Scale();
    if (custom_title_bar_) {
      const auto title = Caption();
      view_->SetCaptionMetrics(title.LeftInset() / scale,
                               title.Height() / scale);
      view_->Resize(rect.right / scale, rect.bottom / scale,
                    title.RightInset() / scale);
    } else {
      view_->SetCaptionMetrics(0, 0);
      view_->Resize(rect.right / scale, rect.bottom / scale, 0);
    }
  }

  void UpdateTitleBarRegions() {
    if (!custom_title_bar_ || !hwnd_ || !view_ || !view_->Root().XamlRoot())
      return;
    using namespace Microsoft::UI::Input;
    std::vector<Windows::Graphics::RectInt32> next;
    const double scale = Scale();
    for (const auto& control : view_->TitleControls()) {
      if (control.Visibility() != Visibility::Visible ||
          control.ActualWidth() <= 0 || control.ActualHeight() <= 0)
        continue;
      const auto bounds =
          control.TransformToVisual(view_->Root())
              .TransformBounds({0, 0, static_cast<float>(control.ActualWidth()),
                                static_cast<float>(control.ActualHeight())});
      const int left = static_cast<int>(std::floor(bounds.X * scale));
      const int top = static_cast<int>(std::floor(bounds.Y * scale));
      next.push_back(
          {left, top,
           static_cast<int>(std::ceil((bounds.X + bounds.Width) * scale)) -
               left,
           static_cast<int>(std::ceil((bounds.Y + bounds.Height) * scale)) -
               top});
    }
    if (next == title_regions_)
      return;
    title_regions_ = std::move(next);
    try {
      if (primary_lifetime_) {
        const auto title = Caption();
        RECT client{};
        GetClientRect(hwnd_, &client);
        const auto left = title.LeftInset();
        const Windows::Graphics::RectInt32 caption{
            left, 0,
            std::max(
                0, static_cast<int>(client.right) - left - title.RightInset()),
            std::max(title.Height(), static_cast<int>(std::ceil(
                                         winui::kCaptionHeight * scale)))};
        title_input_.SetRegionRects(NonClientRegionKind::Caption,
                                    {&caption, 1});
      }
      title_input_.SetRegionRects(NonClientRegionKind::Passthrough,
                                  title_regions_);
    } catch (const hresult_error&) {
      UseSystemTitleBar();
      Resize();
    }
  }

  void UseSystemTitleBar() {
    custom_title_bar_ = false;
    title_input_ = nullptr;
    title_regions_.clear();
    if (native_)
      native_.ExtendsContentIntoTitleBar(false);
    else if (primary_app_window_)
      Caption().ExtendsContentIntoTitleBar(false);
  }

  bool PrimaryOwnsActivation(HWND active) const {
    if (active == hwnd_)
      return true;
    if (!active || GetAncestor(active, GA_ROOTOWNER) != hwnd_ ||
        GetWindowThreadProcessId(active, nullptr) != GetCurrentThreadId()) {
      return false;
    }
    const auto style = GetWindowLongPtrW(active, GWL_STYLE);
    return (style & WS_POPUP) && !(style & (WS_CAPTION | WS_THICKFRAME));
  }

  void DeferPrimaryDeactivation() {
    const auto queue =
        Microsoft::UI::Dispatching::DispatcherQueue::GetForCurrentThread();
    const auto lifetime = std::weak_ptr<int>(primary_lifetime_);
    if (queue) {
      queue.TryEnqueue([this, lifetime] {
        if (!lifetime.lock() || !primary_ready_ || !view_)
          return;
        if (PrimaryOwnsActivation(GetForegroundWindow()))
          return;
        try {
          view_->Deactivate(true);
        } catch (const hresult_error& error) {
          OutputDebugStringW(error.message().c_str());
        }
      });
    }
  }

  static LRESULT CALLBACK WindowSubclass(HWND hwnd,
                                         UINT message,
                                         WPARAM wparam,
                                         LPARAM lparam,
                                         UINT_PTR id,
                                         DWORD_PTR data) {
    auto* self = reinterpret_cast<AvenWindow*>(data);
    try {
      if (message == WM_TIMER && wparam == self->sidebar_pointer_timer_ &&
          self->view_) {
        const HWND active = GetForegroundWindow();
        if (active == hwnd) {
          POINT pointer{};
          if (GetCursorPos(&pointer) && ScreenToClient(hwnd, &pointer)) {
            const double scale = self->Scale();
            self->view_->TrackSidebarPointer(
                pointer.x / scale, pointer.y / scale,
                (GetAsyncKeyState(VK_LBUTTON) & 0x8000) != 0);
          }
        } else if (active && self->primary_ready_ &&
                   self->view_->SpaceAutosavePresented() &&
                   !self->PrimaryOwnsActivation(active)) {
          // A floating WinUI popup can lose activation without the main HWND
          // receiving another WM_ACTIVATE.
          self->view_->DeactivateSpaceEditor();
        }
        return 0;
      }
    } catch (const hresult_error& error) {
      OutputDebugStringW(error.message().c_str());
      return 0;
    }
    const auto result = DefSubclassProc(hwnd, message, wparam, lparam);
    try {
      switch (message) {
        case WM_GETMINMAXINFO: {
          auto* limits = reinterpret_cast<MINMAXINFO*>(lparam);
          const UINT dpi = std::max(96u, GetDpiForWindow(hwnd));
          limits->ptMinTrackSize.x =
              MulDiv(desktop::appearance::kMinimumWindowWidth, dpi, 96);
          limits->ptMinTrackSize.y =
              MulDiv(desktop::appearance::kMinimumWindowHeight, dpi, 96);
          break;
        }
        case WM_SETTINGCHANGE:
        case WM_THEMECHANGED:
          self->ApplyTheme();
          break;
        case WM_DPICHANGED:
          self->Resize();
          break;
        case WM_WINDOWPOSCHANGED:
          if (self->view_)
            self->view_->RepositionCommandScrim();
          break;
        case WM_NCDESTROY:
          RemoveWindowSubclass(hwnd, WindowSubclass, id);
          break;
      }
    } catch (const hresult_error& error) {
      OutputDebugStringW(error.message().c_str());
    }
    return result;
  }

  static LRESULT CALLBACK PrimaryProcedure(HWND hwnd,
                                           UINT message,
                                           WPARAM wparam,
                                           LPARAM lparam) {
    if (message == WM_NCCREATE) {
      const auto* create = reinterpret_cast<const CREATESTRUCTW*>(lparam);
      auto* owner = static_cast<AvenWindow*>(create->lpCreateParams);
      owner->hwnd_ = hwnd;
      SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(owner));
    }
    auto* self =
        reinterpret_cast<AvenWindow*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (!self)
      return DefWindowProcW(hwnd, message, wparam, lparam);
    try {
      switch (message) {
        case WM_CREATE:
          self->island_ = DesktopWindowXamlSource();
          self->island_.Initialize(Microsoft::UI::GetWindowIdFromWindow(hwnd));
          self->site_ = self->island_.SiteBridge();
          self->Build();
          self->island_.Content(self->view_->Root());
          self->view_->InstallBackdrop(self->island_);
          self->Resize();
          self->site_.Show();
          return 0;
        case WM_SIZE:
          self->Resize();
          break;
        case WM_WINDOWPOSCHANGED:
          self->RememberPrimaryFrame();
          break;
        case WM_EXITSIZEMOVE:
          if (self->RememberPrimaryFrame()) {
            self->placement_moved_(self->placement_context_, hwnd,
                                   *self->primary_normal_frame_);
          }
          break;
        case WM_DPICHANGED: {
          const auto* bounds = reinterpret_cast<const RECT*>(lparam);
          SetWindowPos(hwnd, nullptr, bounds->left, bounds->top,
                       bounds->right - bounds->left,
                       bounds->bottom - bounds->top,
                       SWP_NOZORDER | SWP_NOACTIVATE);
          break;
        }
        case WM_ACTIVATE:
          if (LOWORD(wparam) == WA_INACTIVE && self->primary_ready_)
            self->DeferPrimaryDeactivation();
          break;
        case WM_CLOSE: {
          if (!self->primary_ready_ || self->primary_close_queued_ ||
              (self->regular_child_parent_ &&
               (!self->regular_callbacks_armed_ ||
                self->regular_close_queued_)))
            return 0;
          const auto queue = Microsoft::UI::Dispatching::DispatcherQueue::
              GetForCurrentThread();
          const auto lifetime = std::weak_ptr<int>(self->primary_lifetime_);
          self->primary_close_queued_ =
              queue && queue.TryEnqueue([self, lifetime] {
                if (!lifetime.lock() || !self->primary_ready_ ||
                    self->regular_close_queued_)
                  return;
                self->primary_close_queued_ = false;
                self->callbacks_.action(self->callbacks_.context,
                                        Action::kCloseWindow, 0);
              });
          return 0;
        }
        case WM_NCDESTROY: {
          SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
          self->hwnd_ = nullptr;
          self->UnbindPinnedTabFocus();
          auto island = std::exchange(self->island_, nullptr);
          auto site = std::exchange(self->site_, nullptr);
          self->primary_app_window_ = nullptr;
          if (self->view_) {
            self->view_->Root().LayoutUpdated(self->layout_updated_);
            self->view_->Root().ActualThemeChanged(self->theme_changed_);
          }
          break;
        }
      }
    } catch (const hresult_error& error) {
      OutputDebugStringW(error.message().c_str());
      if (message == WM_CREATE) {
        self->primary_open_error_ = error.code().value;
        return -1;
      }
    }
    return DefWindowProcW(hwnd, message, wparam, lparam);
  }

  static LRESULT CALLBACK Procedure(HWND window,
                                    UINT message,
                                    WPARAM wparam,
                                    LPARAM lparam) {
    if (message == WM_NCCREATE) {
      auto* create = reinterpret_cast<CREATESTRUCTW*>(lparam);
      SetWindowLongPtrW(window, GWLP_USERDATA,
                        reinterpret_cast<LONG_PTR>(create->lpCreateParams));
    }
    auto* self =
        reinterpret_cast<AvenWindow*>(GetWindowLongPtrW(window, GWLP_USERDATA));
    if (self) {
      switch (message) {
        case WM_CLOSE:
          self->callbacks_.action(self->callbacks_.context,
                                  Action::kCloseWindow, 0);
          return 0;
        case WM_SIZE:
          self->Resize();
          break;
        case WM_GETMINMAXINFO: {
          auto* limits = reinterpret_cast<MINMAXINFO*>(lparam);
          UINT dpi = std::max(96u, GetDpiForWindow(window));
          limits->ptMinTrackSize = {MulDiv(480, dpi, 96), MulDiv(360, dpi, 96)};
          return 0;
        }
        case WM_DESTROY:
          self->hwnd_ = nullptr;
          self->callbacks_.closed(self->callbacks_.context);
          break;
      }
    }
    return DefWindowProcW(window, message, wparam, lparam);
  }

  RuntimeScope runtime_;
  UiCallbacks callbacks_;
  HWND hwnd_ = nullptr;
  Microsoft::UI::Xaml::Window native_{nullptr};
  Microsoft::UI::Windowing::AppWindow primary_app_window_{nullptr};
  Microsoft::UI::Content::DesktopChildSiteBridge site_{nullptr};
  Microsoft::UI::Dispatching::DispatcherQueueController dispatcher_{nullptr};
  DesktopWindowXamlSource island_{nullptr};
  UiCallbacks view_callbacks_{};
  std::unique_ptr<winui::AvenView> view_;
  winui::SettingsWindow settings_;
  ContentDialog unload_dialog_{nullptr};
  std::vector<Windows::Graphics::RectInt32> title_regions_;
  Microsoft::UI::Input::InputNonClientPointerSource title_input_{nullptr};
  bool custom_title_bar_ = false;
  event_token theme_changed_{}, layout_updated_{};
  UINT_PTR sidebar_pointer_timer_ = 0;
  std::shared_ptr<int> primary_lifetime_;
  HRESULT primary_open_error_ = S_OK;
  bool primary_ready_ = false;
  bool pinned_browser_owner_ = false;
  HMODULE pinned_input_module_ = nullptr;
  BOOL(WINAPI* pinned_pretranslate_)(const MSG*) = nullptr;
  DesktopWindowXamlSource::TakeFocusRequested_revoker pinned_take_focus_;
  HWND pinned_focus_site_ = nullptr;
  HWND pinned_focus_viewport_ = nullptr;
  bool entering_pinned_tab_focus_ = false;
  bool primary_close_queued_ = false;
  bool island_initialized_ = false;
  void* placement_context_ = nullptr;
  PrimaryPlacementApi::Moved placement_moved_ = nullptr;
  std::optional<RECT> primary_normal_frame_;
  HWND regular_child_parent_ = nullptr;
  bool regular_close_queued_ = false;
  bool regular_decision_queued_ = false;
  bool regular_closed_ = false;
  bool regular_callbacks_armed_ = false;
};

std::unique_ptr<AvenWindow> window;
thread_local std::unordered_map<RegularWindowHandle,
                                std::shared_ptr<AvenWindow>>
    regular_windows;
std::atomic<RegularWindowHandle> next_regular_window{1};

std::shared_ptr<AvenWindow> FindRegularWindow(RegularWindowHandle handle) {
  if (!regular_window_application_active)
    return {};
  const auto found = regular_windows.find(handle);
  return found == regular_windows.end() ? nullptr : found->second;
}

const RegularWindowApi regular_window_api = {
    [](UiCallbacks callbacks) -> RegularWindowHandle {
      if (!regular_window_application_active ||
          regular_window_application_quitting || window || !callbacks.action ||
          !callbacks.resolve || !callbacks.submit || !callbacks.layout ||
          !callbacks.closed) {
        return 0;
      }
      try {
        auto instance = std::make_shared<AvenWindow>(callbacks);
        if (!instance->Open(instance))
          return 0;
        const auto handle =
            next_regular_window.fetch_add(1, std::memory_order_relaxed);
        if (!regular_windows.emplace(handle, instance).second)
          return 0;
        instance->ArmRegularCallbacks();
        return handle;
      } catch (const hresult_error& error) {
        OutputDebugStringW(error.message().c_str());
        SetLastError(static_cast<DWORD>(error.code().value));
        return 0;
      }
    },
    [](RegularWindowHandle handle) -> HWND {
      const auto instance = FindRegularWindow(handle);
      return instance ? instance->hwnd() : nullptr;
    },
    [](RegularWindowHandle handle,
       const TabDisplay* tabs,
       size_t count,
       const wchar_t* address,
       bool back,
       bool forward,
       bool loading,
       bool has_page) {
      const auto instance = FindRegularWindow(handle);
      if (!instance || !instance->hwnd() || !address || (!tabs && count))
        return false;
      for (size_t index = 0; index < count; ++index) {
        if (!tabs[index].title)
          return false;
      }
      instance->Update(tabs, count, address, back, forward, loading, has_page);
      return true;
    },
    [](RegularWindowHandle handle) {
      const auto instance = FindRegularWindow(handle);
      return instance && instance->RequestRegularClose(instance);
    },
    [](RegularWindowHandle handle) {
      const auto instance = FindRegularWindow(handle);
      return instance && instance->can_retire_regular_window() &&
             regular_windows.erase(handle) == 1;
    },
    [] {
      if (!regular_window_application_active ||
          regular_window_application_quitting || window ||
          !regular_windows.empty()) {
        return false;
      }
      const auto queue =
          Microsoft::UI::Dispatching::DispatcherQueue::GetForCurrentThread();
      if (!queue)
        return false;
      regular_window_application_quitting = true;
      queue.EnqueueEventLoopExit();
      return true;
    },
};

const UiApi api = {
    [](UiCallbacks callbacks) -> HWND {
      if (!regular_windows.empty() || regular_window_application_quitting) {
        SetLastError(ERROR_BUSY);
        return nullptr;
      }
      try {
        window = std::make_unique<AvenWindow>(callbacks);
        return window->Open();
      } catch (const hresult_error& error) {
        if (launch)
          ReportStartupError(error);
        else
          OutputDebugStringW(error.message().c_str());
        window.reset();
        SetLastError(static_cast<DWORD>(error.code().value));
        return nullptr;
      }
    },
    [] { window.reset(); },
    [](const TabDisplay* tabs,
       size_t count,
       const wchar_t* address,
       bool back,
       bool forward,
       bool loading,
       bool has_page) {
      window->Update(tabs, count, address, back, forward, loading, has_page);
    },
    [](bool new_tab, const wchar_t* text) {
      window->OpenCommand(new_tab, text);
    },
    [] { window->RequestClose(); },
    [] { window->ToggleSidebar(); },
    [](bool reload, void* context, void (*resolved)(void*, bool)) {
      window->ConfirmUnload(reload, context, resolved);
    },
    [] { window->CancelUnload(); },
    [](const SidebarRowDisplay* rows, size_t count) {
      window->UpdateWorkspace(rows, count);
    },
    [](const SpaceStyleDisplay& style) { window->UpdateSpaceStyle(style); },
    [](const wchar_t* message) { window->ShowWorkspaceStatus(message); },
    [](bool focus) { return window->ShowFind(focus); },
    [] { window->HideFind(); },
    [](int total, int active) { window->UpdateFind(total, active); },
    [](const DownloadDisplay* rows,
       size_t count,
       size_t active,
       double progress) {
      window->UpdateDownloads(rows, count, active, progress);
    },
    [](double x, double y, double width, double height, bool visible) {
      window->UpdateSplitRing(x, y, width, height, visible);
    },
};

bool QueuePrimaryIsland(UiCallbacks callbacks,
                        void* context,
                        PrimaryIslandApi::Opened opened,
                        std::optional<RECT> frame = {},
                        PrimaryPlacementApi::Moved moved = nullptr) {
  if (!launch || !opened || window || !regular_windows.empty() ||
      regular_window_application_quitting) {
    return false;
  }
  const auto queue =
      Microsoft::UI::Dispatching::DispatcherQueue::GetForCurrentThread();
  return queue && queue.TryEnqueue([callbacks, context, opened, frame, moved] {
    HWND owner = nullptr;
    try {
      window = std::make_unique<AvenWindow>(callbacks);
      window->TrackPrimaryPlacement(context, moved);
      owner = window->OpenBrowserIsland(nullptr, frame);
    } catch (const hresult_error& error) {
      OutputDebugStringW(error.message().c_str());
      window.reset();
    }
    if (!owner)
      owner = api.open(callbacks);
    opened(context, owner);
  });
}

struct PinnedPrimaryOpen {
  UiCallbacks callbacks;
  void* context;
  PinnedBrowserUiApi::Opened opened;
  std::optional<RECT> frame;
  PrimaryPlacementApi::Moved moved;
};

static_assert(
    std::is_same_v<PinnedBrowserUiApi::Opened, PrimaryIslandApi::Opened>);

thread_local std::shared_ptr<PinnedPrimaryOpen> pinned_primary_open;

bool QueuePinnedPrimary(UiCallbacks callbacks,
                        void* context,
                        PinnedBrowserUiApi::Opened opened,
                        std::optional<RECT> frame,
                        PrimaryPlacementApi::Moved moved) {
  if (!pinned_browser_application || !regular_window_application_active ||
      !opened || window || pinned_primary_open || !regular_windows.empty()) {
    return false;
  }
  const auto queue =
      Microsoft::UI::Dispatching::DispatcherQueue::GetForCurrentThread();
  if (!queue)
    return false;
  pinned_primary_open = std::make_shared<PinnedPrimaryOpen>(
      PinnedPrimaryOpen{callbacks, context, opened, frame, moved});
  const std::weak_ptr<PinnedPrimaryOpen> ticket = pinned_primary_open;
  if (queue.TryEnqueue([ticket] {
        const auto request = ticket.lock();
        if (!request || request != pinned_primary_open)
          return;
        pinned_primary_open.reset();
        HWND owner = nullptr;
        try {
          window = std::make_unique<AvenWindow>(request->callbacks);
          window->UsePinnedBrowserLifetime();
          window->TrackPrimaryPlacement(request->context, request->moved);
          owner = window->OpenBrowserIsland(nullptr, request->frame);
        } catch (const hresult_error& error) {
          OutputDebugStringW(error.message().c_str());
          if (window)
            window->RetirePinnedBrowser(request->callbacks.context, nullptr,
                                        false);
          window.reset();
        }
        request->opened(request->context, owner);
      })) {
    return true;
  }
  pinned_primary_open.reset();
  return false;
}

const PrimaryIslandApi primary_island_api = {
    [](UiCallbacks callbacks, void* context, PrimaryIslandApi::Opened opened) {
      return QueuePrimaryIsland(callbacks, context, opened);
    },
    [](HWND owner, const HWND* pages, size_t count) {
      if (!window || window->hwnd() != owner ||
          GetWindowThreadProcessId(owner, nullptr) != GetCurrentThreadId()) {
        return false;
      }
      try {
        return !window->IsPrimaryIsland() ||
               window->PresentPrimaryPages(pages, count);
      } catch (const hresult_error& error) {
        OutputDebugStringW(error.message().c_str());
        return false;
      }
    },
};

const PrimaryPlacementApi primary_placement_api = {
    [](UiCallbacks callbacks,
       void* context,
       PrimaryIslandApi::Opened opened,
       const RECT* frame,
       PrimaryPlacementApi::Moved moved) {
      return QueuePrimaryIsland(callbacks, context, opened,
                                frame ? std::optional(*frame) : std::nullopt,
                                moved);
    },
    [](HWND owner, RECT* frame) {
      try {
        return window && window->PrimaryNormalFrame(owner, frame);
      } catch (const hresult_error& error) {
        OutputDebugStringW(error.message().c_str());
        return false;
      }
    },
};

thread_local RegularWindowHandle regular_child_handle;

std::shared_ptr<AvenWindow> FindRegularChild(RegularWindowHandle handle) {
  if (!handle || regular_child_handle != handle)
    return nullptr;
  const auto child = FindRegularWindow(handle);
  return child && child->hwnd() ? child : nullptr;
}

RegularWindowHandle OpenRegularChild(
    HWND parent,
    UiCallbacks callbacks,
    bool right,
    bool sidebar_visible,
    bool use_island,
    bool pinned = false,
    const SpaceStyleDisplay* child_style = nullptr) {
  if (!launch || !regular_window_application_active || !window ||
      window->hwnd() != parent || !window->CanOpenPrivate() ||
      !regular_windows.empty() || !callbacks.action || !callbacks.resolve ||
      !callbacks.submit || !callbacks.layout || !callbacks.closed ||
      !callbacks.command_results || !callbacks.command_submit ||
      GetWindowThreadProcessId(parent, nullptr) != GetCurrentThreadId()) {
    return 0;
  }
  try {
    auto child = std::make_shared<AvenWindow>(callbacks);
    if (pinned && !child->UsePinnedBrowserLifetime())
      return 0;
    const HWND child_hwnd =
        use_island ? child->OpenBrowserIsland(parent, {}, child_style)
                   : child->Open(child);
    if (!child_hwnd)
      return 0;
    child->ConfigureRegularChild(parent, right, sidebar_visible);
    const auto handle =
        next_regular_window.fetch_add(1, std::memory_order_relaxed);
    if (!regular_windows.emplace(handle, child).second)
      return 0;
    regular_child_handle = handle;
    child->ArmRegularCallbacks();
    return handle;
  } catch (const hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return 0;
  }
}

RegularWindowHandle OpenPinnedChildWithAppearance(
    HWND parent,
    void* parent_context,
    UiCallbacks callbacks,
    bool right,
    bool sidebar_visible,
    const SpaceStyleDisplay* style) {
  if (!pinned_browser_application || regular_window_application_quitting ||
      !window || !parent_context || !callbacks.context ||
      callbacks.context == parent_context ||
      !window->OwnsForegroundPinnedPrimary(parent, parent_context)) {
    return 0;
  }
  return OpenRegularChild(
      parent, callbacks, right, sidebar_visible, true, true,
      style && IsChildBackdropStyle(*style) ? style : nullptr);
}

const RegularChildApi regular_child_api = {
    [](void* context, void (*open)(void*)) {
      if (window && launch)
        window->BindRegularChild(context, open);
    },
    [](HWND parent, UiCallbacks callbacks, bool right, bool sidebar_visible)
        -> RegularWindowHandle {
      return OpenRegularChild(parent, callbacks, right, sidebar_visible, false);
    },
    [](RegularWindowHandle handle) -> HWND {
      const auto child = FindRegularChild(handle);
      return child ? child->hwnd() : nullptr;
    },
    [](RegularWindowHandle handle,
       const TabDisplay* tabs,
       size_t count,
       const wchar_t* address,
       bool back,
       bool forward,
       bool loading,
       bool has_page) {
      return FindRegularChild(handle) &&
             regular_window_api.update(handle, tabs, count, address, back,
                                       forward, loading, has_page);
    },
    [](RegularWindowHandle handle, bool open, const wchar_t* address) {
      if (const auto child = FindRegularChild(handle))
        child->SetRegularChildCommand(open, address);
    },
    [](RegularWindowHandle handle, const wchar_t* message) {
      if (const auto child = FindRegularChild(handle))
        child->ReopenArchiveStatus(message);
    },
    [](RegularWindowHandle handle) {
      if (const auto child = FindRegularChild(handle))
        child->ToggleSidebar();
    },
    [](RegularWindowHandle handle,
       bool reload,
       void* context,
       void (*resolved)(void*, bool)) {
      if (const auto child = FindRegularChild(handle))
        child->ConfirmUnload(reload, context, resolved);
      else
        resolved(context, false);
    },
    [](RegularWindowHandle handle) {
      if (const auto child = FindRegularChild(handle))
        child->CancelUnload();
    },
    [](RegularWindowHandle handle) {
      return FindRegularChild(handle) &&
             regular_window_api.request_close(handle);
    },
    [](RegularWindowHandle handle) {
      if (regular_child_handle != handle || !regular_window_api.retire(handle))
        return false;
      regular_child_handle = 0;
      return true;
    },
    [](RegularWindowHandle handle) {
      if (const auto child = FindRegularChild(handle))
        child->ActivateRegularChild(window.get());
    },
    [](const wchar_t* message) {
      if (window)
        window->ReopenArchiveStatus(message);
    },
};

const RegularChildIslandApi regular_child_island_api = {
    [](HWND parent, UiCallbacks callbacks, bool right, bool sidebar_visible) {
      return OpenRegularChild(parent, callbacks, right, sidebar_visible, true);
    },
    [](RegularWindowHandle handle, HWND page) {
      const auto child = FindRegularChild(handle);
      if (!child || !child->IsPrimaryIsland() ||
          GetWindowThreadProcessId(child->hwnd(), nullptr) !=
              GetCurrentThreadId())
        return false;
      try {
        return child->PresentPrimaryPages(page ? &page : nullptr, page ? 1 : 0);
      } catch (const hresult_error& error) {
        OutputDebugStringW(error.message().c_str());
        return false;
      }
    },
};

const PinnedRegularChildControlsApi pinned_regular_child_controls_api = {
    [](HWND owner, void* context) {
      try {
        return pinned_browser_application &&
               regular_window_application_active &&
               !regular_window_application_quitting && launch && context &&
               window && window->OwnsForegroundPinnedPrimary(owner, context) &&
               window->CanOpenPrivate();
      } catch (const hresult_error& error) {
        OutputDebugStringW(error.message().c_str());
        return false;
      }
    },
    [](RegularWindowHandle handle, void* context) {
      try {
        const auto child = FindRegularChild(handle);
        return child && child->RefreshPinnedChildCommand(context);
      } catch (const hresult_error& error) {
        OutputDebugStringW(error.message().c_str());
        return false;
      }
    },
};

const PinnedRegularChildAppearanceApi pinned_regular_child_appearance_api = {
    OpenPinnedChildWithAppearance,
    [](RegularWindowHandle handle,
       void* context,
       const SpaceStyleDisplay& style) {
      try {
        const auto child = FindRegularChild(handle);
        return child && child->SetPinnedChildBackdrop(context, style);
      } catch (const hresult_error& error) {
        OutputDebugStringW(error.message().c_str());
        return false;
      }
    },
};

const PageActionsApi page_actions_api = {
    [](void* context, PageActionCallback action) {
      if (window && launch)
        window->BindPageActions(context, action);
    },
    [](const PageActionDisplay* page) {
      if (window)
        window->UpdatePageActions(page);
    },
    [] { return window && window->OpenPageActions(); },
    [] { return window && window->PageActionsOpen(); },
    [] {
      if (window)
        window->ClosePageActions();
    },
};

const QuickViewApi quick_view_api = {
    [](void* context, void (*close)(void*), const RECT* source) -> HWND {
      return window && source ? window->OpenQuickView(context, close, *source)
                              : nullptr;
    },
    [](const RECT* source) {
      if (window && source)
        window->PositionQuickView(*source);
    },
    [](const wchar_t* origin) {
      if (window)
        window->SetQuickViewOrigin(origin);
    },
    [](bool presented) {
      if (window)
        window->SetQuickViewPrompt(presented);
    },
    [] {
      if (window)
        window->CloseQuickView();
    },
};

const QuickViewRailApi quick_view_rail_api = {
    [](void* context, void (*close)(void*), const RECT* source) -> HWND {
      return window && source
                 ? window->OpenQuickView(context, close, *source, true)
                 : nullptr;
    },
    [](HWND target, RECT* viewport) {
      return window && viewport && window->QuickViewViewport(target, *viewport);
    },
};

const QuickViewPromotionApi quick_view_promotion_api = {
    [](void* context, void (*promote)(void*)) {
      if (window)
        window->BindQuickViewPromotion(context, promote);
    },
    [](bool ready, const wchar_t* error) {
      if (window)
        window->UpdateQuickViewPromotion(ready, error);
    },
};

const RecentTabsApi recent_tabs_api = {
    [](void* context, RecentTabsActionCallback action) {
      if (window)
        window->BindRecentTabs(context, action);
    },
    [] { return window && window->OpenRecentTabs(); },
    [](const RecentTabDisplay* rows, size_t count) {
      if (window)
        window->UpdateRecentTabs(rows, count);
    },
    [] {
      if (window)
        window->CloseRecentTabs();
    },
};

const SettingsApi settings_api = {
    [](void* context, void (*open)(void*)) {
      if (window)
        window->BindSettings(context, open);
    },
    [](SettingsValues values,
       void* context,
       bool (*apply)(void*, Setting, bool),
       void (*closed)(void*)) {
      return window && window->OpenSettings(values, context, apply, closed);
    },
    [](SettingsValues values) {
      if (window)
        window->UpdateSettings(values);
    },
};

std::shared_ptr<winui::PrivateWindow> private_window;
uint64_t private_window_generation = 0;

std::shared_ptr<winui::PrivateWindow> FindPrivateWindow(PrivateWindowKey key) {
  if (!private_window || !key.window ||
      GetWindowThreadProcessId(key.window, nullptr) != GetCurrentThreadId() ||
      private_window->key() != key) {
    return {};
  }
  return private_window;
}

const PrivateWindowApi private_window_api = {
    [](void* context, void (*open)(void*)) {
      if (window)
        window->BindPrivate(context, open);
    },
    [](HWND owner, bool right, PrivateWindowCallbacks callbacks) {
      if (!launch || !window || window->hwnd() != owner || private_window ||
          !window->CanOpenPrivate() ||
          GetWindowThreadProcessId(owner, nullptr) != GetCurrentThreadId()) {
        return PrivateWindowKey{};
      }
      auto opening = std::make_shared<winui::PrivateWindow>(
          callbacks, [] { private_window.reset(); });
      try {
        if (opening->Open(owner, ++private_window_generation, right)) {
          private_window = opening;
          return opening->key();
        }
      } catch (const hresult_error&) {
        opening->AbortOpen();
      }
      return PrivateWindowKey{};
    },
    [](PrivateWindowKey key) {
      if (const auto child = FindPrivateWindow(key))
        child->Activate();
    },
    [](PrivateWindowKey key) {
      if (const auto child = FindPrivateWindow(key))
        child->Close();
    },
    [](HWND owner, PrivateWindowKey key) {
      const auto child = FindPrivateWindow(key);
      if (!child || !window || window->hwnd() != owner ||
          GetWindow(key.window, GW_OWNER) != owner ||
          !IsWindowVisible(key.window) || !child->ShowInSwitchers(true)) {
        return false;
      }
      if (window->SetVisibilityForPrivateWindow(false, false) &&
          IsWindowVisible(key.window) &&
          GetWindow(key.window, GW_OWNER) == owner) {
        return true;
      }
      window->SetVisibilityForPrivateWindow(true, false);
      child->ShowInSwitchers(false);
      return false;
    },
    [](HWND owner, bool activate) {
      return window && window->hwnd() == owner &&
             window->SetVisibilityForPrivateWindow(true, activate);
    },
    [](PrivateWindowKey key, PrivateWindowPage page) {
      if (const auto child = FindPrivateWindow(key))
        child->Update(page);
    },
    [](PrivateWindowKey key, bool visible) {
      if (const auto child = FindPrivateWindow(key))
        child->Sidebar(visible);
    },
    [](PrivateWindowKey key, const wchar_t* text) {
      if (const auto child = FindPrivateWindow(key))
        child->ShowCommand(text);
    },
    [](PrivateWindowKey key, uint64_t prompt, bool reload) {
      if (const auto child = FindPrivateWindow(key))
        child->Unload(prompt, reload);
    },
};

std::shared_ptr<winui::GlanceWindow> glance_window;
uint64_t glance_generation = 0;

std::shared_ptr<winui::GlanceWindow> FindGlance(GlanceKey key) {
  if (!glance_window || !key.window || glance_window->key() != key ||
      GetWindowThreadProcessId(key.window, nullptr) != GetCurrentThreadId())
    return {};
  return glance_window;
}

const GlanceApi glance_api = {
    [](void* context, void (*open)(void*)) {
      if (window && launch)
        window->BindGlance(context, open);
    },
    [](HWND owner, const wchar_t* profile, GlanceCallbacks callbacks) {
      if (!launch || !window || window->hwnd() != owner || glance_window ||
          !window->CanOpenPrivate() ||
          GetWindowThreadProcessId(owner, nullptr) != GetCurrentThreadId())
        return GlanceKey{};
      const auto closed = callbacks.closed;
      // Retire the native reference before allowing the host to create another.
      auto child = std::make_shared<winui::GlanceWindow>(
          callbacks, [closed](void* context, GlanceKey key, bool focus) {
            glance_window.reset();
            closed(context, key, focus);
          });
      try {
        if (child->Open(owner, ++glance_generation, profile)) {
          glance_window = child;
          return child->key();
        }
      } catch (const hresult_error&) {
      }
      return GlanceKey{};
    },
    [](GlanceKey key) {
      if (auto child = FindGlance(key))
        child->Activate();
    },
    [](GlanceKey key) {
      if (auto child = FindGlance(key))
        child->Edit();
    },
    [](GlanceKey key) {
      if (auto child = FindGlance(key))
        child->Close();
    },
    [](GlanceKey key, GlancePage page) {
      if (auto child = FindGlance(key))
        child->Update(page);
    },
    [](GlanceKey key, uint64_t prompt, bool reload) {
      if (auto child = FindGlance(key))
        child->Unload(prompt, reload);
    },
};

const ArchiveApi archive_api = {
    [](void* context, ArchiveActionCallback action) {
      if (window)
        window->BindArchive(context, action);
    },
    [] { return window && window->OpenArchive(); },
    [] {
      if (window)
        window->CloseArchive();
    },
    [](const ArchiveRowDisplay* rows,
       size_t count,
       const wchar_t* message,
       bool restoring) {
      if (window)
        window->UpdateArchive(rows, count, message, restoring);
    },
};

const DownloadLibraryApi download_library_api = {
    [](void* context, DownloadLibraryCallback action) {
      if (window)
        window->BindDownloadLibrary(context, action);
    },
    [](bool available) {
      if (window)
        window->SetDownloadLibraryAvailable(available);
    },
    [] { return window && window->OpenDownloadLibrary(); },
    [](bool focus_empty) {
      if (window)
        window->CloseDownloadLibrary(focus_empty);
    },
    [](const CompletedDownloadDisplay* rows,
       size_t count,
       const wchar_t* message,
       bool more) {
      if (window)
        window->UpdateDownloadLibrary(rows, count, message, more);
    },
};

const LibraryRailApi library_rail_api = {
    [](void* context, LibrarySectionCallback action) {
      if (window)
        window->BindLibraryRail(context, action);
    },
    [](LibrarySection section, const wchar_t* query) {
      if (window)
        window->SelectLibrarySection(section, query);
    },
    [](bool focus_empty) {
      if (window)
        window->CloseLibrary(focus_empty);
    },
};

const ReopenArchiveApi reopen_archive_api = {
    [](void* context, void (*reopen)(void*), bool (*available)(void*)) {
      if (window && launch)
        window->BindReopenArchive(context, reopen, available);
    },
    [] { return window && window->CanReopenArchive(); },
    [](const wchar_t* message) {
      if (window)
        window->ReopenArchiveStatus(message);
    },
};

}  // namespace
}  // namespace aven

extern "C" __declspec(dllexport) const aven::UiApi* AvenGetUiApi10() {
  return &aven::api;
}

extern "C" __declspec(dllexport) const aven::PrimaryIslandApi*
AvenGetPrimaryIslandApi1() {
  return &aven::primary_island_api;
}

extern "C" __declspec(dllexport) const aven::PrimaryPlacementApi*
AvenGetPrimaryPlacementApi1() {
  return &aven::primary_placement_api;
}

extern "C" __declspec(dllexport) const aven::RegularWindowApi*
AvenGetRegularWindowApi1() {
  return &aven::regular_window_api;
}

extern "C" __declspec(dllexport) const aven::RegularChildApi*
AvenGetRegularChildApi1() {
  return &aven::regular_child_api;
}

extern "C" __declspec(dllexport) const aven::RegularChildIslandApi*
AvenGetRegularChildIslandApi1() {
  return &aven::regular_child_island_api;
}

extern "C" __declspec(dllexport) void AvenBindShowTabInWindow(
    void* context,
    aven::CanShowTabInWindow can_show) {
  if (aven::window && aven::launch && can_show)
    aven::window->BindShowTabInWindow(context, can_show);
}

extern "C" __declspec(dllexport) void AvenBindOrdinaryTabReorder1(
    HWND owner,
    aven::OrdinaryTabReorderCallbacks callbacks) {
  if (aven::window && aven::launch)
    aven::window->BindOrdinaryTabReorder(owner, callbacks);
}

extern "C" __declspec(dllexport) void AvenBindInlineTabRename1(
    HWND owner,
    aven::InlineTabRenameCallbacks callbacks) {
  if (aven::window && aven::launch)
    aven::window->BindInlineTabRename(owner, callbacks);
}

extern "C" __declspec(dllexport) void AvenUpdatePinnedReturn1(
    HWND owner,
    const aven::PinnedReturnDisplay* rows,
    size_t count,
    void* context,
    aven::RequestPinnedReturn request) {
  if (aven::window && (!count || rows) && context && request) {
    aven::window->UpdatePinnedReturns(owner, {rows, count}, context, request);
  }
}

extern "C" __declspec(dllexport) const aven::PageActionsApi*
AvenGetPageActionsApi1() {
  return &aven::page_actions_api;
}

extern "C" __declspec(dllexport) void AvenSetPageActionDevTools1(
    bool available) {
  if (aven::window)
    aven::window->SetPageActionDevTools(available);
}

extern "C" __declspec(dllexport) bool AvenCanRestorePageFocus1(HWND owner) {
  try {
    return aven::window && aven::window->CanRestorePageFocus(owner);
  } catch (const winrt::hresult_error&) {
    return false;
  }
}

extern "C" __declspec(dllexport) void AvenConfirmUnloadWithPage1(
    HWND owner,
    bool is_reload,
    const wchar_t* page_origin,
    void* context,
    void (*resolved)(void*, bool)) {
  if (!owner || !aven::window || aven::window->hwnd() != owner) {
    resolved(context, false);
    return;
  }
  aven::window->ConfirmUnload(is_reload, context, resolved, page_origin);
}

extern "C" __declspec(dllexport) bool AvenCanUsePageHistory1(HWND owner) {
  try {
    if (aven::window && aven::window->hwnd() == owner)
      return aven::window->CanUsePageHistory(owner);
    for (const auto& [handle, child] : aven::regular_windows) {
      if (child->hwnd() == owner)
        return child->CanUsePageHistory(owner);
    }
  } catch (const winrt::hresult_error&) {
  }
  return false;
}

extern "C" __declspec(dllexport) const aven::SpaceEditorAutosaveApi*
AvenGetSpaceEditorAutosave1() {
  static const aven::SpaceEditorAutosaveApi api{
      [](HWND owner) {
        try {
          return aven::window && aven::window->EnableSpaceEditorAutosave(owner);
        } catch (const winrt::hresult_error&) {
          return false;
        }
      },
      [](HWND owner) {
        try {
          return aven::window && aven::window->FinishSpaceEdit(owner);
        } catch (const winrt::hresult_error&) {
          return false;
        }
      }};
  return &api;
}

extern "C" __declspec(dllexport) bool AvenBindPinnedSpaceEditor1(
    HWND owner,
    void* context,
    aven::CanEditPinnedSpace can_edit) {
  try {
    return aven::window &&
           aven::window->BindPinnedSpaceEditor(owner, context, can_edit);
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) const aven::GlanceApi* AvenGetGlanceApi1() {
  return &aven::glance_api;
}

extern "C" __declspec(dllexport) const aven::QuickViewApi*
AvenGetQuickViewApi() {
  return &aven::quick_view_api;
}

extern "C" __declspec(dllexport) const aven::QuickViewRailApi*
AvenGetQuickViewRailApi1() {
  return &aven::quick_view_rail_api;
}

extern "C" __declspec(dllexport) const aven::QuickViewPromotionApi*
AvenGetQuickViewPromotionApi() {
  return &aven::quick_view_promotion_api;
}

extern "C" __declspec(dllexport) const aven::RecentTabsApi*
AvenGetRecentTabsApi() {
  return &aven::recent_tabs_api;
}

extern "C" __declspec(dllexport) const aven::SettingsApi* AvenGetSettingsApi() {
  return &aven::settings_api;
}

extern "C" __declspec(dllexport) const aven::PrivateWindowApi*
AvenGetPrivateWindowApi1() {
  return &aven::private_window_api;
}

extern "C" __declspec(dllexport) void AvenBindWebsiteProfileSettings1(
    aven::WebsiteProfileSettingsCallbacks callbacks) {
  if (aven::window)
    aven::window->BindWebsiteProfiles(callbacks);
}

extern "C" __declspec(dllexport) const aven::ReopenArchiveApi*
AvenGetReopenArchiveApi1() {
  return &aven::reopen_archive_api;
}

extern "C" __declspec(dllexport) const aven::ArchiveApi* AvenGetArchiveApi() {
  return &aven::archive_api;
}

extern "C" __declspec(dllexport) const aven::DownloadLibraryApi*
AvenGetDownloadLibraryApi1() {
  return &aven::download_library_api;
}

extern "C" __declspec(dllexport) const aven::LibraryRailApi*
AvenGetLibraryRailApi1() {
  return &aven::library_rail_api;
}

extern "C" __declspec(dllexport) void AvenUpdateDownloadLibraryReveal1(
    const aven::CompletedDownloadDisplay* rows,
    const uint64_t* tokens,
    size_t count,
    const wchar_t* message,
    bool more) {
  if (aven::window)
    aven::window->UpdateDownloadLibrary(rows, count, message, more, tokens);
}

extern "C" __declspec(dllexport) void AvenUpdateDownloadLibraryGrouped1(
    const aven::CompletedDownloadDisplay* rows,
    const uint64_t* tokens,
    const double* started,
    size_t count,
    const wchar_t* message,
    bool more) {
  if (aven::window)
    aven::window->UpdateDownloadLibrary(rows, count, message, more, tokens,
                                        started);
}

extern "C" __declspec(dllexport) void AvenRefreshCommandResults() {
  if (aven::window)
    aven::window->RefreshCommandResults();
}

extern "C" __declspec(dllexport) void AvenUpdateSplitTabs(
    const aven::TabDisplay* tabs,
    size_t count,
    const aven::TabSplitDisplay* groups,
    size_t group_count,
    void* context,
    aven::SplitTabAction action) {
  if (aven::window)
    aven::window->UpdateSplitTabs(tabs, count, groups, group_count, context,
                                  action);
}

extern "C" __declspec(dllexport) bool AvenUpdatePinnedSidebar1(
    HWND owner,
    const aven::SidebarRowDisplay* rows,
    size_t count,
    const aven::PinnedSidebarTarget* targets,
    size_t target_count,
    void* context,
    aven::PinnedSidebarDispatch action) {
  try {
    return aven::window &&
           aven::window->UpdatePinnedSidebar(owner, rows, count, targets,
                                             target_count, context, action);
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenConfigurePinnedSidebarPreferences1(
    HWND owner,
    void* context,
    bool visible,
    bool right,
    aven::SavePinnedSidebarPreference save) {
  try {
    return aven::window && aven::window->ConfigurePinnedSidebarPreferences(
                               owner, context, visible, right, save);
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenCancelPinnedSidebarReveal1(
    HWND owner,
    void* context) {
  try {
    return aven::window &&
           aven::window->CancelPinnedSidebarReveal(owner, context);
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) void AvenUpdateSpacePicker(
    const aven::SidebarRowDisplay* rows,
    size_t count,
    void* context,
    aven::SelectSpaceFromPicker select) {
  if (aven::window)
    aven::window->UpdateSpacePicker(rows, count, context, select);
}

extern "C" __declspec(dllexport) void AvenFocusEmptyPage() {
  if (aven::window)
    aven::window->FocusEmptyPage();
}

extern "C" __declspec(dllexport) void AvenSplitCommandPreview(bool adding,
                                                              double x,
                                                              double y,
                                                              double width,
                                                              double height) {
  if (aven::window)
    aven::window->UpdateSplitCommandPreview(adding, x, y, width, height);
}

extern "C" __declspec(dllexport) int AvenRunApplication(aven::Launch callback,
                                                        void* context) {
  using namespace winrt;
  bool initialized = false;
  int result = 0;
  try {
    init_apartment(apartment_type::single_threaded);
    initialized = true;
    aven::launch = callback;
    aven::launch_context = context;
    Microsoft::UI::Xaml::Application::Start(
        [](const auto&) { make<aven::ApplicationHost>(); });
    aven::window.reset();
  } catch (const hresult_error& error) {
    aven::ReportStartupError(error);
    result = error.code().value;
  }
  aven::regular_window_application_active = false;
  aven::regular_windows.clear();
  aven::regular_child_handle = 0;
  aven::regular_window_application_quitting = false;
  aven::launch = nullptr;
  aven::launch_context = nullptr;
  if (initialized)
    uninit_apartment();
  return result;
}

namespace aven {
namespace {

bool RunPinnedApplication(PinnedBrowserUiApi::RunChromium chromium,
                          void* context,
                          int* chromium_result) {
  if (!chromium || !chromium_result || launch || pinned_browser_application)
    return false;

  // The Chromium executable does not register the app-local WinUI classes.
  RuntimeScope runtime;
  try {
    ActivateRuntime(runtime.activation, runtime.cookie);
  } catch (const hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }

  struct Entry {
    PinnedBrowserUiApi::RunChromium chromium;
    void* context;
    bool scheduled = false;
    bool returned = false;
    int result = 0;
  };
  auto entry = std::make_shared<Entry>(Entry{chromium, context});

  pinned_browser_application = true;
  const int host_result = AvenRunApplication(
      [](void* context) {
        const auto state = *static_cast<std::shared_ptr<Entry>*>(context);
        if (std::exchange(state->scheduled, true))
          return;
        const auto queue =
            Microsoft::UI::Dispatching::DispatcherQueue::GetForCurrentThread();
        // Let OnLaunched return before entering Chromium's message loop.
        if (queue && queue.TryEnqueue([ticket = std::weak_ptr(state), queue] {
              const auto state = ticket.lock();
              if (!state)
                return;
              state->result = state->chromium(state->context);
              state->returned = true;
              pinned_primary_open.reset();
              queue.EnqueueEventLoopExit();
            })) {
          return;
        }
        if (queue)
          queue.EnqueueEventLoopExit();
        else
          Application::Current().Exit();
      },
      &entry);
  pinned_primary_open.reset();
  pinned_browser_application = false;
  if (host_result != 0 || !entry->returned)
    return false;
  *chromium_result = entry->result;
  return true;
}

const PinnedBrowserUiApi pinned_browser_api = {
    RunPinnedApplication,
    [](UiCallbacks callbacks,
       void* context,
       PinnedBrowserUiApi::Opened opened) {
      return QueuePinnedPrimary(callbacks, context, opened, {}, nullptr);
    },
    [](void* context) {
      if (pinned_primary_open && pinned_primary_open->context == context)
        pinned_primary_open.reset();
    },
    [](void* context, HWND owner, bool notify) {
      return window &&
             (!window->hwnd() ||
              GetWindowThreadProcessId(window->hwnd(), nullptr) ==
                  GetCurrentThreadId()) &&
             window->RetirePinnedBrowser(context, owner, notify);
    },
};

const PinnedTabFocusApi pinned_tab_focus_api = {
    [](void* context,
       HWND owner,
       HWND viewport,
       PinnedTabFocusApi::FocusPage focus_page) {
      return window &&
             window->BindPinnedTabFocus(context, owner, viewport, focus_page);
    },
    [](void* context, HWND owner, HWND viewport, bool reverse) {
      return window &&
             window->EnterPinnedTabFocus(context, owner, viewport, reverse);
    },
};

}  // namespace
}  // namespace aven

extern "C" __declspec(dllexport) const aven::PinnedTabFocusApi*
AvenGetPinnedTabFocusApi1() {
  return &aven::pinned_tab_focus_api;
}

extern "C" __declspec(dllexport) const aven::PinnedBrowserUiApi*
AvenGetPinnedBrowserUiApi1() {
  return &aven::pinned_browser_api;
}

extern "C" __declspec(dllexport) bool AvenOpenPinnedPrimaryWithPlacement1(
    aven::UiCallbacks callbacks,
    void* context,
    aven::PrimaryIslandApi::Opened opened,
    const RECT* frame,
    aven::PrimaryPlacementApi::Moved moved) {
  return context && callbacks.context == context && moved &&
         aven::QueuePinnedPrimary(callbacks, context, opened,
                                  frame && !IsRectEmpty(frame)
                                      ? std::optional(*frame)
                                      : std::nullopt,
                                  moved);
}

extern "C" __declspec(dllexport) bool AvenPreTranslatePinnedBrowserMessage1(
    void* context,
    HWND owner,
    HWND viewport,
    const MSG* message) {
  if (auto child = aven::FindRegularChild(aven::regular_child_handle);
      child && child->hwnd() == owner) {
    return child->PreTranslatePinnedMessage(context, owner, viewport, message);
  }
  return aven::window && aven::window->PreTranslatePinnedMessage(
                             context, owner, viewport, message);
}

extern "C" __declspec(dllexport) aven::RegularWindowHandle
AvenOpenPinnedRegularChild1(HWND parent,
                            void* parent_context,
                            aven::UiCallbacks callbacks,
                            bool right,
                            bool sidebar_visible) {
  return aven::OpenPinnedChildWithAppearance(parent, parent_context, callbacks,
                                             right, sidebar_visible, nullptr);
}

extern "C" __declspec(dllexport) const aven::PinnedRegularChildControlsApi*
AvenGetPinnedRegularChildControls1() {
  return &aven::pinned_regular_child_controls_api;
}

extern "C" __declspec(dllexport) const aven::PinnedRegularChildAppearanceApi*
AvenGetPinnedRegularChildAppearance1() {
  return &aven::pinned_regular_child_appearance_api;
}

BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, LPVOID) {
  if (reason == DLL_PROCESS_ATTACH)
    aven::module = instance;
  return TRUE;
}
