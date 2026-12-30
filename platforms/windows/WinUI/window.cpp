#include "../chromium/ui_bridge.h"
#include "../chromium/tab_window_drag_bridge.h"
#include "../chromium/split_resize_bridge.h"
#include "../chromium/traffic_control_bridge.h"
#include "../chromium/settings_profiles_bridge.h"
#include "../chromium/settings_links_bridge.h"
#include "../chromium/settings_shortcut_icon_bridge.h"
#include "../chromium/download_library_bridge.h"
#include "../chromium/pinned_library_bridge.h"
#include "../chromium/media_panel_bridge.h"
#include "../chromium/spaces_manager_bridge.h"
#include "../chromium/inline_tab_rename_bridge.h"
#include "../chromium/space_picker_bridge.h"
#include "../chromium/regular_child_bridge.h"
#include "../chromium/pinned_regular_window_bridge.h"
#include "../chromium/selected_close_bridge.h"
#include "../chromium/page_actions_bridge.h"
#include "../chromium/primary_placement_bridge.h"
#include "../chromium/space_editor_bridge.h"
#include "../chromium/pinned_browser_bridge.h"
#include "../chromium/pinned_return_bridge.h"
#include "../chromium/pinned_folder_bridge.h"
#include "../chromium/pinned_sidebar_bridge.h"
#include "../chromium/sidebar_favicon_bridge.h"
#include "../chromium/device_capture_bridge.h"
#include "../chromium/command_presentation_bridge.h"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <filesystem>
#include <iterator>
#include <limits>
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

#include "AppIcon.h"
#include "AvenPrompt.h"
#include "AvenView.h"
#include "GlanceWindow.h"
#include "GlanceQuickView.h"
#include "PrivateWindow.h"
#include "SettingsWindow.h"
#include "Onboarding.h"
#include "QuitConfirmation.h"
#include "WebPrompt.h"
#include "LinkHoverPreview.h"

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
bool OwnsLocalFormPopup(HWND, const XamlRoot&, const UIElement&);
thread_local bool regular_window_application_quitting;
thread_local bool pinned_browser_application;

// Never reset on owner recreation or HWND reuse; zero denotes exhaustion.
uint64_t last_pinned_quick_view_generation = 0;
uint64_t NextPinnedQuickViewGeneration() {
  if (last_pinned_quick_view_generation == std::numeric_limits<uint64_t>::max())
    return 0;
  return ++last_pinned_quick_view_generation;
}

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

void TracePinnedSidebar(unsigned stage,
                        unsigned reason,
                        size_t count,
                        size_t target_count,
                        bool action,
                        unsigned result,
                        unsigned long long value);

DWORD external_application_thread = 0;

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
      TracePinnedSidebar(250, 0, 0, 0, false,
                         static_cast<unsigned>(error.Exception().value), 0);
      OutputDebugStringW(error.Message().c_str());
    });
    Resources().MergedDictionaries().Append(XamlControlsResources());
    regular_window_application_active = true;
    external_application_thread = GetCurrentThreadId();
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
      std::max(1,
               MulDiv(winui::BrowserTitleBar::kMinimumWindowWidth, dpi, 96)));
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

// Numeric publication diagnostics belong only to the owned isolated fixture.
void TracePinnedSidebar(unsigned stage,
                        unsigned reason,
                        size_t count,
                        size_t target_count,
                        bool action,
                        unsigned result = 0,
                        unsigned long long value = 0) {
  static thread_local unsigned records = 0;
  if (records >= 64)
    return;
  if (++records == 64) {
    stage = 99;
    reason = 0;
    count = target_count = 0;
    action = false;
    result = 0;
    value = 0;
  }
  std::fprintf(stderr,
               "AVEN_PINNED_SIDEBAR stage=%u reason=%u count=%llu "
               "targets=%llu actions=%u hresult=%u value=%llu\n",
               stage, reason, static_cast<unsigned long long>(count),
               static_cast<unsigned long long>(target_count), action ? 1u : 0u,
               result, value);
  std::fflush(stderr);
}

// Only this UI thread creates drag surfaces. Never reuse a retired generation.
UINT_PTR last_sidebar_drag_ghost_generation = 0;

class SidebarDragGhost {
 public:
  explicit SidebarDragGhost(HWND owner) : owner_(owner) {}
  ~SidebarDragGhost() { Close(); }

  bool Present(const FrameworkElement& origin,
               const FrameworkElement& root,
               const FrameworkElement& ghost,
               Windows::Foundation::Point offset,
               const FrameworkElement& cues,
               const std::optional<Windows::Foundation::Rect>& cue_bounds,
               HWND source_site,
               const Button& source,
               uint32_t pointer,
               uint64_t serial,
               bool outside = false) {
    try {
      const HWND capture = GetCapture();
      const HWND focus = GetFocus();
      TracePinnedSidebar(310, 0, 0, 0, false);
      if (!owner_ ||
          GetWindowThreadProcessId(owner_, nullptr) != GetCurrentThreadId() ||
          GetForegroundWindow() != owner_ || !IsWindowVisible(owner_) ||
          !IsWindowEnabled(owner_) || !source_site ||
          GetParent(source_site) != owner_ ||
          (capture && capture != source_site &&
           !IsChild(source_site, capture)) ||
          !(GetAsyncKeyState(VK_LBUTTON) & 0x8000) || !origin || !root ||
          !ghost || !cues || cues == ghost || cues == origin || cues == root ||
          !serial || !SourceCaptured(source, pointer, origin, root) ||
          origin.XamlRoot() != root.XamlRoot() || !root.XamlRoot() ||
          !std::isfinite(offset.X) || !std::isfinite(offset.Y) ||
          !std::isfinite(ghost.MaxWidth()) ||
          !std::isfinite(ghost.MaxHeight()) || ghost.MaxWidth() <= 0 ||
          ghost.MaxHeight() <= 0) {
        TracePinnedSidebar(311, 1, 0, 0, false);
        Close();
        return false;
      }
      TracePinnedSidebar(312, 0, 0, 0, false);
      RECT client{};
      POINT screen{};
      if (!GetClientRect(owner_, &client) || !ClientToScreen(owner_, &screen) ||
          IsRectEmpty(&client))
        throw_hresult(E_FAIL);
      const UINT dpi = GetDpiForWindow(owner_);
      const double scale = dpi / 96.0;
      if (!dpi || ghost.MaxWidth() > client.right / scale + kInset * 2 ||
          ghost.MaxHeight() > client.bottom / scale + kInset * 2)
        throw_hresult(E_INVALIDARG);
      if (window_ &&
          (dpi != dpi_ || !EqualRect(&client_, &client) ||
           screen_.x != screen.x || screen_.y != screen.y ||
           capture_ != capture || ghost_ != ghost || cues_ != cues ||
           source_.get() != source || pointer_ != pointer || serial_ != serial))
        throw_hresult(E_CHANGED_STATE);
      if (!window_) {
        if (VisualTreeHelper::GetParent(ghost) || ghost.Parent() ||
            VisualTreeHelper::GetParent(cues) || cues.Parent() ||
            last_sidebar_drag_ghost_generation ==
                std::numeric_limits<UINT_PTR>::max())
          throw_hresult(E_CHANGED_STATE);
        constexpr wchar_t kClass[] = L"AvenSidebarDragGhost";
        WNDCLASSW type{};
        type.hInstance = module;
        type.lpfnWndProc = Procedure;
        type.lpszClassName = kClass;
        if (!RegisterClassW(&type) &&
            GetLastError() != ERROR_CLASS_ALREADY_EXISTS)
          throw_last_error();
        TracePinnedSidebar(313, 0, 0, 0, false);
        window_ = CreateWindowExW(
            WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TRANSPARENT |
                WS_EX_NOREDIRECTIONBITMAP,
            kClass, L"", WS_POPUP, 0, 0, 0, 0, owner_, nullptr, module, this);
        if (!window_)
          throw_last_error();
        TracePinnedSidebar(314, 0, 0, 0, false);
        const UINT_PTR generation = ++last_sidebar_drag_ghost_generation;
        if (!SetPropW(window_, L"AvenSidebarDragGhostOwner", owner_) ||
            !SetPropW(window_, L"AvenSidebarDragGhostGeneration",
                      reinterpret_cast<HANDLE>(generation)))
          throw_last_error();
        dpi_ = dpi;
        client_ = client;
        screen_ = screen;
        capture_ = capture;
        source_ = make_weak(source);
        pointer_ = pointer;
        serial_ = serial;
        TracePinnedSidebar(315, 0, 0, 0, false);
        island_ = DesktopWindowXamlSource();
        TracePinnedSidebar(316, 0, 0, 0, false);
        island_.Initialize(Microsoft::UI::GetWindowIdFromWindow(window_));
        TracePinnedSidebar(317, 0, 0, 0, false);
        site_ = island_.SiteBridge();
        // Let Initialize finish creating child HWNDs before changing them.
        if (!ConfigureChildren())
          throw_hresult(E_FAIL);
        canvas_ = Canvas();
        canvas_.IsHitTestVisible(false);
        ghost_ = ghost;
        ghost_.IsHitTestVisible(false);
        canvas_.Children().Append(ghost_);
        cues_ = cues;
        cues_.IsHitTestVisible(false);
        canvas_.Children().Append(cues_);
        TracePinnedSidebar(321, 0, 0, 0, false);
        island_.Content(canvas_);
        TracePinnedSidebar(322, 0, 0, 0, false);
        site_.Show();
        TracePinnedSidebar(323, 0, 0, 0, false);
      }
      canvas_.RequestedTheme(root.ActualTheme());
      ghost_.RequestedTheme(root.ActualTheme());
      cues_.RequestedTheme(root.ActualTheme());
      if (!ConfigureChildren())
        throw_hresult(E_FAIL);
      const auto current = [&] {
        return valid_ && window_ && GetForegroundWindow() == owner_ &&
               GetFocus() == focus && GetCapture() == capture &&
               (GetAsyncKeyState(VK_LBUTTON) & 0x8000) &&
               source_.get() == source && pointer_ == pointer &&
               serial_ == serial &&
               SourceCaptured(source, pointer, origin, root);
      };
      if (!current())
        throw_hresult(E_CHANGED_STATE);
      const auto position =
          origin.TransformToVisual(root).TransformPoint(offset);
      if (outside) {
        PositionWindowPreview(screen, position, dpi, current);
        return true;
      }
      if (!std::isfinite(position.X) || !std::isfinite(position.Y) ||
          position.X < -client.right / scale ||
          position.X > client.right / scale * 2 ||
          position.Y < -client.bottom / scale ||
          position.Y > client.bottom / scale * 2)
        throw_hresult(E_INVALIDARG);
      const LONG width =
          static_cast<LONG>(std::ceil((ghost.MaxWidth() + 2 * kInset) * scale));
      const LONG height = static_cast<LONG>(
          std::ceil((ghost.MaxHeight() + 2 * kInset) * scale));
      const double left_px = std::floor((position.X - kInset) * scale);
      const double top_px = std::floor((position.Y - kInset) * scale);
      const LONG left = static_cast<LONG>(left_px);
      const LONG top = static_cast<LONG>(top_px);
      const RECT intended{left, top, left + width, top + height};
      RECT envelope = intended;
      const auto cue_origin =
          origin.TransformToVisual(root).TransformPoint({0, 0});
      if (!std::isfinite(cue_origin.X) || !std::isfinite(cue_origin.Y))
        throw_hresult(E_INVALIDARG);
      if (cue_bounds) {
        const auto frame =
            origin.TransformToVisual(root).TransformBounds(*cue_bounds);
        if (!std::isfinite(frame.X) || !std::isfinite(frame.Y) ||
            !std::isfinite(frame.Width) || !std::isfinite(frame.Height) ||
            frame.Width <= 0 || frame.Height <= 0 ||
            frame.Width > client.right / scale ||
            frame.Height > client.bottom / scale ||
            frame.X < -client.right / scale ||
            frame.X > client.right / scale * 2 ||
            frame.Y < -client.bottom / scale ||
            frame.Y > client.bottom / scale * 2)
          throw_hresult(E_INVALIDARG);
        const RECT cue{
            static_cast<LONG>(std::floor(frame.X * scale)),
            static_cast<LONG>(std::floor(frame.Y * scale)),
            static_cast<LONG>(std::ceil((frame.X + frame.Width) * scale)),
            static_cast<LONG>(std::ceil((frame.Y + frame.Height) * scale))};
        envelope = {std::min(intended.left, cue.left),
                    std::min(intended.top, cue.top),
                    std::max(intended.right, cue.right),
                    std::max(intended.bottom, cue.bottom)};
      }
      RECT visible{};
      // Clip the surface, never the pointer/grab offset or the live page
      // region.
      if (!IntersectRect(&visible, &envelope, &client)) {
        ShowWindow(window_, SW_HIDE);
        return true;
      }
      // Keep stationary cues in one owner-relative plane as the face moves.
      const RECT clipped = client;
      const LONG visible_width = clipped.right - clipped.left;
      const LONG visible_height = clipped.bottom - clipped.top;
      canvas_.Width(visible_width / scale);
      canvas_.Height(visible_height / scale);
      Canvas::SetLeft(ghost_, kInset - (clipped.left - intended.left) / scale);
      Canvas::SetTop(ghost_, kInset - (clipped.top - intended.top) / scale);
      Canvas::SetLeft(cues_, cue_origin.X - clipped.left / scale);
      Canvas::SetTop(cues_, cue_origin.Y - clipped.top / scale);
      site_.MoveAndResize({0, 0, visible_width, visible_height});
      if (!SetWindowPos(window_, HWND_TOP, screen.x + clipped.left,
                        screen.y + clipped.top, visible_width, visible_height,
                        SWP_NOACTIVATE | SWP_NOOWNERZORDER | SWP_SHOWWINDOW) ||
          !current())
        throw_hresult(E_CHANGED_STATE);
      return valid_;
    } catch (const hresult_error& error) {
      TracePinnedSidebar(330, 0, 0, 0, false,
                         static_cast<unsigned>(error.code().value));
      OutputDebugStringW(error.message().c_str());
      Close();
      return false;
    }
  }

  bool OwnerGeometryCurrent() const {
    if (!window_)
      return true;
    RECT client{};
    POINT screen{};
    return GetClientRect(owner_, &client) && ClientToScreen(owner_, &screen) &&
           GetDpiForWindow(owner_) == dpi_ && EqualRect(&client, &client_) &&
           screen.x == screen_.x && screen.y == screen_.y;
  }

  void Close() noexcept {
    if (window_) {
      TracePinnedSidebar(340, 0, 0, 0, false);
      ShowWindow(window_, SW_HIDE);
      TracePinnedSidebar(341, 0, 0, 0, false);
      RemovePropW(window_, L"AvenSidebarDragGhostOwner");
      RemovePropW(window_, L"AvenSidebarDragGhostGeneration");
    }
    try {
      if (canvas_)
        canvas_.Children().Clear();
      if (island_) {
        TracePinnedSidebar(344, 0, 0, 0, false);
        island_.Content(nullptr);
        TracePinnedSidebar(345, 0, 0, 0, false);
        island_.Close();
        TracePinnedSidebar(346, 0, 0, 0, false);
      }
    } catch (const hresult_error& error) {
      TracePinnedSidebar(347, 0, 0, 0, false,
                         static_cast<unsigned>(error.code().value));
      OutputDebugStringW(error.message().c_str());
    }
    ghost_ = nullptr;
    cues_ = nullptr;
    canvas_ = nullptr;
    site_ = nullptr;
    island_ = nullptr;
    if (auto window = std::exchange(window_, nullptr))
      DestroyWindow(window);
    capture_ = nullptr;
    source_ = {};
    pointer_ = 0;
    serial_ = 0;
    valid_ = true;
  }

 private:
  static constexpr double kTitleX = 160;
  static constexpr double kTitleY = 20;

  static std::optional<RECT> PreviewFrame(POINT origin,
                                          Windows::Foundation::Point pointer,
                                          UINT source_dpi,
                                          UINT popup_dpi,
                                          double width,
                                          double height) {
    // Keep the transparent host centered on the physical pointer. Using
    // the card center instead can alternate the majority display as its DPI
    // changes. Allow room for the longer side of the card in each direction.
    if (!source_dpi || !popup_dpi || !std::isfinite(pointer.X) ||
        !std::isfinite(pointer.Y) || !std::isfinite(width) ||
        !std::isfinite(height) || width <= 0 || height <= 0)
      return std::nullopt;
    const double source = source_dpi / 96.0;
    const double popup = popup_dpi / 96.0;
    const double x = origin.x + std::round(pointer.X * source);
    const double y = origin.y + std::round(pointer.Y * source);
    const double half_width =
        std::ceil((std::max(kTitleX, width - kTitleX) + kInset) * popup);
    const double half_height =
        std::ceil((std::max(kTitleY, height - kTitleY) + kInset) * popup);
    constexpr double limit = std::numeric_limits<LONG>::max();
    if (2 * half_width > limit || 2 * half_height > limit ||
        x - half_width < std::numeric_limits<LONG>::min() ||
        y - half_height < std::numeric_limits<LONG>::min() ||
        x + half_width > limit || y + half_height > limit)
      return std::nullopt;
    return RECT{
        static_cast<LONG>(x - half_width), static_cast<LONG>(y - half_height),
        static_cast<LONG>(x + half_width), static_cast<LONG>(y + half_height)};
  }

  void PositionWindowPreview(POINT screen,
                             Windows::Foundation::Point pointer,
                             UINT source_dpi,
                             const auto& current) {
    if (!current())
      throw_hresult(E_CHANGED_STATE);
    UINT popup_dpi = GetDpiForWindow(window_);
    UINT frame_dpi;
    LONG width, height;
    do {
      frame_dpi = popup_dpi;
      const auto frame = PreviewFrame(screen, pointer, source_dpi, frame_dpi,
                                      ghost_.MaxWidth(), ghost_.MaxHeight());
      if (!frame)
        throw_hresult(E_INVALIDARG);
      width = frame->right - frame->left;
      height = frame->bottom - frame->top;
      if (!current() ||
          !SetWindowPos(window_, HWND_TOP, frame->left, frame->top, width,
                        height,
                        SWP_NOACTIVATE | SWP_NOOWNERZORDER | SWP_SHOWWINDOW) ||
          !current())
        throw_hresult(E_CHANGED_STATE);
      popup_dpi = GetDpiForWindow(window_);
      if (!popup_dpi)
        throw_hresult(E_CHANGED_STATE);
      // Only an increase needs more room. A smaller card fits the same
      // envelope without moving the host back across a display boundary.
    } while (popup_dpi > frame_dpi);
    const double w = width * 96.0 / popup_dpi;
    const double h = height * 96.0 / popup_dpi;
    canvas_.Width(w);
    canvas_.Height(h);
    Canvas::SetLeft(ghost_, w / 2 - kTitleX);
    Canvas::SetTop(ghost_, h / 2 - kTitleY);
    site_.MoveAndResize({0, 0, width, height});
    if (!current())
      throw_hresult(E_CHANGED_STATE);
  }

  static bool SourceCaptured(const Button& source,
                             uint32_t pointer,
                             const FrameworkElement& origin,
                             const FrameworkElement& root) {
    if (!source || !pointer || !origin || !root)
      return false;
    const auto queue = source.DispatcherQueue();
    if (!queue || !queue.HasThreadAccess() || !root.XamlRoot() ||
        source.XamlRoot() != root.XamlRoot() ||
        origin.XamlRoot() != root.XamlRoot())
      return false;
    DependencyObject current = source;
    for (unsigned depth = 0; current && current != origin && depth < 64;
         ++depth)
      current = VisualTreeHelper::GetParent(current);
    if (current != origin)
      return false;
    if (const auto captures = source.PointerCaptures()) {
      for (const auto& captured : captures) {
        if (captured.PointerId() == pointer && captured.IsInContact() &&
            captured.PointerDeviceType() ==
                Microsoft::UI::Input::PointerDeviceType::Mouse)
          return true;
      }
    }
    return false;
  }

  bool ConfigureChildren() {
    bool ok = true;
    struct State {
      SidebarDragGhost* self;
      bool* ok;
      unsigned count;
    } state{this, &ok, 0};
    EnumChildWindows(
        window_,
        [](HWND child, LPARAM context) -> BOOL {
          auto& state = *reinterpret_cast<State*>(context);
          if (++state.count > 64 || !state.self->ConfigureChild(child)) {
            *state.ok = false;
            return FALSE;
          }
          return TRUE;
        },
        reinterpret_cast<LPARAM>(&state));
    valid_ &= ok;
    return valid_;
  }

  bool ConfigureChild(HWND child) {
    DWORD process = 0;
    if (GetAncestor(child, GA_ROOT) != window_ ||
        GetWindowThreadProcessId(child, &process) != GetCurrentThreadId() ||
        process != GetCurrentProcessId())
      return false;
    SetLastError(0);
    const auto style = GetWindowLongPtrW(child, GWL_EXSTYLE);
    if (!SetWindowLongPtrW(child, GWL_EXSTYLE,
                           style | WS_EX_NOACTIVATE | WS_EX_TRANSPARENT) &&
        GetLastError())
      return false;
    return SetWindowSubclass(child, InertProcedure,
                             reinterpret_cast<UINT_PTR>(this),
                             reinterpret_cast<DWORD_PTR>(this));
  }

  static LRESULT InertMessage(HWND window,
                              UINT message,
                              WPARAM wparam,
                              LPARAM lparam) {
    if (message == WM_NCHITTEST)
      return HTTRANSPARENT;
    if (message == WM_MOUSEACTIVATE)
      return MA_NOACTIVATE;
    if (message == WM_POINTERACTIVATE)
      return PA_NOACTIVATE;
    return DefWindowProcW(window, message, wparam, lparam);
  }

  static LRESULT CALLBACK InertProcedure(HWND window,
                                         UINT message,
                                         WPARAM wparam,
                                         LPARAM lparam,
                                         UINT_PTR id,
                                         DWORD_PTR data) {
    auto* self = reinterpret_cast<SidebarDragGhost*>(data);
    if (message == WM_NCHITTEST || message == WM_MOUSEACTIVATE ||
        message == WM_POINTERACTIVATE)
      return InertMessage(window, message, wparam, lparam);
    if (message == WM_PARENTNOTIFY && LOWORD(wparam) == WM_CREATE &&
        !self->ConfigureChildren())
      ShowWindow(self->window_, SW_HIDE);
    if (message == WM_NCDESTROY)
      RemoveWindowSubclass(window, InertProcedure, id);
    return DefSubclassProc(window, message, wparam, lparam);
  }

  static LRESULT CALLBACK Procedure(HWND window,
                                    UINT message,
                                    WPARAM wparam,
                                    LPARAM lparam) {
    if (message == WM_NCCREATE) {
      const auto* create = reinterpret_cast<const CREATESTRUCTW*>(lparam);
      SetWindowLongPtrW(window, GWLP_USERDATA,
                        reinterpret_cast<LONG_PTR>(create->lpCreateParams));
    }
    auto* self = reinterpret_cast<SidebarDragGhost*>(
        GetWindowLongPtrW(window, GWLP_USERDATA));
    if (message == WM_NCHITTEST || message == WM_MOUSEACTIVATE ||
        message == WM_POINTERACTIVATE)
      return InertMessage(window, message, wparam, lparam);
    if (self && message == WM_PARENTNOTIFY && LOWORD(wparam) == WM_CREATE &&
        self->site_ && !self->ConfigureChildren())
      ShowWindow(window, SW_HIDE);
    if (message == WM_NCDESTROY)
      SetWindowLongPtrW(window, GWLP_USERDATA, 0);
    return DefWindowProcW(window, message, wparam, lparam);
  }

  static constexpr double kInset = 16;
  HWND owner_ = nullptr, window_ = nullptr, capture_ = nullptr;
  weak_ref<Button> source_;
  uint32_t pointer_ = 0;
  uint64_t serial_ = 0;
  UINT dpi_ = 0;
  RECT client_{};
  POINT screen_{};
  bool valid_ = true;
  DesktopWindowXamlSource island_{nullptr};
  Microsoft::UI::Content::DesktopChildSiteBridge site_{nullptr};
  Canvas canvas_{nullptr};
  FrameworkElement ghost_{nullptr}, cues_{nullptr};
};

void RepositionApplicationQuitDialogs(HWND owner);

class AvenWindow;
std::shared_ptr<AvenWindow> FindPinnedRegularOwner(HWND owner, void* context);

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
      winui::SetAppIcon(native_.AppWindow());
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
    type.lpszClassName = IsRegularSecondary() ? L"AvenRegularChildIslandWindow"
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
    const auto fitted =
        primary_frame && (!regular_parent || full_regular_window_)
            ? FitPrimaryFrame(*primary_frame, 0)
            : std::nullopt;
    if (fitted) {
      x = fitted->left;
      y = fitted->top;
      width = fitted->right - fitted->left;
      height = fitted->bottom - fitted->top;
    }
    if (!CreateWindowExW(0, type.lpszClassName,
                         IsRegularSecondary() ? L"Aven — New Window" : L"Aven",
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
      winui::SetAppIcon(primary_app_window_);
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
    ShowWindow(hwnd_, restore_regular_window_ ? SW_SHOWNOACTIVATE : SW_SHOW);
    Resize();
    primary_ready_ = true;
    InitializeTitleBarRegions();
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
    if (!ApplyPageRegions(pages, count))
      return false;
    if (count)
      presented_pages_.assign(pages, pages + count);
    else
      presented_pages_.clear();
    return true;
  }

  bool ApplyPageRegions(const HWND* pages, size_t count) {
    if (!primary_lifetime_ || !hwnd_ || !site_ || (count && !pages))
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
      folio_order_.Clear();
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
      if (std::find(pages, pages + i, page) != pages + i)
        return false;
      RECT viewport{};
      if (!page || page == site || GetParent(page) != hwnd_ ||
          !IsWindowVisible(page) ||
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
    if (view_) {
      POINT origin{};
      if (!ClientToScreen(hwnd_, &origin))
        return false;
      for (auto rect : view_->folio_tabs().bounds()) {
        OffsetRect(&rect, origin.x - island.left, origin.y - island.top);
        if (!SetRectRgn(page_region.get(), rect.left, rect.top, rect.right,
                        rect.bottom) ||
            CombineRgn(chrome.get(), chrome.get(), page_region.get(), RGN_OR) ==
                ERROR)
          return false;
      }
    }
    if (count == 1 && view_ && !view_->folio_tabs().bounds().empty()) {
      if (!folio_order_.Place(pages[0], site))
        return false;
    } else {
      folio_order_.Clear();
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

  bool IsRegularSecondary() const {
    return regular_child_parent_ != nullptr || external_regular_window_;
  }

  bool OwnsPinnedRegularRegistration(HWND owner, void* context) const {
    return OwnsPinnedTabFocus(context, owner) &&
           (!IsRegularSecondary() || regular_callbacks_armed_);
  }

  bool ShowPinnedToast(HWND owner,
                       void* context,
                       const wchar_t* message,
                       PinnedToastSymbol symbol,
                       winui::ToastTabAction target = {}) {
    if (!OwnsPinnedRegularRegistration(owner, context) || !primary_ready_ ||
        primary_close_queued_ || regular_close_queued_ || !view_ ||
        (IsRegularSecondary() && !full_regular_window_) ||
        !IsWindowVisible(owner) || !IsWindowEnabled(owner) || IsIconic(owner)) {
      return false;
    }
    return view_->ShowToast(message, symbol, std::move(target));
  }

  bool ShowPinnedTabToast(HWND owner,
                          void* context,
                          const wchar_t* message,
                          PinnedToastSymbol symbol,
                          const char* space,
                          const char* tab,
                          ActivatePinnedToastTab activate) {
    if (!space || !*space || !tab || !*tab || !activate)
      return false;
    const auto lifetime = std::weak_ptr<int>(primary_lifetime_);
    return ShowPinnedToast(
        owner, context, message, symbol,
        {space, tab,
         [this, lifetime, owner, context, activate](const char* space_id,
                                                    const char* tab_id) {
           if (!lifetime.expired() &&
               OwnsPinnedRegularRegistration(owner, context) &&
               primary_ready_ && !primary_close_queued_ &&
               !regular_close_queued_ && view_ && IsWindowVisible(owner) &&
               IsWindowEnabled(owner) && !IsIconic(owner) &&
               !settings_.open() && !unload_dialog_ &&
               PrimaryOwnsActivation(GetForegroundWindow()) &&
               view_->CanActivateToastTab())
             activate(context, space_id, tab_id);
         }});
  }

  bool CanOpenPinnedRegular(HWND owner, void* context, bool restoring) const {
    if (!OwnsPinnedRegularRegistration(owner, context) || !primary_ready_ ||
        primary_close_queued_ || regular_close_queued_ || !view_ ||
        (IsRegularSecondary() && !full_regular_window_) ||
        !IsWindowEnabled(owner)) {
      return false;
    }
    // Only the retained initial controller restores the saved session. New
    // windows require the actual initiating browser's eligible foreground.
    return restoring ? !IsRegularSecondary() && !settings_.open()
                     : GetForegroundWindow() == owner && CanOpenPrivate();
  }

  void PrepareExternalRegularWindow(bool right, bool visible) {
    external_regular_window_ = true;
    PrepareFullRegularWindow({}, right, visible, false);
  }

  void PrepareFullRegularWindow(std::weak_ptr<AvenWindow> source,
                                bool right,
                                bool sidebar_visible,
                                bool restoring) {
    full_regular_window_ = true;
    regular_opener_ = std::move(source);
    regular_right_ = right;
    regular_sidebar_visible_ = sidebar_visible;
    restore_regular_window_ = restoring;
  }

  void PrepareDetachedWindow(std::weak_ptr<AvenWindow> source,
                             bool right,
                             bool visible) {
    detached_window_ = detached_provisional_ = true;
    PrepareFullRegularWindow(std::move(source), right, visible, false);
  }

  bool OwnsForegroundPinnedPrimary(HWND owner, void* context) const {
    return primary_ready_ && !IsRegularSecondary() && !primary_close_queued_ &&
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

  bool IsPrimaryWinUIPopup(HWND popup) const {
    wchar_t name[96]{};
    return popup && popup != hwnd_ && PrimaryOwnsActivation(popup) &&
           IsWindowVisible(popup) &&
           GetClassNameW(popup, name, std::size(name)) &&
           std::wstring_view(name) ==
               L"Microsoft.UI.Content.PopupWindowSiteBridge";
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
    if (IsRegularSecondary() &&
        (!regular_callbacks_armed_ || regular_close_queued_ ||
         GetWindowThreadProcessId(viewport, nullptr) != ui_thread ||
         !(GetWindowLongPtrW(viewport, GWL_STYLE) & WS_CHILD))) {
      return false;
    }
    HWND target = message->hwnd;
    // Observe before the renderer target exits; never consume or replay its
    // click.
    DWORD folder_process = 0;
    if (GetWindowThreadProcessId(target, &folder_process) == ui_thread &&
        folder_process == GetCurrentProcessId() &&
        (target == owner || IsChild(owner, target) ||
         GetAncestor(target, GA_ROOTOWNER) == owner)) {
      const auto lifetime = std::weak_ptr<int>(primary_lifetime_);
      try {
        if (OwnsPinnedRegularRegistration(owner, context) &&
            view_->EscapeMemberDrag(owner, *message))
          return true;
        view_->FolderObserveOutside(*message);
      } catch (const hresult_error&) {
      }
      if (lifetime.expired() || !view_ ||
          !OwnsPinnedRegularRegistration(owner, context))
        return false;
    }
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
    if (!primary_close_queued_ && pinned_settings_open_ &&
        settings_.CanRoutePinnedInput(target)) {
      return pinned_pretranslate_(message) != FALSE;
    }
    try {
      if (pinned_quick_view_ &&
          CanRoutePinnedQuickViewInput(context, pinned_quick_view_->key,
                                       message)) {
        return pinned_pretranslate_(message) != FALSE;
      }
      const HWND site = Microsoft::UI::GetWindowFromWindowId(site_.WindowId());
      if (!site || viewport == site || GetParent(site) != owner ||
          GetWindowThreadProcessId(site, nullptr) != ui_thread) {
        return false;
      }
      if (target != site && !IsChild(site, target)) {
        if (!IsPrimaryWinUIPopup(GetAncestor(target, GA_ROOT))) {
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

  bool CanReplaceRetiredPrimary(void* context) const {
    return context && callbacks_.context == context && pinned_browser_owner_ &&
           creation_thread_ == GetCurrentThreadId() && !hwnd_ &&
           !primary_lifetime_ && !primary_ready_ && !IsRegularSecondary() &&
           !regular_callbacks_armed_;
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
    if (detached_provisional_ && count && has_page)
      detached_provisional_ = false;
    view_->Update(tabs, count, address, back, forward, loading, has_page);
    restore_regular_window_ = false;
  }

  void OpenCommand(bool new_tab, const wchar_t* text) {
    if (detached_provisional_)
      return;
    view_->OpenCommandBar(
        new_tab, text,
        pinned_browser_owner_ && primary_ready_ ? hwnd_ : nullptr);
  }

  bool CommandForRegularOwner(HWND owner,
                              void* context,
                              bool open,
                              bool new_tab,
                              const wchar_t* text) {
    if (!OwnsPinnedRegularRegistration(owner, context) || !primary_ready_ ||
        primary_close_queued_ || regular_close_queued_ || !view_ || !island_ ||
        (open && (!text || GetForegroundWindow() != owner ||
                  !IsWindowVisible(owner) || !IsWindowEnabled(owner) ||
                  IsIconic(owner) || GetCapture() || settings_.open() ||
                  unload_dialog_ || !view_->CanOpenPinnedChildCommand(true)))) {
      return false;
    }
    if (open)
      OpenCommand(new_tab, text);
    else
      view_->CloseRegularChildCommand();
    return true;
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

  bool TryFrequentShortcut(HWND owner,
                           void* context,
                           uint64_t ticket,
                           uint32_t key,
                           bool repeat) {
    return OwnsPinnedTabFocus(context, owner) && primary_ready_ &&
           !primary_close_queued_ && !regular_close_queued_ && view_ &&
           view_->TryFrequentShortcut(ticket, key, repeat);
  }

  bool BindCommandPresentation(HWND owner,
                               void* context,
                               const CommandPresentationCallbacks& callbacks) {
    if (!OwnsPinnedTabFocus(context, owner) || !primary_ready_ ||
        primary_close_queued_ || regular_close_queued_ || !view_ ||
        (callbacks.context && callbacks.context != context))
      return false;
    return view_->BindCommandPresentation(callbacks);
  }

  bool PublishRelease(HWND owner,
                      void* context,
                      const wchar_t* version,
                      const wchar_t* engine,
                      const ReleaseBlockDisplay* blocks,
                      size_t count,
                      bool first_delivery,
                      OpenReleaseLink open) {
    if (!OwnsPinnedTabFocus(context, owner) || IsRegularSecondary() ||
        !primary_ready_ || primary_close_queued_ || regular_close_queued_ ||
        !view_ || !version || !engine || (count && (!blocks || !open)) ||
        count > 512)
      return false;
    view_->SetRelease(version, engine, {blocks, count}, context, open,
                      first_delivery);
    return true;
  }

  bool PublishUpdateReady(HWND owner,
                          void* context,
                          const UpdateReadyDisplay& display,
                          UpdateReadyRequest request) {
    if (!OwnsPinnedTabFocus(context, owner) || IsRegularSecondary() ||
        !primary_ready_ || primary_close_queued_ || regular_close_queued_ ||
        !view_)
      return false;
    view_->SetUpdateReady(context, display, request);
    return true;
  }

  bool PublishPlayback(HWND owner,
                       void* context,
                       void* sender,
                       PlaybackAction send,
                       std::span<const PlaybackRow> rows) {
    if (!OwnsPinnedPageActions(owner, context) || !primary_ready_ ||
        primary_close_queued_ || regular_close_queued_ || !view_)
      return false;
    view_->SetPlayback(sender, send, rows);
    return true;
  }

  bool UpdateCaptures(HWND owner,
                      void* context,
                      const DeviceCaptureDisplay* rows,
                      size_t count,
                      DeviceCaptureCallback action) {
    if (!OwnsPinnedTabFocus(context, owner) || !primary_ready_ ||
        primary_close_queued_ || regular_close_queued_ || !view_ ||
        (count && !rows) || !action)
      return false;
    view_->UpdateCaptures(context, action, {rows, count});
    return true;
  }

  bool PrepareCaptureSelection(HWND owner, void* context) {
    return OwnsPinnedTabFocus(context, owner) && primary_ready_ &&
           !primary_close_queued_ && !regular_close_queued_ && view_ &&
           GetForegroundWindow() == owner && view_->PrepareCaptureSelection();
  }

  bool UpdateFavicons(HWND owner,
                      void* context,
                      const SidebarFaviconDisplay* rows,
                      size_t count) {
    if (!OwnsPinnedTabFocus(context, owner) || !primary_ready_ ||
        primary_close_queued_ || regular_close_queued_ || !view_ ||
        (count && !rows))
      return false;
    return view_->UpdateFavicons({rows, count});
  }

  bool UpdatePinnedSidebar(HWND owner,
                           const SidebarRowDisplay* rows,
                           size_t count,
                           const PinnedSidebarTarget* targets,
                           size_t target_count,
                           void* context,
                           PinnedSidebarDispatch action) {
    if (!OwnsPinnedTabFocus(context, owner)) {
      return false;
    }
    if (!primary_ready_ || primary_close_queued_ || !view_ ||
        callbacks_.workspace_action) {
      return false;
    }
    if (count && (!rows || !action)) {
      return false;
    }
    if (target_count && !targets) {
      return false;
    }
    view_->UpdatePinnedSidebar({rows, count}, {targets, target_count}, context,
                               count ? action : nullptr);
    return true;
  }

  bool BindSelectedClose(HWND owner, void* context, ClosePinnedSelected close) {
    if (!OwnsPinnedTabFocus(context, owner) || !view_ ||
        callbacks_.workspace_action ||
        (close &&
         (!primary_ready_ || primary_close_queued_ || regular_close_queued_))) {
      return false;
    }
    if (!close) {
      view_->BindSelectedClose({});
      return true;
    }
    const auto lifetime = std::weak_ptr<int>(primary_lifetime_);
    view_->BindSelectedClose([this, lifetime, owner, context, close](
                                 bool command_bar, bool library) {
      if (lifetime.expired() || !OwnsPinnedTabFocus(context, owner) ||
          !primary_ready_ || primary_close_queued_ || regular_close_queued_ ||
          !IsWindowVisible(owner) || !IsWindowEnabled(owner) ||
          IsIconic(owner) || GetForegroundWindow() != owner ||
          settings_.open() || unload_dialog_) {
        return SelectedCloseResult::kUnavailable;
      }
      return close(context, owner, command_bar, library);
    });
    return true;
  }

  bool BindPinnedDuplicateTab(HWND owner,
                              void* context,
                              PinnedDuplicateTab action) {
    if (!OwnsPinnedTabFocus(context, owner) || !view_ ||
        callbacks_.workspace_action ||
        (action &&
         (!primary_ready_ || primary_close_queued_ || regular_close_queued_)))
      return false;
    const auto lifetime = std::weak_ptr<int>(primary_lifetime_);
    view_->BindPinnedDuplicateTab(
        owner, context, action, [this, lifetime, owner, context] {
          return !lifetime.expired() && OwnsPinnedTabFocus(context, owner) &&
                 primary_ready_ && !primary_close_queued_ &&
                 !regular_close_queued_ && IsWindowVisible(owner) &&
                 IsWindowEnabled(owner) && !IsIconic(owner) &&
                 !settings_.open() && !unload_dialog_;
        });
    return true;
  }

  bool BindPinnedSidebarPin(HWND owner,
                            void* context,
                            PreparePinnedSidebarPin prepare,
                            CommitPinnedSidebarPin commit) {
    if (!OwnsPinnedTabFocus(context, owner) || !view_ ||
        callbacks_.workspace_action || (!!prepare != !!commit) ||
        (prepare && (!primary_ready_ || primary_close_queued_))) {
      return false;
    }
    view_->BindPinnedSidebarPin(owner, context, prepare, commit, [this, owner] {
      return owner == hwnd_ && primary_ready_ && !primary_close_queued_ &&
             IsWindowEnabled(owner) && !settings_.open() && !unload_dialog_ &&
             PrimaryOwnsActivation(GetForegroundWindow());
    });
    return true;
  }

  bool BindPinnedSidebarPlacement(HWND owner,
                                  void* context,
                                  QueryPinnedSidebarPlacementFolders query,
                                  PreparePinnedSidebarPlacement prepare,
                                  CommitPinnedSidebarPlacement commit) {
    if (!OwnsPinnedRegularRegistration(owner, context) || !view_ ||
        callbacks_.workspace_action ||
        ((query || prepare || commit) && !(query && prepare && commit)) ||
        (prepare &&
         (!primary_ready_ || primary_close_queued_ || regular_close_queued_ ||
          (IsRegularSecondary() && !full_regular_window_))))
      return false;
    const auto lifetime = std::weak_ptr<int>(primary_lifetime_);
    view_->BindPinnedSidebarPlacement(
        owner, context, query, prepare, commit,
        [this, lifetime, owner, context] {
          return !lifetime.expired() &&
                 OwnsPinnedRegularRegistration(owner, context) &&
                 primary_ready_ && !primary_close_queued_ &&
                 !regular_close_queued_ && IsWindowVisible(owner) &&
                 IsWindowEnabled(owner) && !IsIconic(owner) &&
                 !settings_.open() && !unload_dialog_;
        });
    return true;
  }

  bool BindPinnedSplit(HWND owner,
                       void* context,
                       QueryPinnedSplit query,
                       PreparePinnedSplit prepare,
                       CommitPinnedSplit commit) {
    if (!OwnsPinnedRegularRegistration(owner, context) || !view_ ||
        callbacks_.workspace_action ||
        ((query || prepare || commit) && !(query && prepare && commit)) ||
        (query &&
         (!primary_ready_ || primary_close_queued_ || regular_close_queued_ ||
          (IsRegularSecondary() && !full_regular_window_))))
      return false;
    pinned_split_context_ = query ? context : nullptr;
    const auto lifetime = std::weak_ptr<int>(primary_lifetime_);
    view_->BindPinnedSplit(
        owner, context, query, prepare, commit,
        [this, lifetime, owner, context] {
          return !lifetime.expired() && OwnsPinnedSplit(owner, context) &&
                 IsWindowVisible(owner) && IsWindowEnabled(owner) &&
                 !IsIconic(owner) && !settings_.open() && !unload_dialog_;
        });
    return true;
  }

  bool BindPinnedSplitDrop(HWND owner,
                           void* context,
                           PreviewPinnedSplitDrop preview,
                           CommitPinnedSplitDrop commit,
                           CancelPinnedSplitDrop cancel) {
    if (!OwnsPinnedSplit(owner, context) ||
        ((preview || commit || cancel) && !(preview && commit && cancel)))
      return false;
    view_->BindPinnedSplitDrop(owner, context, preview, commit, cancel);
    return true;
  }

  bool BindPinnedSplitResize(HWND owner,
                             void* context,
                             SplitResizeCallbacks callbacks) {
    const bool armed = callbacks.begin || callbacks.move || callbacks.end ||
                       callbacks.cancel || callbacks.adjust;
    if (!OwnsPinnedRegularRegistration(owner, context) || !view_ ||
        callbacks_.workspace_action ||
        (IsRegularSecondary() && !full_regular_window_) ||
        (armed && (!callbacks.context || !callbacks.begin || !callbacks.move ||
                   !callbacks.end || !callbacks.cancel || !callbacks.adjust)))
      return false;
    split_resize_context_ = armed ? context : nullptr;
    const auto life = std::weak_ptr<int>(primary_lifetime_);
    view_->BindPinnedSplitResize(
        owner, callbacks, [this, life, owner, context, armed] {
          return armed && !life.expired() && split_resize_context_ == context &&
                 OwnsPinnedRegularRegistration(owner, context) &&
                 primary_ready_ && !primary_close_queued_ &&
                 !regular_close_queued_ && IsWindowVisible(owner) &&
                 IsWindowEnabled(owner) && !IsIconic(owner) &&
                 !settings_.open() && !unload_dialog_;
        });
    return true;
  }

  bool UpdatePinnedSplitResize(void* context,
                               uint64_t generation,
                               std::span<const SplitResizeDisplay> records) {
    return context == split_resize_context_ && view_ &&
           OwnsPinnedRegularRegistration(hwnd_, context) &&
           view_->UpdatePinnedSplitResize(generation, records);
  }
  bool PinnedSplitResizeCaptured(void* context,
                                 uint64_t serial,
                                 HWND capture,
                                 bool released) const {
    return context == split_resize_context_ && view_ &&
           OwnsPinnedRegularRegistration(hwnd_, context) &&
           view_->OwnsPinnedSplitResizeCapture(serial, capture, released);
  }
  bool InvalidatePinnedSplitResize(void* context, uint64_t serial) {
    return context == split_resize_context_ && view_ &&
           OwnsPinnedRegularRegistration(hwnd_, context) &&
           view_->InvalidatePinnedSplitResize(serial);
  }

  bool BindTabWindowDrag(HWND owner,
                         void* context,
                         TabWindowDragCallbacks callbacks) {
    if (!OwnsPinnedRegularRegistration(owner, context) || !view_ ||
        (IsRegularSecondary() && !full_regular_window_) ||
        ((callbacks.preview || callbacks.commit || callbacks.cancel) &&
         (!callbacks.context || !callbacks.preview || !callbacks.commit ||
          !callbacks.cancel)) ||
        ((callbacks.query_detach || callbacks.detach ||
          callbacks.cancel_detach) &&
         (!callbacks.context || !callbacks.query_detach || !callbacks.detach ||
          !callbacks.cancel_detach)))
      return false;
    window_drag_context_ = context;
    view_->BindTabWindowDrag(owner, callbacks);
    return true;
  }

  bool TabWindowDragCaptured(void* context,
                             uint64_t serial,
                             HWND capture,
                             bool released) const {
    return context == window_drag_context_ && view_ &&
           OwnsPinnedRegularRegistration(hwnd_, context) &&
           view_->OwnsTabWindowDrag(serial, capture, released);
  }

  bool TabWindowMenuIdle() const { return view_ && view_->TabWindowMenuIdle(); }

  bool TabWindowSnapshot(void* context,
                         uint64_t serial,
                         const TabWindowDragSnapshot* snapshot) {
    return context == window_drag_context_ && view_ &&
           view_->SetTabWindowSnapshot(serial, snapshot);
  }

  bool InvalidateTabWindowDrag(void* context, uint64_t serial) {
    return context == window_drag_context_ && view_ &&
           view_->InvalidateTabWindowDrag(serial);
  }

  bool PickTabWindowDrop(void* context,
                         POINT screen,
                         TabWindowDropTarget* target) const {
    return OwnsPinnedRegularRegistration(hwnd_, context) && view_ &&
           primary_ready_ && !primary_close_queued_ && !regular_close_queued_ &&
           (!IsRegularSecondary() || full_regular_window_) &&
           !detached_provisional_ && !settings_.open() && !unload_dialog_ &&
           IsWindowVisible(hwnd_) && IsWindowEnabled(hwnd_) &&
           !IsIconic(hwnd_) && view_->PickTabWindowDrop(screen, target);
  }

  bool PresentTabWindowCue(void* context,
                           HWND source,
                           void* source_context,
                           uint64_t serial,
                           const RECT* screen) {
    if (!OwnsPinnedRegularRegistration(hwnd_, context) || !view_)
      return false;
    if (!screen) {
      if (foreign_tab_source_ != source ||
          foreign_tab_context_ != source_context ||
          foreign_tab_serial_ != serial)
        return false;
      view_->PresentForeignTabCue(nullptr);
      foreign_tab_source_ = nullptr;
      foreign_tab_context_ = nullptr;
      foreign_tab_serial_ = 0;
      return true;
    }
    POINT first{screen->left, screen->top}, last{screen->right, screen->bottom};
    RECT client{};
    if (!serial || source == hwnd_ || settings_.open() || unload_dialog_ ||
        !primary_ready_ || primary_close_queued_ || regular_close_queued_ ||
        !ScreenToClient(hwnd_, &first) || !ScreenToClient(hwnd_, &last) ||
        !GetClientRect(hwnd_, &client) || first.x < 0 || first.y < 0 ||
        last.x > client.right || last.y > client.bottom || first.x >= last.x ||
        first.y >= last.y)
      return false;
    const RECT cue{first.x, first.y, last.x, last.y};
    view_->PresentForeignTabCue(&cue);
    foreign_tab_source_ = source;
    foreign_tab_context_ = source_context;
    foreign_tab_serial_ = serial;
    return true;
  }

  bool BindPinnedSplitSidebar(HWND owner,
                              void* context,
                              ReadPinnedSplitDragSource source,
                              PreparePinnedSplitSidebarDrop prepare) {
    if (!OwnsPinnedSplit(owner, context) || (!!source != !!prepare))
      return false;
    view_->BindPinnedSplitSidebar(owner, context, source, prepare);
    return true;
  }

  bool OwnsSplitDropCapture(HWND owner,
                            void* context,
                            uint64_t serial,
                            HWND capture,
                            bool released) const {
    return OwnsPinnedSplit(owner, context) && !settings_.open() &&
           !unload_dialog_ && IsWindowVisible(owner) &&
           IsWindowEnabled(owner) && !IsIconic(owner) &&
           GetForegroundWindow() == owner &&
           view_->OwnsSplitDropCapture(serial, capture, released);
  }

  bool OwnsPinnedSplit(HWND owner, void* context) const {
    return context && context == pinned_split_context_ && view_ &&
           primary_ready_ && !primary_close_queued_ && !regular_close_queued_ &&
           OwnsPinnedRegularRegistration(owner, context);
  }

  bool CanUsePinnedSplit(HWND owner, void* context) const {
    return OwnsPinnedSplit(owner, context) && !settings_.open() &&
           !unload_dialog_ && view_->CanUsePinnedSplit();
  }

  bool UpdatePinnedSplit(HWND owner,
                         void* context,
                         const PinnedSplitPaneDisplay* panes,
                         size_t count) {
    if (!OwnsPinnedSplit(owner, context) || (count && !panes))
      return false;
    if (count && (settings_.open() || unload_dialog_ || IsIconic(owner))) {
      view_->HidePinnedSplit();
      return false;
    }
    return view_->UpdatePinnedSplit({panes, count});
  }

  bool HoverPinnedSplit(HWND owner, void* context, const char* pane) {
    return OwnsPinnedSplit(owner, context) && view_->HoverPinnedSplit(pane);
  }

  bool HidePinnedSplit(HWND owner, void* context) {
    if (!OwnsPinnedSplit(owner, context))
      return false;
    view_->HidePinnedSplit();
    return true;
  }

  bool BindPinnedOrdinaryTabReorder(HWND owner,
                                    OrdinaryTabReorderCallbacks callbacks) {
    if (!OwnsPinnedTabFocus(callbacks.context, owner) || !view_ ||
        callbacks_.workspace_action ||
        (!!callbacks.generation != !!callbacks.move) ||
        (callbacks.move && (!primary_ready_ || primary_close_queued_))) {
      return false;
    }
    view_->BindPinnedOrdinaryTabReorder(owner, callbacks, [this, owner] {
      return owner == hwnd_ && primary_ready_ && !primary_close_queued_ &&
             IsWindowEnabled(owner) && !settings_.open() && !unload_dialog_;
    });
    return true;
  }

  bool BindPinnedInlineTabRename(HWND owner,
                                 InlineTabRenameCallbacks callbacks,
                                 ValidatePinnedInlineTabRename validate,
                                 PinnedInlineRenameText text = nullptr) {
    if (!OwnsPinnedTabFocus(callbacks.context, owner) || !view_ ||
        callbacks_.workspace_action ||
        (!!callbacks.begin != !!callbacks.finish) ||
        (!!callbacks.begin != !!validate) ||
        (validate && (!primary_ready_ || primary_close_queued_))) {
      return false;
    }
    view_->BindPinnedInlineTabRename(
        owner, callbacks, validate,
        [this, owner] {
          return owner == hwnd_ && primary_ready_ && !primary_close_queued_ &&
                 IsWindowEnabled(owner) && !settings_.open() &&
                 !unload_dialog_ &&
                 PrimaryOwnsActivation(GetForegroundWindow());
        },
        text);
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
      if (pinned_browser_owner_ && !IsRegularSecondary() &&
          GetFocus() == hwnd_) {
        const HWND owner = hwnd_;
        const auto lifetime = std::weak_ptr<int>(primary_lifetime_);
        const auto view = view_.get();
        const auto can_focus = [this, lifetime, owner, view](HWND focus) {
          if (lifetime.expired())
            return false;
          for (const int key :
               {VK_LBUTTON, VK_RBUTTON, VK_MBUTTON, VK_XBUTTON1, VK_XBUTTON2}) {
            if (GetAsyncKeyState(key) & 0x8000)
              return false;
          }
          GUITHREADINFO gui{sizeof(gui)};
          return view_.get() == view && !view->HasPage() &&
                 OwnsForegroundPinnedPrimary(owner, callbacks_.context) &&
                 !regular_close_queued_ && !unload_dialog_ &&
                 !IsIconic(owner) && IsWindowVisible(owner) &&
                 GetFocus() == focus && !GetCapture() && CanOpenPrivate() &&
                 GetGUIThreadInfo(GetCurrentThreadId(), &gui) &&
                 gui.hwndActive == owner && gui.hwndFocus == focus &&
                 !gui.hwndCapture && !gui.hwndMenuOwner && !gui.hwndMoveSize &&
                 !(gui.flags & (GUI_INMENUMODE | GUI_POPUPMENUMODE |
                                GUI_SYSTEMMENUMODE | GUI_INMOVESIZE)) &&
                 EnumThreadWindows(
                     GetCurrentThreadId(),
                     [](HWND popup, LPARAM context) -> BOOL {
                       const HWND owner = reinterpret_cast<HWND>(context);
                       return popup == owner || !IsWindowVisible(popup) ||
                              GetAncestor(popup, GA_ROOTOWNER) != owner;
                     },
                     reinterpret_cast<LPARAM>(owner));
        };
        try {
          if (!can_focus(owner) || !island_ || !site_)
            return;
          const HWND site =
              Microsoft::UI::GetWindowFromWindowId(site_.WindowId());
          const auto owns_site = [owner, site] {
            return site && GetParent(site) == owner &&
                   GetWindowThreadProcessId(site, nullptr) ==
                       GetCurrentThreadId() &&
                   IsWindowVisible(site) && IsWindowEnabled(site);
          };
          if (!owns_site())
            return;
          const auto root = view->Root().XamlRoot();
          const auto content = root ? root.ContentIsland() : nullptr;
          if (!content)
            return;
          // A fresh native frame has not entered its XAML Island yet.
          using Microsoft::UI::Input::InputFocusController;
          const auto controller = InputFocusController::GetForIsland(content);
          if (!controller || !can_focus(owner) || !owns_site() ||
              !controller.TrySetFocus()) {
            return;
          }
          const HWND focus = GetFocus();
          if (!can_focus(focus) || !owns_site() ||
              (focus != site && !IsChild(site, focus)) ||
              !controller.HasFocus() || !can_focus(focus)) {
            return;
          }
          view->FocusEmptyPage();
        } catch (const hresult_error& error) {
          OutputDebugStringW(error.message().c_str());
        }
        return;
      }
      view_->FocusEmptyPage();
    }
  }

  void UpdateSpaceStyle(const SpaceStyleDisplay& style) {
    if (view_->UpdateSpaceStyle(style))
      ApplyTheme();
  }

  struct PinnedQuickViewPresentation {
    PinnedQuickViewKey key;
    PinnedQuickViewCallbacks callbacks;
    void* context;
    bool prompt = false;
    bool can_promote = false;
  };

  bool OwnsPinnedQuickViewOwner(HWND owner, void* context) const {
    DWORD process = 0;
    return context &&
           GetWindowThreadProcessId(owner, &process) == GetCurrentThreadId() &&
           process == GetCurrentProcessId() &&
           OwnsPinnedTabFocus(context, owner) && primary_lifetime_ &&
           primary_ready_ && view_ && island_ && site_ &&
           !callbacks_.workspace_action &&
           (!IsRegularSecondary() || regular_callbacks_armed_);
  }

  bool OwnsPinnedQuickView(void* context, PinnedQuickViewKey key) const {
    if (!pinned_quick_view_ || !key.window || !key.generation ||
        !OwnsPinnedQuickViewOwner(key.owner, context))
      return false;
    const auto& current = *pinned_quick_view_;
    DWORD process = 0;
    RECT viewport{};
    return current.context == context && current.key.owner == key.owner &&
           current.key.window == key.window &&
           current.key.generation == key.generation &&
           GetWindowThreadProcessId(key.window, &process) ==
               GetCurrentThreadId() &&
           process == GetCurrentProcessId() &&
           GetWindow(key.window, GW_OWNER) == key.owner &&
           view_->QuickViewViewport(key.window, viewport);
  }

  bool CanActOnPinnedQuickView(void* context, PinnedQuickViewKey key) const {
    if (!OwnsPinnedQuickView(context, key) || primary_close_queued_ ||
        regular_close_queued_ || pinned_quick_view_->prompt ||
        !IsWindowVisible(key.owner) || !IsWindowEnabled(key.owner) ||
        IsIconic(key.owner) || !IsWindowVisible(key.window) ||
        !IsWindowEnabled(key.window) || settings_.open() || unload_dialog_)
      return false;
    const auto foreground = GetForegroundWindow();
    return foreground == key.owner || foreground == key.window;
  }

  bool PinnedQuickViewBounds(HWND owner, const RECT& source) const {
    RECT bounds{};
    return GetClientRect(owner, &bounds) && source.left >= 0 &&
           source.top >= 0 && source.right > source.left &&
           source.bottom > source.top && source.right <= bounds.right &&
           source.bottom <= bounds.bottom;
  }

  PinnedQuickViewKey OpenPinnedQuickView(HWND owner,
                                         void* context,
                                         PinnedQuickViewCallbacks callbacks,
                                         const RECT* source,
                                         bool motion = false,
                                         const POINT* origin = nullptr) {
    if (!source || !callbacks.request_close || pinned_quick_view_ ||
        !OwnsPinnedQuickViewOwner(owner, context) || primary_close_queued_ ||
        regular_close_queued_ || !IsWindowVisible(owner) ||
        !IsWindowEnabled(owner) || IsIconic(owner) ||
        GetForegroundWindow() != owner || settings_.open() || unload_dialog_ ||
        !PinnedQuickViewBounds(owner, *source) ||
        !view_->CanOpenPinnedQuickView())
      return {};
    const auto generation = NextPinnedQuickViewGeneration();
    if (!generation)
      return {};
    pinned_quick_view_.emplace(PinnedQuickViewPresentation{
        {owner, nullptr, generation}, callbacks, context});
    const auto promote = callbacks.request_promote
                             ? +[](void* target) {
                                 static_cast<AvenWindow*>(target)
                                     ->RequestPinnedQuickView(true);
                               }
                             : nullptr;
    const auto lifetime = std::weak_ptr<int>(primary_lifetime_);
    try {
      const auto shell = view_->OpenPinnedQuickView(
          this,
          [](void* target) {
            static_cast<AvenWindow*>(target)->RequestPinnedQuickView(false);
          },
          promote, *source, motion, origin);
      if (!lifetime.lock())
        return {};
      if (!pinned_quick_view_ ||
          pinned_quick_view_->key.generation != generation)
        return {};
      pinned_quick_view_->key.window = shell;
      const auto key = pinned_quick_view_->key;
      if (OwnsPinnedQuickView(context, key))
        return key;
    } catch (const hresult_error& error) {
      if (!lifetime.lock())
        return {};
      OutputDebugStringW(error.message().c_str());
    }
    RetirePinnedQuickView();
    return {};
  }

  bool LayoutPinnedQuickView(void* context,
                             PinnedQuickViewKey key,
                             const RECT* source,
                             RECT* viewport) {
    if (!source || !viewport || !OwnsPinnedQuickView(context, key) ||
        !PinnedQuickViewBounds(key.owner, *source))
      return false;
    view_->PositionQuickView(*source);
    RECT current{};
    if (!OwnsPinnedQuickView(context, key) ||
        !view_->QuickViewViewport(key.window, current))
      return false;
    *viewport = current;
    return true;
  }

  bool FramePinnedQuickView(void* context,
                            PinnedQuickViewKey key,
                            PinnedQuickViewMotionFrame frame) {
    return OwnsPinnedQuickView(context, key) && view_->FrameQuickView(frame);
  }

  bool SettlePinnedQuickViewMotion(void* context, PinnedQuickViewKey key) {
    return OwnsPinnedQuickView(context, key) && view_->SettleQuickViewMotion();
  }

  bool UpdatePinnedQuickView(void* context,
                             PinnedQuickViewKey key,
                             PinnedQuickViewDisplay display) {
    if (!display.origin || !display.error ||
        !OwnsPinnedQuickView(context, key) ||
        (display.can_promote && !pinned_quick_view_->callbacks.request_promote))
      return false;
    view_->SetQuickViewOrigin(display.origin);
    view_->UpdateQuickViewPromotion(display.can_promote, display.error);
    pinned_quick_view_->can_promote = display.can_promote;
    return true;
  }

  bool PromptPinnedQuickView(void* context,
                             PinnedQuickViewKey key,
                             bool presented) {
    if (!OwnsPinnedQuickView(context, key))
      return false;
    if (pinned_quick_view_->prompt == presented)
      return true;
    if (!presented && (!IsWindowVisible(key.owner) || IsIconic(key.owner)))
      return false;
    if (!view_->SetPinnedQuickViewPrompt(presented))
      return false;
    pinned_quick_view_->prompt = presented;
    return true;
  }

  bool ClosePinnedQuickView(void* context, PinnedQuickViewKey key) {
    if (!OwnsPinnedQuickView(context, key))
      return false;
    RetirePinnedQuickView();
    return true;
  }

  void RetirePinnedQuickView() {
    if (!pinned_quick_view_)
      return;
    pinned_quick_view_.reset();
    if (view_)
      view_->ClosePinnedQuickView();
  }

  void RequestPinnedQuickView(bool promote) {
    if (!pinned_quick_view_)
      return;
    const auto current = *pinned_quick_view_;
    if (!CanActOnPinnedQuickView(current.context, current.key) ||
        (promote && !current.can_promote))
      return;
    const auto request = promote ? current.callbacks.request_promote
                                 : current.callbacks.request_close;
    if (request)
      request(current.context, current.key);
  }

  bool CanRoutePinnedQuickViewInput(void* context,
                                    PinnedQuickViewKey key,
                                    const MSG* message) const {
    if (!message || !message->hwnd || !OwnsPinnedQuickView(context, key))
      return false;
    HWND target = message->hwnd;
    if (target == key.window) {
      if (message->message < WM_KEYFIRST || message->message > WM_KEYLAST)
        return false;
      target = GetFocus();
    }
    return view_->OwnsPinnedQuickViewInputSite(target);
  }

  bool QuickViewViewport(HWND target, RECT& viewport) const {
    return view_ && view_->QuickViewViewport(target, viewport);
  }

  HWND OpenQuickView(void* context,
                     void (*close)(void*),
                     const RECT& source,
                     bool external_actions = false) {
    if (pinned_quick_view_)
      return nullptr;
    return view_
               ? view_->OpenQuickView(context, close, source, external_actions)
               : nullptr;
  }

  void PositionQuickView(const RECT& source) {
    if (pinned_quick_view_)
      return;
    if (view_)
      view_->PositionQuickView(source);
  }

  void SetQuickViewOrigin(const wchar_t* origin) {
    if (pinned_quick_view_)
      return;
    if (view_)
      view_->SetQuickViewOrigin(origin);
  }

  void SetQuickViewPrompt(bool presented) {
    if (pinned_quick_view_)
      return;
    if (view_)
      view_->SetQuickViewPrompt(presented);
  }

  void CloseQuickView() {
    if (pinned_quick_view_)
      return;
    if (view_)
      view_->CloseQuickView();
  }

  void BindQuickViewPromotion(void* context, void (*promote)(void*)) {
    if (pinned_quick_view_)
      return;
    if (view_)
      view_->BindQuickViewPromotion(context, promote);
  }

  void UpdateQuickViewPromotion(bool ready, const wchar_t* error) {
    if (pinned_quick_view_)
      return;
    if (view_)
      view_->UpdateQuickViewPromotion(ready, error);
  }

  bool CanOpenPinnedRecentTabs(HWND owner, void* context) const {
    return context && OwnsPinnedTabFocus(context, owner) && view_ &&
           primary_ready_ && !primary_close_queued_ && !regular_close_queued_ &&
           (!IsRegularSecondary() || full_regular_window_) &&
           !settings_.open() && !unload_dialog_ && !pinned_recent_.generation &&
           GetForegroundWindow() == owner && IsWindowVisible(owner) &&
           IsWindowEnabled(owner) && !IsIconic(owner) &&
           view_->CanOpenPinnedRecentTabs();
  }
  PinnedRecentTabsKey OpenPinnedRecentTabs(
      HWND owner,
      void* context,
      PinnedRecentTabsActionCallback action) {
    if (!context || !action || !OwnsPinnedTabFocus(context, owner) || !view_ ||
        !primary_ready_ || primary_close_queued_ || regular_close_queued_ ||
        (IsRegularSecondary() && !full_regular_window_) || settings_.open() ||
        unload_dialog_ || pinned_recent_.generation ||
        GetForegroundWindow() != owner || !IsWindowVisible(owner) ||
        !IsWindowEnabled(owner) || IsIconic(owner))
      return {};
    pinned_recent_ = {owner, ++pinned_recent_generation_};
    pinned_recent_context_ = context;
    pinned_recent_action_ = action;
    const auto key = pinned_recent_;
    bool opened = false;
    try {
      opened = view_->OpenPinnedRecentTabs(
          this, [](void* context, RecentTabsAction action, const char* id) {
            auto* self = static_cast<AvenWindow*>(context);
            const auto key = self->pinned_recent_;
            const auto callback = self->pinned_recent_action_;
            auto* target = self->pinned_recent_context_;
            if (key.generation && callback)
              callback(target, key, action, id);
          });
    } catch (const hresult_error&) {
      ClosePinnedRecentTabs(context, key);
      throw;
    }
    if (!opened || pinned_recent_ != key) {
      ClosePinnedRecentTabs(context, key);
      return {};
    }
    return key;
  }
  bool UpdatePinnedRecentTabs(void* context,
                              PinnedRecentTabsKey key,
                              const RecentTabDisplay* rows,
                              size_t count) {
    if (!key.generation || key != pinned_recent_ ||
        context != pinned_recent_context_ ||
        !OwnsPinnedTabFocus(context, key.owner) || !view_ || (!rows && count))
      return false;
    view_->UpdateRecentTabs(rows, count);
    return pinned_recent_ == key;
  }
  bool ClosePinnedRecentTabs(
      void* context,
      PinnedRecentTabsKey key,
      void* focus_context = nullptr,
      PinnedRecentTabsFocusCallback can_restore = nullptr) {
    if (!key.generation || key != pinned_recent_ ||
        context != pinned_recent_context_)
      return false;
    pinned_recent_ = {};
    pinned_recent_action_ = nullptr;
    pinned_recent_context_ = nullptr;
    const auto lifetime = std::weak_ptr<int>(primary_lifetime_);
    if (view_)
      view_->CloseRecentTabs();
    if (can_restore && can_restore(focus_context, key) && !lifetime.expired() &&
        view_ && pinned_recent_generation_ == key.generation &&
        !pinned_recent_.generation && OwnsPinnedTabFocus(context, key.owner) &&
        primary_ready_ && !primary_close_queued_ && !regular_close_queued_)
      view_->RestoreRecentFindFocus();
    return true;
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

  bool BindTour(HWND owner, void* context, void (*open)(void*)) {
    if (!open || !view_ || !OwnsPinnedRegularRegistration(owner, context))
      return false;
    view_->BindGettingStarted([context, open] { open(context); });
    return true;
  }

  bool BindPinnedSettings(HWND owner, void* context, void (*open)(void*)) {
    if (!OwnsPinnedTabFocus(context, owner) || !view_ ||
        callbacks_.workspace_action ||
        (open &&
         (!primary_ready_ || primary_close_queued_ || regular_close_queued_ ||
          (IsRegularSecondary() && !OwnsPinnedRegularChildFooter(context))))) {
      return false;
    }
    if (open) {
      view_->BindSettingsEntry(
          [this, context, owner,
           lifetime = std::weak_ptr<int>(primary_lifetime_)] {
            if (const auto alive = lifetime.lock();
                alive && pinned_settings_open_ &&
                OwnsPinnedTabFocus(context, owner)) {
              pinned_settings_open_(context);
            }
          });
      pinned_settings_open_ = open;
    } else {
      pinned_settings_open_ = nullptr;
      view_->BindSettingsEntry({});
      view_->BindGettingStarted({});
      settings_.Close();
    }
    return true;
  }

  bool OpenSettings(SettingsValues values,
                    void* context,
                    bool (*apply)(void*, Setting, bool),
                    void (*closed)(void*),
                    uint32_t supported = kPinnedSettingsSidebar,
                    SearchProviderSettingsCallbacks search_providers = {},
                    NativeSearchSettingsCallbacks native_search = {},
                    NativeDownloadSettingsCallbacks native_downloads = {},
                    GeneralSettingsCallbacks general = {}) {
    const bool pinned = pinned_browser_owner_;
    if (!Windowed() || !hwnd_ || !view_ ||
        (pinned &&
         (!pinned_settings_open_ || !apply || !closed ||
          !OwnsPinnedTabFocus(context, hwnd_) || !primary_ready_ ||
          primary_close_queued_ || regular_close_queued_ || unload_dialog_ ||
          !IsWindowVisible(hwnd_) || !IsWindowEnabled(hwnd_) ||
          !PrimaryOwnsActivation(GetForegroundWindow()))) ||
        !view_->PrepareSettings(pinned)) {
      return false;
    }
    return settings_.Open(
        hwnd_, values, context, apply,
        [this, context, closed, pinned] {
          if (!pinned && view_ && !view_->HasPage())
            view_->FocusEmptyPage();
          else
            closed(context);
        },
        pinned, supported, search_providers, native_search, native_downloads,
        general);
  }

  bool OpenPinnedGeneralSettings(
      HWND owner,
      void* context,
      SettingsValues values,
      uint32_t supported,
      bool (*apply)(void*, Setting, bool),
      void (*closed)(void*),
      SearchProviderSettingsCallbacks search_providers = {},
      NativeSearchSettingsCallbacks native_search = {},
      NativeDownloadSettingsCallbacks native_downloads = {},
      GeneralSettingsCallbacks general = {}) {
    if (!supported || (supported & ~kPinnedSettingsKnown) ||
        (IsRegularSecondary() && !full_regular_window_ &&
         (supported & kPinnedSettingsSidebar)) ||
        !pinned_settings_open_ || !OwnsPinnedTabFocus(context, owner))
      return false;
    if (!search_providers.read || !search_providers.validate ||
        !search_providers.add || !search_providers.remove)
      search_providers = {};
    if (native_search.read &&
        (!search_providers.read ||
         !winui::ProfileSearchSettings::Available(native_search)))
      return false;
    if (native_downloads.read &&
        (!search_providers.read ||
         !winui::ProfileDownloadSettings::Available(native_downloads)))
      return false;
    return OpenSettings(values, context, apply, closed, supported,
                        search_providers, native_search, native_downloads,
                        general);
  }

  bool UpdatePinnedGeneralSettings(HWND owner,
                                   void* context,
                                   SettingsValues values) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           settings_.UpdatePinned(owner, context, values);
  }

  bool RefreshPinnedSearchProviders(HWND owner, void* context) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !primary_close_queued_ && !regular_close_queued_ &&
           settings_.RefreshPinnedSearchProviders(owner, context);
  }

  ElementTheme HoverTheme() const { return view_->Root().ActualTheme(); }

  bool BindPinnedHover(HWND owner,
                       void* context,
                       LinkHoverSettingsCallbacks callbacks) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !primary_close_queued_ && !regular_close_queued_ &&
           settings_.BindHover(owner, context, callbacks);
  }
  bool AdmitPinnedHover(HWND owner,
                        void* context,
                        HWND settings,
                        bool editing) const {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !primary_close_queued_ && !regular_close_queued_ &&
           !unload_dialog_ &&
           settings_.AdmitHover(owner, context, settings, editing);
  }

  XamlRoot ApplicationQuitRoot(ShortcutRouteKey key) const {
    if (!view_ || !primary_lifetime_ || !primary_ready_ ||
        primary_close_queued_ || regular_close_queued_ || unload_dialog_)
      return nullptr;
    if (key.scope == 4 && key.parent == hwnd_)
      return settings_.ApplicationQuitRoot(key.window, key.context);
    if (key.scope == 7 && key.parent == hwnd_ &&
        OwnsPinnedQuickView(key.context,
                            {key.parent, key.window, key.generation}))
      return view_->ApplicationQuitRoot();
    return key.scope == 0 && !key.parent && !key.generation &&
                   OwnsPinnedTabFocus(key.context, key.window)
               ? view_->ApplicationQuitRoot()
               : nullptr;
  }
  bool ApplicationQuitUi(ShortcutRouteKey key,
                         PreparedCloseKey ticket,
                         ApplicationQuitUiAction action) {
    if (!ApplicationQuitRoot(key))
      return false;
    if (action == ApplicationQuitUiAction::kActivate) {
      if (key.scope == 4)
        settings_.ActivateApplicationQuit();
      else if (native_)
        native_.Activate();
      else if (hwnd_)
        SetActiveWindow(hwnd_);
      return true;
    }
    const bool pending = action == ApplicationQuitUiAction::kBusy;
    if (!view_->SetApplicationQuit(ticket, pending))
      return false;
    if (!settings_.SetApplicationQuit(ticket, pending)) {
      if (pending)
        view_->SetApplicationQuit(ticket, false);
      return false;
    }
    return true;
  }
  bool ApplicationQuitDraft(ShortcutRouteKey key,
                            PreparedCloseKey ticket,
                            void* context,
                            void (*visit)(void*,
                                          const SpaceStyleDisplay*,
                                          const SpaceStyleDisplay*)) const {
    return key.scope == 0 && ApplicationQuitRoot(key) &&
           view_->SnapshotApplicationQuit(ticket, context, visit);
  }
  bool BindApplicationQuit(ShortcutRouteKey source,
                           bool (*request)(ShortcutRouteKey)) {
    if (!request || source.scope != 0 || !ApplicationQuitRoot(source))
      return false;
    const auto lifetime = std::weak_ptr<int>(primary_lifetime_);
    view_->BindApplicationQuit([this, lifetime, source, request] {
      if (lifetime.expired() || !ApplicationQuitRoot(source) ||
          GetForegroundWindow() != source.window)
        return;
      request(source);
    });
    return true;
  }

  bool SetShortcutLabels(ShortcutRouteKey key,
                         std::map<std::string, std::wstring> labels) {
    if (key.scope != 0 || key.generation || key.parent ||
        !OwnsPinnedTabFocus(key.context, key.window) || !view_)
      return false;
    view_->SetBrowserShortcutLabels(std::move(labels));
    return true;
  }
  bool ShowDeveloperCapture(ShortcutRouteKey key, const CaptureDisplay& data) {
    if (key.scope || key.generation || key.parent ||
        !OwnsPinnedTabFocus(key.context, key.window) || !view_)
      return false;
    if (data.event != CaptureEvent::kClose &&
        (primary_close_queued_ || regular_close_queued_ || unload_dialog_ ||
         settings_.open()))
      return false;
    return view_->ShowDeveloperCapture(key, data);
  }

  bool SetDeveloperMode(ShortcutRouteKey key,
                        uint64_t ticket,
                        bool enabled,
                        bool source,
                        DeveloperMenuAction invoke) {
    if (key.scope || key.generation || key.parent ||
        !OwnsPinnedTabFocus(key.context, key.window) || !view_ ||
        primary_close_queued_ || regular_close_queued_)
      return false;
    std::function<void()> toggle, view_source;
    if (ticket && invoke) {
      toggle = [=] { invoke(key, ticket, false); };
      if (source)
        view_source = [=] { invoke(key, ticket, true); };
    }
    view_->SetDeveloperMode(ticket && enabled, std::move(toggle),
                            std::move(view_source));
    return true;
  }
  bool ShowWebsite(ShortcutRouteKey key, const WebsiteFullscreenDisplay& data) {
    if (!view_ || key.scope || key.generation || key.parent ||
        !OwnsPinnedTabFocus(key.context, key.window))
      return false;
    const bool closing = data.event == WebsiteFullscreenEvent::kExit;
    if (!closing && (primary_close_queued_ || regular_close_queued_ ||
                     settings_.open() || unload_dialog_))
      return false;
    const auto app = native_ ? native_.AppWindow() : primary_app_window_;
    bool handled = view_->ShowWebsite(key, data, app);
    if (handled && view_ &&
        (closing || data.event == WebsiteFullscreenEvent::kEnter)) {
      UpdateTitleBarRegions();
      Resize();
    }
    return handled;
  }

  bool BindShortcutRoute(ShortcutRouteKey key) {
    if (key.scope != 0 || key.generation || key.parent ||
        !OwnsPinnedTabFocus(key.context, key.window) || !view_ ||
        primary_close_queued_ || regular_close_queued_)
      return false;
    view_->BindBrowserShortcutRouting();
    return true;
  }
  bool CanShortcutRoute(ShortcutRouteKey key, const char* command) const {
    if (view_ && view_->website)
      return false;
    if (!command || primary_close_queued_ || regular_close_queued_ ||
        unload_dialog_)
      return false;
    if (key.scope == 4)
      return key.parent == hwnd_ &&
             settings_.CanShortcutInput(key.window, key.context, command);
    if (key.scope != 0 || key.generation ||
        !OwnsPinnedTabFocus(key.context, key.window) || !view_)
      return false;
    // For an editor popup, the regular route also carries the exact input
    // HWND. Require both native ownership and focus within the XAML panel.
    if (key.parent) {
      const auto popup = GetAncestor(key.parent, GA_ROOT);
      const auto front = GetForegroundWindow();
      return key.parent == GetFocus() && (front == hwnd_ || front == popup) &&
             IsPrimaryWinUIPopup(popup) && IsWindowEnabled(popup) &&
             view_->CanBrowserShortcut(command, /*editor_popup=*/true) &&
             key.parent == GetFocus();
    }
    return std::string_view(command).starts_with("settings/")
               ? settings_.CanSelectCommandSection(key.window, key.context)
               : view_->CanBrowserShortcut(command);
  }
  bool CanReloadSidebar(ShortcutRouteKey key, HWND input) const {
    if (key.scope != 0 || !input || GetFocus() != input || !island_ || !site_ ||
        !CanShortcutRoute(key, "reload") || !CanUsePageHistory(key.window))
      return false;
    const HWND site = Microsoft::UI::GetWindowFromWindowId(site_.WindowId());
    return site && GetParent(site) == key.window && IsIslandTabFocused(site) &&
           view_->SidebarTabFocused() && GetFocus() == input;
  }

  bool PerformShortcutRoute(ShortcutRouteKey key, const char* command) {
    if (!CanShortcutRoute(key, command))
      return false;
    if (key.scope == 4)
      return settings_.PerformShortcutInput(key.window, key.context, command);
    const std::string_view id(command);
    if (id == "fullscreen") {
      // Release a transient edge or divider before changing screen geometry.
      const auto lifetime = std::weak_ptr<int>(primary_lifetime_);
      view_->ResetReveal();
      if (lifetime.expired() || !CanShortcutRoute(key, command))
        return false;
    }
    const auto window = native_ ? native_.AppWindow() : primary_app_window_;
    if (winui::PerformShortcutWindow(window, command))
      return true;
    if (id.starts_with("settings/"))
      return settings_.SelectCommandSection(id.substr(9));
    // WinUI can remember its last focused control while the page owns input.
    if (id == "dismissFeature" && OwnsIslandFocus(key.window) &&
        view_->DismissFocusedDownloadHover())
      return true;
    return view_->PerformBrowserShortcut(command);
  }
  bool AdmitPinnedShortcuts(HWND owner,
                            void* context,
                            HWND settings,
                            bool write) const {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !primary_close_queued_ && !regular_close_queued_ &&
           !unload_dialog_ &&
           settings_.AdmitShortcuts(owner, context, settings, write);
  }
  bool ShortcutRecordState(HWND owner,
                           void* context,
                           HWND settings,
                           const char* command,
                           bool active,
                           const wchar_t* error) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           settings_.ShortcutRecordState(owner, context, settings, command,
                                         active, error);
  }
  bool RefreshShortcuts(HWND owner, void* context) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           settings_.RefreshShortcuts(owner, context);
  }

  bool BindDiagnostics(HWND owner, void* context, DiagnosticsControl control) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !primary_close_queued_ && !regular_close_queued_ &&
           settings_.BindDiagnostics(owner, context, control);
  }

  bool AdmitDiagnostics(HWND owner, void* context, HWND settings, bool write) const {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !unload_dialog_ && !primary_close_queued_ && !regular_close_queued_ &&
           settings_.AdmitDiagnostics(owner, context, settings, write);
  }

  bool BindBlockingSettings(HWND owner, void* context, ContentBlockingSettingsCallbacks callbacks) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
        !primary_close_queued_ && !regular_close_queued_ && settings_.BindContentBlocking(owner, context, callbacks);
  }
  bool AdmitBlockingSettings(HWND owner, void* context, HWND settings, bool write) const {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) && !unload_dialog_ &&
        !primary_close_queued_ && !regular_close_queued_ && settings_.AdmitContentBlocking(owner, context, settings, write);
  }

  bool BindIntegrations(HWND owner, void* context, IntegrationQuery query) {
    if (!view_ || !query || !OwnsPinnedTabFocus(context, owner))
      return false;
    auto request = [query, context](const winui::integrations::Object& data) {
      return winui::integrations::Call(context, query, data);
    };
    settings_.BindIntegrations(request);
    view_->BindIntegrations(request);
    return true;
  }

  bool BindPinnedShortcutIcon(HWND owner,
                              void* context,
                              SettingsShortcutIconCallbacks callbacks) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !primary_close_queued_ && !regular_close_queued_ &&
           settings_.BindShortcutIcon(owner, context, callbacks);
  }
  bool AdmitPinnedShortcutIcon(HWND owner,
                               void* context,
                               HWND settings,
                               bool write) const {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !primary_close_queued_ && !regular_close_queued_ &&
           !unload_dialog_ &&
           settings_.AdmitShortcutIcon(owner, context, settings, write);
  }

  bool BindPinnedLinks(HWND owner,
                       void* context,
                       LinksSettingsCallbacks callbacks) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !primary_close_queued_ && !regular_close_queued_ &&
           settings_.BindLinks(owner, context, callbacks);
  }
  bool AdmitPinnedLinks(HWND owner,
                        void* context,
                        HWND settings,
                        LinksSettingsAction action) const {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !primary_close_queued_ && !regular_close_queued_ &&
           !unload_dialog_ &&
           settings_.AdmitLinks(owner, context, settings, action);
  }
  bool RefreshPinnedLinks(HWND owner, void* context) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !primary_close_queued_ && !regular_close_queued_ &&
           settings_.RefreshLinks(owner, context);
  }
  bool HidePinnedLinksForGlance(HWND owner, void* context, HWND settings) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !primary_close_queued_ && !regular_close_queued_ &&
           !unload_dialog_ && settings_.HideForGlance(owner, context, settings);
  }

  bool BindGlanceLauncher(HWND owner,
                          void* context,
                          GlanceLauncherCallbacks callbacks) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !unload_dialog_ && !primary_close_queued_ &&
           !regular_close_queued_ &&
           settings_.BindGlanceLauncher(owner, context, callbacks);
  }
  bool BindGlanceShortcutSettings(HWND owner,
                                  void* context,
                                  GlanceShortcutCallbacks callbacks) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !unload_dialog_ && !primary_close_queued_ &&
           !regular_close_queued_ &&
           settings_.BindGlanceShortcutSettings(owner, context, callbacks);
  }
  bool BindGlanceModifierSettings(HWND owner,
                                  void* context,
                                  PinnedLinksSettingsCallbacks callbacks) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !unload_dialog_ && !primary_close_queued_ &&
           !regular_close_queued_ &&
           settings_.BindGlanceModifierSettings(owner, context, callbacks);
  }
  bool BindGlanceArchiveSettings(HWND owner,
                                 void* context,
                                 GlanceArchiveCallbacks callbacks) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !unload_dialog_ && !primary_close_queued_ &&
           !regular_close_queued_ &&
           settings_.BindGlanceArchiveSettings(owner, context, callbacks);
  }
  bool AdmitGlanceLauncher(HWND owner,
                           void* context,
                           HWND settings,
                           bool editing) const {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !unload_dialog_ && !primary_close_queued_ &&
           !regular_close_queued_ &&
           settings_.AdmitGlanceLauncher(owner, context, settings, editing);
  }
  bool RefreshGlanceLauncher(HWND owner, void* context) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           settings_.RefreshGlanceLauncher(owner, context);
  }

  bool HideForGlanceLauncher(HWND owner, void* context, HWND settings) {
    return AdmitGlanceLauncher(owner, context, settings, true) &&
           settings_.HideForGlanceLauncher(owner, context, settings);
  }
  bool BindPinnedLinksSettings(HWND owner,
                               void* context,
                               PinnedLinksSettingsCallbacks callbacks) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !unload_dialog_ && !primary_close_queued_ &&
           !regular_close_queued_ &&
           settings_.BindPinnedLinksSettings(owner, context, callbacks);
  }
  bool AdmitPinnedLinksSettings(HWND owner,
                                void* context,
                                HWND settings,
                                bool editing) const {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !unload_dialog_ && !primary_close_queued_ &&
           !regular_close_queued_ &&
           settings_.AdmitPinnedLinksSettings(owner, context, settings,
                                              editing);
  }
  bool RefreshPinnedLinksSettings(HWND owner, void* context) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           settings_.RefreshPinnedLinksSettings(owner, context);
  }

  bool BindWebsiteSettings(HWND owner,
                           void* context,
                           WebsiteSettingsCallbacks callbacks) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !unload_dialog_ && !primary_close_queued_ &&
           !regular_close_queued_ &&
           settings_.BindWebsiteSettings(owner, context, callbacks);
  }
  bool AdmitWebsiteSettings(HWND owner,
                            void* context,
                            HWND settings,
                            bool editing) const {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !unload_dialog_ && !primary_close_queued_ &&
           !regular_close_queued_ &&
           settings_.AdmitWebsiteSettings(owner, context, settings, editing);
  }
  bool RefreshWebsiteSettings(HWND owner, void* context) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           settings_.RefreshWebsiteSettings(owner, context);
  }

  bool OfferSetupImport(HWND owner, void* context, void (*open)(void*)) {
    if (!open || !view_ || !OwnsPinnedTabFocus(context, owner) ||
        primary_close_queued_ || regular_close_queued_)
      return false;
    view_->OfferSetupImport(context, open);
    return true;
  }

  bool StartSetupImport(HWND owner, void* context) {
    if (!pinned_settings_open_ || !OwnsPinnedTabFocus(context, owner) ||
        primary_close_queued_ || regular_close_queued_ || unload_dialog_ ||
        !settings_.CanSelectCommandSection(owner, context) ||
        !settings_.StartSetupImport())
      return false;
    if (view_)
      view_->SetupImportOpened();
    return true;
  }

  bool BindPinnedProfiles(HWND owner,
                          void* context,
                          ProfilesSettingsCallbacks callbacks) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !primary_close_queued_ && !regular_close_queued_ &&
           settings_.BindProfiles(owner, context, callbacks);
  }
  bool AdmitPinnedProfiles(HWND owner,
                           void* context,
                           HWND settings,
                           ProfileSettingsArea area,
                           const char* profile,
                           bool editing,
                           bool editing_draft) const {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !primary_close_queued_ && !regular_close_queued_ &&
           !unload_dialog_ &&
           settings_.AdmitProfiles(owner, context, settings, area, profile,
                                   editing, editing_draft);
  }
  bool RefreshPinnedProfiles(HWND owner, void* context) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !primary_close_queued_ && !regular_close_queued_ &&
           settings_.RefreshProfiles(owner, context);
  }
  bool HidePinnedProfileManagement(HWND owner,
                                   void* context,
                                   HWND settings,
                                   ProfileSettingsArea area,
                                   const char* profile) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !primary_close_queued_ && !regular_close_queued_ &&
           !unload_dialog_ &&
           settings_.HideForProfileManagement(owner, context, settings, area,
                                              profile);
  }

  HWND DebuggingSettingsOwner() const { return settings_.DebuggingOwner(); }

  bool BindDebugging(HWND owner, void* context, DebuggingControl control) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !primary_close_queued_ && !regular_close_queued_ &&
           settings_.BindDebugging(owner, context, control);
  }

  bool AdmitDebugging(HWND owner, void* context, HWND settings,
                      bool editing) const {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !primary_close_queued_ && !regular_close_queued_ &&
           !unload_dialog_ &&
           settings_.AdmitDebugging(owner, context, settings, editing);
  }

  bool BindPinnedTraffic(HWND owner,
                         void* context,
                         TrafficControlCallbacks callbacks) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !primary_close_queued_ && !regular_close_queued_ &&
           settings_.BindTraffic(owner, context, callbacks);
  }

  bool AdmitPinnedTraffic(HWND owner,
                          void* context,
                          HWND settings,
                          bool editing) const {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !primary_close_queued_ && !regular_close_queued_ &&
           !unload_dialog_ &&
           settings_.AdmitTraffic(owner, context, settings, editing);
  }

  bool RefreshPinnedTraffic(HWND owner, void* context) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !primary_close_queued_ && !regular_close_queued_ &&
           settings_.RefreshTraffic(owner, context);
  }

  bool EditCurrentAppearance(HWND owner, void* context) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !primary_close_queued_ && !regular_close_queued_ &&
           !unload_dialog_ && settings_.EditCurrentAppearance();
  }

  bool RefreshPinnedGeneralSettings(HWND owner, void* context) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !primary_close_queued_ && !regular_close_queued_ &&
           settings_.RefreshPinnedGeneral(owner, context);
  }

  bool ClosePinnedGeneralSettings(HWND owner, void* context) {
    if (!pinned_settings_open_ || !OwnsPinnedTabFocus(context, owner) ||
        primary_close_queued_ || regular_close_queued_ || unload_dialog_ ||
        !settings_.open())
      return false;
    settings_.Close();
    return !settings_.open();
  }

  bool HidePinnedSearchManagement(HWND owner, void* context) {
    return pinned_settings_open_ && OwnsPinnedTabFocus(context, owner) &&
           !primary_close_queued_ && !regular_close_queued_ &&
           !unload_dialog_ && settings_.HideForSearchManagement(owner, context);
  }

  void UpdateSettings(SettingsValues values) { settings_.Update(values); }

  void BindWebsiteProfiles(WebsiteProfileSettingsCallbacks callbacks) {
    settings_.BindWebsiteProfiles(callbacks);
  }

  bool OwnsPinnedLibrary(HWND owner, void* context) const {
    return OwnsPinnedTabFocus(context, owner) && primary_ready_ &&
           !primary_close_queued_ && view_ && island_ && site_ &&
           !callbacks_.workspace_action &&
           (!IsRegularSecondary() ||
            (regular_callbacks_armed_ && !regular_close_queued_));
  }

  bool BindFolios(HWND owner,
                  void* context,
                  HMODULE module,
                  FolioOwner resolve) {
    return OwnsPinnedLibrary(owner, context) &&
           view_->BindFolios(owner, context, module, resolve);
  }

  bool BindFolioLinks(FolioLinkActions actions) {
    return view_ && view_->BindFolioLinks(actions);
  }
  void FinishFolioLink(uint64_t id, const uint8_t* bytes, size_t length) {
    if (view_)
      view_->folio_tabs().FinishLink(id, bytes, length);
  }

  bool BindFolioTabs(FolioTabsChanged changed) {
    return view_ && view_->BindFolioTabs(changed);
  }

  bool UpdateFolioTabs(const FolioTabDisplay* rows, size_t count) {
    if (!view_)
      return false;
    const bool ok = view_->UpdateFolioTabs(rows, count);
    if (!ApplyPageRegions(presented_pages_.data(), presented_pages_.size())) {
      view_->folio_tabs().Hide();
      return false;
    }
    return ok;
  }

  bool RunFolioTab(FolioTabAction action, const char* id) {
    return view_ && id && view_->folio_tabs().Action(action, id, nullptr, true);
  }

  bool FlushFolios() { return !view_ || view_->FlushFolios(); }
  void ActivateFolios(bool active) {
    if (view_)
      view_->ActivateFolios(active);
  }
  bool CanPresentFolios() const { return view_ && view_->CanPresentFolios(); }

  bool BindPinnedLibrary(HWND owner,
                         void* context,
                         ArchiveActionCallback archive,
                         DownloadLibraryCallback downloads,
                         LibrarySectionCallback section,
                         PinnedLibraryActivation activation) {
    if (!OwnsPinnedLibrary(owner, context) || !archive || !downloads ||
        !section || !activation)
      return false;
    view_->BindPinnedArchive(context, archive);
    view_->BindDownloadLibrary(context, downloads);
    view_->BindLibraryRail(context, section);
    pinned_library_activation_ = activation;
    return true;
  }

  bool BindClearArchive(HWND owner,
                        void* context,
                        ClearArchiveMenuCallback clear) {
    if (!OwnsPinnedLibrary(owner, context) || !clear)
      return false;
    view_->BindClearArchive(context, clear);
    return true;
  }

  bool CanPresentPinnedLibrary(HWND owner, void* context) const {
    return OwnsPinnedLibrary(owner, context) &&
           GetForegroundWindow() == owner && IsWindowVisible(owner) &&
           IsWindowEnabled(owner) && !IsIconic(owner) && !settings_.open();
  }

  void BindArchive(void* context, ArchiveActionCallback action) {
    if (view_)
      view_->BindArchive(context, action);
  }

  void BindDownloadLibrary(void* context, DownloadLibraryCallback action) {
    if (view_)
      view_->BindDownloadLibrary(context, action);
  }

  bool BindMediaLibrary(HWND owner,
                        void* context,
                        MediaLibraryCallback action) {
    if (!OwnsPinnedLibrary(owner, context))
      return false;
    view_->BindMediaLibrary(context, action);
    pinned_media_library_bound_ = action != nullptr;
    return true;
  }

  bool MediaLibraryBound() const { return pinned_media_library_bound_; }
  bool BindSpacesManager(HWND owner, void* context, SpacesManagerCallback action,
                         SpacesManagerCommitStyle save) {
    if (!OwnsPinnedLibrary(owner, context))
      return false;
    view_->BindSpacesManager(context, action, save);
    return true;
  }
  bool SpacesManagerBound() const { return view_ && view_->SpacesManagerBound(); }
  bool BindSidebarSelection(void* context, SidebarSelectionCallback callback) {
    return view_ && view_->BindSidebarSelection(context, callback);
  }
  bool CloseSidebarSelection() {
    return view_ && view_->CloseSidebarSelection();
  }
  bool CanInvokeSpacesManager(uint64_t request) const {
    return view_ && view_->CanInvokeSpacesManager(request);
  }
  bool UpdateSpacesManager(const SpacesManagerColumn* columns, size_t count,
                           const SpacesManagerProfile* profiles, size_t profile_count,
                           const SpacesManagerProtectionState& protection,
                           const SpacesManagerResult& result, const wchar_t* status) {
    return view_ && view_->UpdateSpacesManager(columns, count, profiles,
        profile_count, protection, result, status);
  }

  bool BindMediaPanel(HWND owner, void* context, MediaPanelCallback action) {
    if (!OwnsPinnedLibrary(owner, context))
      return false;
    view_->BindMediaPanel(context, action);
    return true;
  }
  bool MediaPanelBound() const { return view_ && view_->MediaPanelBound(); }
  void UpdateMediaPanel(const MediaPanelRow* rows,
                        size_t count,
                        bool loading,
                        bool paused,
                        bool has_clipboard_entries,
                        bool private_window,
                        const wchar_t* notice) {
    view_->UpdateMediaPanel(rows, count, loading, paused, has_clipboard_entries,
                            private_window, notice);
  }
  bool PreviewMediaPanel(uint64_t token,
                         MediaPreviewState state,
                         const wchar_t* name,
                         const wchar_t* detail,
                         const wchar_t* mime,
                         IStream* stream,
                         bool thumbnail,
                         bool immediate) {
    return view_->PreviewMediaPanel(token, state, name, detail, mime, stream,
                                    thumbnail, immediate);
  }

  void UpdateMediaLibrary(LibrarySection section,
                          const MediaLibraryRow* rows,
                          size_t count,
                          const MediaLibraryProfile* profiles,
                          size_t profile_count,
                          const wchar_t* kind,
                          int32_t state,
                          const wchar_t* message,
                          bool more) {
    view_->UpdateMediaLibrary(section, rows, count, profiles, profile_count,
                              kind, state, message, more);
  }

  void PreviewMediaLibrary(uint64_t token,
                           MediaPreviewState state,
                           const wchar_t* name,
                           const wchar_t* detail,
                           const wchar_t* mime,
                           IStream* stream,
                           bool thumbnail) {
    view_->PreviewMediaLibrary(token, state, name, detail, mime, stream,
                               thumbnail);
  }

  bool BindSpaceProfiles(HWND owner,
                         void* context,
                         QueryPinnedSpaceProfiles query,
                         AssignPinnedSpaceProfile assign,
                         CreateAssignedPinnedProfile create) {
    if (!OwnsPinnedTabFocus(context, owner) || !primary_ready_ ||
        primary_close_queued_ || regular_close_queued_ || !view_ ||
        ((query || assign || create) && !(query && assign && create)))
      return false;
    view_->BindSpaceProfiles(context, query, assign, create);
    return true;
  }

  void SetDownloadLibraryAvailable(bool available) {
    if (view_)
      view_->SetDownloadLibraryAvailable(available);
  }

  void BindLibraryRail(void* context, LibrarySectionCallback action) {
    if (view_)
      view_->BindLibraryRail(context, action);
  }

  bool UpdateBackgroundDownloadsQuery(HWND owner,
                                      void* context,
                                      const wchar_t* query) {
    return OwnsPinnedLibrary(owner, context) && IsWindowVisible(owner) &&
           IsWindowEnabled(owner) && !IsIconic(owner) && !settings_.open() &&
           GetForegroundWindow() != owner && view_->UpdateDownloadsQuery(query);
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
  bool OpenLibrarySection(LibrarySection section) {
    return Windowed() && hwnd_ && view_ && !settings_.open() &&
           view_->OpenLibrarySection(section);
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
                     bool restoring,
                     const SidebarFaviconDisplay* icons = nullptr,
                     const double* closed = nullptr) {
    if (view_)
      view_->UpdateArchive(rows, count, message, restoring, icons, closed);
  }

  void ShowWorkspaceStatus(const wchar_t* message) {
    view_->ShowWorkspaceStatus(message);
  }

  bool ShowFind(bool focus) { return view_->ShowFind(focus); }
  void HideFind() { view_->HideFind(); }
  void UpdateFind(int total, int active) { view_->UpdateFind(total, active); }
  uint64_t Recent(const RecentDownloads& update) {
    return view_ && primary_ready_ && !primary_close_queued_ &&
                   !regular_close_queued_
               ? view_->Recent(update)
               : 0;
  }

  void DownloadStarted(POINT origin) {
    if (view_ && primary_ready_ && !primary_close_queued_ &&
        !regular_close_queued_)
      view_->DownloadStarted(origin);
  }

  void UpdateDownloadOpenability(std::span<const uint64_t> tokens) {
    if (view_ && primary_ready_ && !primary_close_queued_ &&
        !regular_close_queued_)
      view_->UpdateDownloadOpenability(tokens);
  }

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

  bool PresentWebPrompt(HWND owner,
                        void* context,
                        uint64_t id,
                        const WebPromptDisplay* request,
                        WebPromptReply reply,
                        const std::shared_ptr<AvenWindow>& retained) {
    if (!id || !OwnsPinnedRegularRegistration(owner, context))
      return false;
    if (!request) {
      if (id != web_prompt_id_ || !unload_dialog_)
        return false;
      unload_dialog_.Hide();
      return true;
    }
    if (!reply || !primary_ready_ || primary_close_queued_ ||
        regular_close_queued_ || GetForegroundWindow() != owner ||
        !IsWindowVisible(owner) || !IsWindowEnabled(owner) || IsIconic(owner) ||
        !CanUsePageHistory(owner))
      return false;
    winui::WebPromptCard card(view_->Root().XamlRoot(), *request);
    unload_dialog_ = card.dialog;
    web_prompt_id_ = id;
    try {
      view_->SetUnloadPromptPresented(true);
      auto operation = card.dialog.ShowAsync();
      operation.Completed([retained, owner, context, id, reply,
                           input = card.input, password = card.password](
                              const auto& completed, const auto status) {
        if (retained->web_prompt_id_ != id)
          return;
        bool approved = false;
        hstring text, secret;
        try {
          approved = status == Windows::Foundation::AsyncStatus::Completed &&
                     completed.GetResults() == ContentDialogResult::Primary;
          if (approved && input)
            text = input.Text();
          if (approved && password)
            secret = password.Password();
          if (password)
            password.Password(L"");
          if (input)
            input.Text(L"");
        } catch (const hresult_error&) {
          approved = false;
        }
        retained->web_prompt_id_ = 0;
        retained->unload_dialog_ = nullptr;
        try {
          if (retained->view_)
            retained->view_->SetUnloadPromptPresented(false);
          approved = approved && retained->primary_ready_ &&
                     !retained->primary_close_queued_ &&
                     !retained->regular_close_queued_ &&
                     retained->OwnsPinnedRegularRegistration(owner, context) &&
                     retained->CanUsePageHistory(owner);
        } catch (const hresult_error&) {
          approved = false;
        }
        if (approved)
          reply(context, id, true, text.c_str(), text.size(), secret.c_str(),
                secret.size());
        else
          reply(context, id, false, L"", 0, L"", 0);
      });
      return true;
    } catch (const hresult_error&) {
      web_prompt_id_ = 0;
      unload_dialog_ = nullptr;
      if (view_)
        view_->SetUnloadPromptPresented(false);
      return false;
    }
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
    winui::AvenPrompt::Decorate(dialog, PromptKind::kDestructive);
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

  bool ConfirmQuit(bool restore_session,
                   bool can_close_tab,
                   void* context,
                   void (*resolved)(void*, QuitAction, bool),
                   const std::shared_ptr<AvenWindow>& retained) {
    if (!resolved || !view_ || !view_->Root().XamlRoot() || unload_dialog_ ||
        settings_.open() || !primary_lifetime_ || !primary_ready_ ||
        primary_close_queued_ || regular_close_queued_ ||
        !IsWindowVisible(hwnd_) || !IsWindowEnabled(hwnd_))
      return false;
    try {
      winui::QuitConfirmation prompt(view_->Root().XamlRoot(), restore_session,
                                     can_close_tab);
      unload_dialog_ = prompt.dialog;
      view_->SetUnloadPromptPresented(true);
      auto operation = prompt.dialog.ShowAsync();
      operation.Completed([retained, context, resolved, can_close_tab,
                           ask = prompt.ask](const auto& completed,
                                             const auto status) {
        QuitAction action = QuitAction::kCancel;
        bool ask_again = true;
        try {
          if (status == Windows::Foundation::AsyncStatus::Completed)
            action = winui::QuitConfirmation::Resolve(completed.GetResults(),
                                                      can_close_tab);
          ask_again = ask.IsChecked() && ask.IsChecked().Value();
        } catch (const hresult_error&) {
          action = QuitAction::kCancel;
        }
        const bool current = retained->primary_lifetime_ &&
                             retained->primary_ready_ &&
                             !retained->primary_close_queued_ &&
                             !retained->regular_close_queued_;
        retained->unload_dialog_ = nullptr;
        if (retained->view_)
          retained->view_->SetUnloadPromptPresented(false);
        resolved(context, current ? action : QuitAction::kCancel, ask_again);
      });
    } catch (const hresult_error&) {
      unload_dialog_ = nullptr;
      if (view_)
        view_->SetUnloadPromptPresented(false);
      resolved(context, QuitAction::kCancel, true);
    }
    return true;
  }

  void CancelUnload() {
    if (unload_dialog_ && !web_prompt_id_)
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

  bool BindPinnedGlance(HWND owner,
                        void* context,
                        void (*open)(void*),
                        bool enabled,
                        const wchar_t* shortcut) {
    if (!OwnsPinnedRegularRegistration(owner, context) || !view_ ||
        !primary_ready_ || primary_close_queued_ || regular_close_queued_ ||
        (IsRegularSecondary() && !full_regular_window_))
      return false;
    view_->BindPinnedGlance(
        open ? std::function<void()>([this, owner, context, open, enabled] {
          if (enabled && CanOpenPinnedRegular(owner, context, false))
            open(context);
        })
             : std::function<void()>{},
        [this, owner, context, enabled] {
          return enabled && CanOpenPinnedRegular(owner, context, false);
        },
        shortcut ? shortcut : L"");
    return true;
  }

  void BindPrivate(void* context, void (*open)(void*)) {
    if (Windowed() && view_)
      view_->BindPrivate(context, open);
  }

  bool BindPinnedPrivate(HWND owner, void* context, void (*open)(void*)) {
    if (!open || !view_ || !primary_ready_ || primary_close_queued_ ||
        (IsRegularSecondary() && !full_regular_window_) ||
        !OwnsPinnedTabFocus(context, owner)) {
      return false;
    }
    view_->BindPrivate(context, open);
    return true;
  }

  bool CanOpenPrivate() const {
    return Windowed() && view_ && view_->CanOpenPrivate() && !settings_.open();
  }
  void BindPageActions(void* context, PageActionCallback action) {
    if (Windowed() && view_)
      view_->BindPageActions(context, action);
  }

  bool BindPinnedPageActions(HWND owner,
                             void* context,
                             PageActionCallback action) {
    if (!context || !OwnsPinnedTabFocus(context, owner) ||
        (IsRegularSecondary() && !full_regular_window_) || !view_ ||
        callbacks_.workspace_action ||
        (action && (!primary_ready_ || primary_close_queued_))) {
      return false;
    }
    if (!action)
      pinned_page_actions_bound_ = false;
    view_->BindPinnedPageActions(action ? context : nullptr, action);
    view_->SetPageActionDevTools(false);
    view_->SetPageActionCertificate(false);
    view_->SetPasswordPrompt(nullptr, nullptr);
    view_->SetSitePermission(nullptr, nullptr);
    pinned_page_actions_bound_ = action != nullptr;
    return true;
  }

  bool OwnsPinnedPageActions(HWND owner, void* context) const {
    return pinned_page_actions_bound_ && OwnsPinnedTabFocus(context, owner) &&
           view_ && (!IsRegularSecondary() || full_regular_window_);
  }

  bool SetPinnedReaderContent(HWND owner,
                              void* context,
                              const ReaderDisplay& data,
                              const ReaderBlockDisplay* blocks) {
    return OwnsPinnedPageActions(owner, context) && primary_ready_ &&
           !primary_close_queued_ && view_->SetReader(data, blocks);
  }

  bool SetPinnedPdf(HWND owner,
                    void* context,
                    const PdfDisplay* display,
                    PdfCommand command) {
    if (!OwnsPinnedPageActions(owner, context) || !primary_ready_ ||
        primary_close_queued_)
      return false;
    view_->SetPdfToolbar(context, display, command);
    return true;
  }

  bool SetPinnedPageTools(HWND owner,
                          void* context,
                          const PageToolBinding* binding) {
    if (!OwnsPinnedPageActions(owner, context) || !primary_ready_ ||
        primary_close_queued_)
      return false;
    view_->SetPageTools(binding);
    return true;
  }

  bool SetPinnedPageActionDevTools(HWND owner, void* context, bool available) {
    if (!OwnsPinnedPageActions(owner, context) || !primary_ready_ ||
        primary_close_queued_) {
      return false;
    }
    view_->SetPageActionDevTools(available);
    return true;
  }

  bool SetPinnedPageActionCopy(HWND owner, void* context, bool available) {
    if (!OwnsPinnedPageActions(owner, context) || !primary_ready_ ||
        primary_close_queued_)
      return false;
    view_->SetPageActionCopy(available);
    return true;
  }

  bool SetPinnedPageActionCertificate(HWND owner,
                                      void* context,
                                      bool available) {
    if (!OwnsPinnedPageActions(owner, context) || !primary_ready_ ||
        primary_close_queued_)
      return false;
    view_->SetPageActionCertificate(available);
    return true;
  }

  bool SetPinnedSitePermission(HWND owner,
                               void* context,
                               const SitePermissionDisplay* request,
                               SitePermissionCallback action) {
    if (!OwnsPinnedPageActions(owner, context) || !primary_ready_ ||
        primary_close_queued_)
      return false;
    view_->SetSitePermission(request, action);
    return true;
  }

  bool SetPinnedPasswordPrompt(HWND owner,
                               void* context,
                               const PasswordPromptDisplay* request,
                               PasswordPromptCallback action) {
    if (!OwnsPinnedPageActions(owner, context) || !primary_ready_ ||
        primary_close_queued_)
      return false;
    view_->SetPasswordPrompt(request, action);
    return true;
  }

  bool OpenPinnedPageActions(HWND owner, void* context) {
    return OwnsPinnedPageActions(owner, context) &&
           GetAncestor(GetForegroundWindow(), GA_ROOT) == owner &&
           !primary_close_queued_ && owner == hwnd_ && !settings_.open() &&
           !unload_dialog_ && view_->CanUsePageHistory(true) &&
           view_->OpenPageActions();
  }

  bool CanActInPinnedPageActions(HWND owner, void* context) const {
    if (!OwnsPinnedPageActions(owner, context) || !view_->PageActionsOpen() ||
        !primary_ready_ || primary_close_queued_ || settings_.open() ||
        unload_dialog_ || !IsWindowEnabled(owner)) {
      return false;
    }
    const HWND foreground = GetAncestor(GetForegroundWindow(), GA_ROOT);
    if (foreground == owner)
      return true;
    wchar_t name[64]{};
    return PrimaryOwnsActivation(foreground) && IsWindowVisible(foreground) &&
           GetClassNameW(foreground, name, std::size(name)) &&
           std::wstring_view(name) ==
               L"Microsoft.UI.Content.PopupWindowSiteBridge";
  }

  void UpdatePageActions(const PageActionDisplay* display,
                         const PageConnectionDisplay* connection = nullptr,
                         const PageToolsDisplay* tools = nullptr) {
    if (view_)
      view_->UpdatePageActions(display, connection, tools);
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

  bool SetReloadEligibility(void* context, bool enabled) {
    if (!context || callbacks_.context != context || !view_ ||
        primary_close_queued_ || regular_close_queued_)
      return false;
    view_->SetReloadEligibility(enabled);
    return true;
  }

  bool CanUsePageHistory(HWND owner) const {
    return owner && owner == hwnd_ && view_ && !settings_.open() &&
           !unload_dialog_ && view_->CanUsePageHistory();
  }

  bool CanPresentRegularPages(HWND owner) const {
    // Settings owns focus, but the page remains painted in its browser window.
    return owner && owner == hwnd_ && primary_ready_ &&
           !primary_close_queued_ && !regular_close_queued_ && view_ &&
           island_ && !unload_dialog_ &&
           (IsWindowEnabled(owner) ||
            (pinned_quick_view_ &&
             OwnsPinnedQuickView(pinned_quick_view_->context,
                                 pinned_quick_view_->key))) &&
           !IsIconic(owner) &&
           (IsWindowVisible(owner) ||
            (full_regular_window_ && restore_regular_window_)) &&
           view_->CanPresentRegularPages();
  }

  bool EnableSpaceEditorAutosave(HWND owner) {
    return owner && owner == hwnd_ && IsPrimaryIsland() && view_ &&
           view_->EnableSpaceEditorAutosave();
  }

  bool BindPinnedCreateNew(
      HWND owner,
      void* context,
      QueryPinnedCreateNew query,
      CreatePinnedWorkspaceItem create,
      CreatePinnedWorkspaceItem2 create_with_icon = nullptr,
      FirstPinnedProfileIconLength first_icon_length = nullptr) {
    if (!context || !OwnsPinnedTabFocus(context, owner) || !view_ ||
        (query && IsRegularSecondary() &&
         !OwnsPinnedRegularChildFooter(context)) ||
        callbacks_.workspace_action ||
        (!!query != (create || create_with_icon)) ||
        (create && create_with_icon) ||
        (!!create_with_icon != !!first_icon_length) ||
        (query && (!primary_ready_ || primary_close_queued_))) {
      return false;
    }
    return view_->BindPinnedCreateMenu(
        context, query, create,
        [this, owner, context] {
          const bool owns = IsRegularSecondary()
                                ? OwnsPinnedRegularChildFooter(context) &&
                                      GetForegroundWindow() == owner &&
                                      IsWindowEnabled(owner)
                                : OwnsForegroundPinnedPrimary(owner, context);
          return owns && IsWindowVisible(owner) && !settings_.open() &&
                 !unload_dialog_;
        },
        [this, owner] { return OwnsIslandFocus(owner); }, create_with_icon,
        first_icon_length);
  }

  bool BindPinnedSpaceEditor(HWND owner,
                             void* context,
                             CanEditPinnedSpace can_edit) {
    if (!OwnsPinnedTabFocus(context, owner) || !view_ ||
        (IsRegularSecondary() && !full_regular_window_) ||
        callbacks_.workspace_action || !callbacks_.edit_space_style ||
        (can_edit &&
         (!primary_ready_ || primary_close_queued_ || regular_close_queued_))) {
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
    pinned_space_editor_can_edit_ = can_edit;
    pinned_space_editor_binding_ =
        can_edit ? std::make_shared<int>(0) : nullptr;
    if (can_edit) {
      const auto lifetime = std::weak_ptr<int>(pinned_space_editor_binding_);
      view_->BindPinnedSpaceEditor(
          context, can_edit, [this, owner, context, lifetime] {
            return !lifetime.expired() &&
                   OwnsPinnedRegularRegistration(owner, context) &&
                   primary_ready_ && !primary_close_queued_ &&
                   !regular_close_queued_ && IsWindowEnabled(owner) &&
                   PrimaryOwnsActivation(GetForegroundWindow());
          });
    } else {
      view_->BindPinnedSpaceEditor(context, nullptr, {});
    }
    return true;
  }

  bool PublishPinnedRegularSpaceStyle(HWND owner,
                                      void* context,
                                      const SpaceStyleDisplay& style) {
    const auto can_edit = pinned_space_editor_can_edit_;
    const auto binding = std::weak_ptr<int>(pinned_space_editor_binding_);
    const auto current = [this, owner, context, can_edit, binding] {
      return !binding.expired() && full_regular_window_ &&
             OwnsPinnedRegularRegistration(owner, context) && primary_ready_ &&
             !primary_close_queued_ && !regular_close_queued_ && view_ &&
             pinned_space_editor_can_edit_ == can_edit;
    };
    if (!can_edit || !current() || !style.id || !*style.id || !style.name ||
        !style.symbol || !IsChildBackdropStyle(style) ||
        !can_edit(context, owner, style.id) || !current()) {
      return false;
    }
    UpdateSpaceStyle(style);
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

  bool FolderRegistered(HWND owner, void* context) const {
    return OwnsPinnedRegularRegistration(owner, context) && primary_lifetime_ &&
           primary_ready_ && !primary_close_queued_ && !regular_close_queued_ &&
           view_ && island_ && site_ && !callbacks_.workspace_action &&
           (!IsRegularSecondary() || full_regular_window_) &&
           IsWindowVisible(owner) && IsWindowEnabled(owner) &&
           !IsIconic(owner) && !settings_.open() && !unload_dialog_;
  }
  bool BindFolder(HWND owner, const PinnedFolderCallbacks& callbacks) {
    if (!OwnsPinnedRegularRegistration(owner, callbacks.context) || !view_ ||
        (callbacks.query &&
         (!primary_lifetime_ || !primary_ready_ || primary_close_queued_ ||
          regular_close_queued_ || !island_ || !site_ ||
          callbacks_.workspace_action ||
          (IsRegularSecondary() && !full_regular_window_))))
      return false;
    return view_->BindFolder(owner, callbacks);
  }
  bool BindFolderDrop(HWND owner,
                      void* context,
                      PreparePinnedFolderDrop prepare) {
    return OwnsPinnedRegularRegistration(owner, context) && view_ &&
           view_->BindFolderDrop(owner, context, prepare);
  }
  bool FolderCanPresent(HWND owner,
                        void* context,
                        const char* id,
                        uint64_t ticket,
                        uint64_t session) const {
    return FolderRegistered(owner, context) &&
           view_->FolderCanPresent(id, ticket, session);
  }
  bool FolderCanInvoke(HWND owner, void* context, uint64_t session) const {
    return FolderRegistered(owner, context) && view_->FolderCanInvoke(session);
  }
  bool FolderRetire(HWND owner, void* context, uint64_t token) {
    return OwnsPinnedRegularRegistration(owner, context) && view_ &&
           view_->FolderRetire(token);
  }
  bool FolderRefresh(HWND owner,
                     void* context,
                     uint64_t old,
                     uint64_t replacement,
                     std::span<const PinnedFolderRow> rows) {
    return FolderRegistered(owner, context) &&
           view_->FolderRefresh(old, replacement, rows);
  }

  bool CanInvokePinnedReturn(HWND owner, void* context) const {
    return OwnsPinnedRegularRegistration(owner, context) && primary_lifetime_ &&
           primary_ready_ && !primary_close_queued_ && !regular_close_queued_ &&
           view_ && island_ && site_ && !callbacks_.workspace_action &&
           (!IsRegularSecondary() || full_regular_window_) &&
           IsWindowVisible(owner) && IsWindowEnabled(owner) &&
           !IsIconic(owner) && GetForegroundWindow() == owner &&
           !settings_.open() && !unload_dialog_ &&
           view_->CanInvokePinnedReturn(owner);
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

  bool BindLegacyRegularChild(void* context, void (*open)(void*)) {
    if (pinned_browser_owner_ || IsRegularSecondary() || !Windowed() || !view_)
      return false;
    view_->BindRegularChild(context, open);
    return true;
  }

  void BindRegularChild(void* context, void (*open)(void*)) {
    if (Windowed() && view_ && (!IsRegularSecondary() || full_regular_window_))
      view_->BindRegularChild(context, open);
  }

  void BindShowTabInWindow(void* context, CanShowTabInWindow can_show) {
    if (Windowed() && view_) {
      view_->BindShowTabInWindow([context, can_show](const char* id) {
        return can_show(context, id);
      });
    }
  }

  static std::optional<RECT> NewRegularWindowFrame(HWND parent) {
    RECT source{};
    MONITORINFO display{sizeof(MONITORINFO)};
    if (!GetWindowRect(parent, &source) ||
        !GetMonitorInfoW(MonitorFromWindow(parent, MONITOR_DEFAULTTONEAREST),
                         &display))
      return std::nullopt;
    const auto& work = display.rcWork;
    const int offset = MulDiv(22, GetDpiForWindow(parent), 96);
    const int64_t left = static_cast<int64_t>(source.left) + offset;
    const int64_t top = static_cast<int64_t>(source.top) + offset;
    const int64_t right = static_cast<int64_t>(source.right) + offset;
    const int64_t bottom = static_cast<int64_t>(source.bottom) + offset;
    if (right <= left || bottom <= top || left < work.left || top < work.top ||
        right > work.right || bottom > work.bottom)
      return std::nullopt;
    return RECT{static_cast<LONG>(left), static_cast<LONG>(top),
                static_cast<LONG>(right), static_cast<LONG>(bottom)};
  }

  void ConfigureRegularChild(HWND parent, bool right, bool sidebar_visible) {
    regular_child_parent_ = parent;
    if (native_)
      native_.Title(L"Aven — New Window");
    if (const auto frame = NewRegularWindowFrame(parent)) {
      const auto app_window =
          native_ ? native_.AppWindow() : primary_app_window_;
      if (app_window) {
        app_window.MoveAndResize({frame->left, frame->top,
                                  frame->right - frame->left,
                                  frame->bottom - frame->top});
      } else {
        SetWindowPos(hwnd_, nullptr, frame->left, frame->top,
                     frame->right - frame->left, frame->bottom - frame->top,
                     SWP_NOACTIVATE | SWP_NOZORDER);
      }
    }
    view_->ConfigureRegularChild(right, sidebar_visible);
    Resize();
  }

  bool UpdatePinnedRegularChildFooter(void* context,
                                      const SidebarRowDisplay* rows,
                                      size_t count,
                                      SelectSpaceFromPicker select) {
    if (!OwnsPinnedRegularChildFooter(context) || !select || (count && !rows))
      return false;
    if (full_regular_window_)
      view_->UpdateSpacePicker(rows, count, context, select);
    else
      view_->UpdatePinnedRegularChildFooter(std::span(rows, count), context,
                                            select);
    return true;
  }

  bool EnablePinnedRegularChildFooter2(void* context) {
    return OwnsPinnedRegularChildFooter(context) &&
           callbacks_.download_action &&
           (full_regular_window_ || view_->EnablePinnedRegularChildFooter2());
  }

  bool UpdatePinnedRegularChildDownloads(void* context,
                                         const DownloadDisplay* rows,
                                         size_t count,
                                         size_t active,
                                         double progress) {
    if (!OwnsPinnedRegularChildFooter(context) || !callbacks_.download_action ||
        (count && !rows)) {
      return false;
    }
    if (full_regular_window_) {
      view_->UpdateDownloads(rows, count, active, progress);
      return true;
    }
    return view_->UpdatePinnedRegularChildDownloads(rows, count, active,
                                                    progress);
  }

  void ClosePinnedRegularChildDownloads(void* context) {
    if (OwnsPinnedRegularChildFooter(context))
      view_->ClosePinnedRegularChildDownloads();
  }

  void FocusPinnedRegularChildFooterEmptyPage(void* context) {
    if (OwnsPinnedRegularChildFooter(context) && CanFocusPinnedChild(hwnd_))
      view_->FocusPinnedRegularChildEmptyPage();
  }

  void SetRegularChildCommand(bool open, const wchar_t* address) {
    if (open && detached_provisional_)
      return;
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
           view_->RefreshPinnedChildCommand(full_regular_window_);
  }

  bool SetPinnedChildBackdrop(void* context, const SpaceStyleDisplay& style) {
    if (!context || !OwnsPinnedTabFocus(context, hwnd_) ||
        !IsRegularSecondary() || !regular_callbacks_armed_ ||
        !primary_ready_ || regular_close_queued_ || primary_close_queued_ ||
        !view_ || !island_ || !IsChildBackdropStyle(style)) {
      return false;
    }
    if (view_->SetSpaceBackdrop(style))
      ApplyTheme();
    return true;
  }

  bool ActivateExternalRegular(void* context) {
    if (!external_regular_window_ || !full_regular_window_ ||
        regular_child_parent_ ||
        !OwnsPinnedRegularRegistration(hwnd_, context) ||
        !regular_callbacks_armed_ || regular_close_queued_ ||
        primary_close_queued_ || !primary_ready_ || !hwnd_ ||
        !IsWindowEnabled(hwnd_) || GetCapture())
      return false;
    ShowWindow(hwnd_, IsIconic(hwnd_) ? SW_RESTORE : SW_SHOW);
    return SetForegroundWindow(hwnd_) || GetForegroundWindow() == hwnd_;
  }

  void ActivateRegularChild(const AvenWindow* primary) {
    if (pinned_browser_owner_) {
      const HWND owner = hwnd_;
      const auto opener = regular_opener_.lock();
      const HWND parent = full_regular_window_ && primary
                              ? primary->hwnd_
                              : regular_child_parent_;
      const HWND source = full_regular_window_ && opener &&
                                  opener->primary_ready_ &&
                                  !opener->regular_close_queued_ &&
                                  !opener->primary_close_queued_
                              ? opener->hwnd_
                              : parent;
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
          ((foreground != parent && foreground != source) ||
           !IsWindowEnabled(foreground))) {
        return;
      }
      if (IsIconic(owner))
        ShowWindow(owner, SW_RESTORE);
      else if (!IsWindowVisible(owner))
        ShowWindow(owner, SW_SHOWNOACTIVATE);
      if (child_ready() && IsWindowVisible(owner) && !IsIconic(owner) &&
          GetForegroundWindow() == foreground &&
          (foreground == parent || foreground == source) &&
          IsWindowEnabled(foreground)) {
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
    winui::Onboarding::RetireReplay(callbacks_.context);
    if (!Windowed() || !hwnd_)
      return false;
    if (regular_close_queued_)
      return true;
    const auto queue =
        Microsoft::UI::Dispatching::DispatcherQueue::GetForCurrentThread();
    regular_close_queued_ = queue && queue.TryEnqueue([owner] {
      if (const auto window = owner.lock(); window && window->hwnd_) {
        const auto foreground = GetForegroundWindow();
        const auto opener = window->regular_opener_.lock();
        const auto parent = window->full_regular_window_
                                ? (opener ? opener->hwnd_ : nullptr)
                                : window->regular_child_parent_;
        if (parent &&
            (!window->full_regular_window_ ||
             (opener->primary_ready_ && !opener->primary_close_queued_ &&
              !opener->regular_close_queued_)) &&
            foreground &&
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
    if (hwnd_)
      winui::Onboarding::RetireReplay(callbacks_.context);
    if (view_)
      view_->BindSidebarDragOverlay({}, {});
    sidebar_drag_ghost_.reset();
    if (pinned_recent_.generation)
      ClosePinnedRecentTabs(pinned_recent_context_, pinned_recent_);
    RetirePinnedQuickView();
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
      if (IsRegularSecondary()) {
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
      backdrop_.Close();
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
  bool OwnsPinnedRegularChildFooter(void* context) const {
    return context && OwnsPinnedTabFocus(context, hwnd_) &&
           IsRegularSecondary() && regular_callbacks_armed_ &&
           !regular_close_queued_ && !primary_close_queued_ && primary_ready_ &&
           view_ && island_ && site_;
  }

  bool CanFocusPinnedChild(HWND owner) const {
    return GetForegroundWindow() == owner && CanUsePinnedChildCommand(owner);
  }

  bool CanUsePinnedChildCommand(HWND owner) const {
    return IsRegularSecondary() && regular_callbacks_armed_ &&
           !regular_close_queued_ && !primary_close_queued_ && primary_ready_ &&
           view_ && island_ && site_ && hwnd_ == owner &&
           IsWindowVisible(owner) && IsWindowEnabled(owner) &&
           !settings_.open() &&
           view_->CanOpenPinnedChildCommand(full_regular_window_);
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

  bool OwnsIslandFocus(HWND owner) const {
    if (!island_ || !site_)
      return false;
    const HWND site = Microsoft::UI::GetWindowFromWindowId(site_.WindowId());
    return site && GetParent(site) == owner && IsIslandTabFocused(site);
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
    if (sidebar_drag_ghost_)
      sidebar_drag_ghost_->Close();
    pinned_focus_viewport_ = nullptr;
    pinned_focus_site_ = nullptr;
    pinned_take_focus_.revoke();
  }

  bool RememberPrimaryFrame() {
    if ((view_ && view_->website) || detached_provisional_ ||
        !placement_moved_ || !primary_ready_ || !IsWindowVisible(hwnd_) ||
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
        if (window->view_->website)
          return window->view_->website.Exit();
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
      // Full secondary windows share the primary title controls. Preserve
      // their ordinary page or selected split-pane focus path.
      if (action == Action::kDismiss && index == kRegularSidebarFocusArgument &&
          host.IsRegularSecondary())
        index = 0;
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
      RECT client{};
      if (!GetClientRect(host.hwnd_, &client) || client.right <= 0 ||
          client.bottom <= 0 || width <= 0 || height <= 0) {
        host.callbacks_.layout(host.callbacks_.context, 0, 0, 0, 0, false);
        return;
      }
      if (host.view_ && host.view_->website) {
        host.callbacks_.layout(host.callbacks_.context, 0, 0, client.right,
                               client.bottom, visible);
        return;
      }
      const double scale = host.Scale();
      const auto pixels = [scale](int value) {
        return std::round(value * scale);
      };
      const auto clip = [](double value, LONG limit) {
        return static_cast<int>(
            std::clamp(value, 0.0, static_cast<double>(limit)));
      };
      // The integer-DIP callback can round beyond an odd native client edge.
      const double x_pixels = pixels(x), y_pixels = pixels(y);
      const int left = clip(x_pixels, client.right);
      const int top = clip(y_pixels, client.bottom);
      const int right = clip(x_pixels + pixels(width), client.right);
      const int bottom = clip(y_pixels + pixels(height), client.bottom);
      if (right <= left || bottom <= top) {
        host.callbacks_.layout(host.callbacks_.context, 0, 0, 0, 0, false);
        return;
      }
      host.callbacks_.layout(host.callbacks_.context, left, top, right - left,
                             bottom - top, visible);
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
        if (!host.IsRegularSecondary() ||
            (host.OwnsPinnedRegularChildFooter(host.callbacks_.context) &&
             !host.settings_.open() &&
             (host.full_regular_window_
                  ? host.CanUsePageHistory(host.hwnd_)
                  : host.view_->CanActOnPinnedRegularChildDownloads()))) {
          host.callbacks_.download_action(host.callbacks_.context, action, id);
        }
      };
    }
    view_ = std::make_unique<winui::AvenView>(
        view_callbacks_, native ? hwnd_ : nullptr,
        pinned_browser_owner_ && callbacks_.clip_page,
        pinned_browser_owner_ && IsPrimaryIsland() &&
            (!IsRegularSecondary() || full_regular_window_),
        pinned_browser_owner_ && IsPrimaryIsland() && IsRegularSecondary() &&
            !full_regular_window_);
    view_->BindFormPopupOwner(OwnsLocalFormPopup);
    if (detached_window_) {
      view_->ConfigureDetachedWindow(regular_right_, regular_sidebar_visible_);
    } else if (full_regular_window_) {
      view_->ConfigureRegularWindow(regular_right_, regular_sidebar_visible_);
    }
    if (pinned_browser_owner_ && primary_lifetime_ &&
        (!IsRegularSecondary() || full_regular_window_)) {
      const auto lifetime = std::weak_ptr<int>(primary_lifetime_);
      view_->BindSidebarDragOverlay(
          [this, lifetime](
              const FrameworkElement& origin, const FrameworkElement& ghost,
              Windows::Foundation::Point offset, const FrameworkElement& cues,
              const std::optional<Windows::Foundation::Rect>& cue_bounds,
              const Button& source, uint32_t pointer, uint64_t serial) {
            TracePinnedSidebar(300, 0, 0, 0, false);
            if (lifetime.expired())
              return false;
            if (!primary_ready_ || primary_close_queued_ ||
                regular_close_queued_ || !view_ || !pinned_focus_site_ ||
                !pinned_focus_viewport_ || settings_.open() || unload_dialog_ ||
                !IsWindowVisible(pinned_focus_viewport_) ||
                !IsWindowEnabled(hwnd_)) {
              if (sidebar_drag_ghost_)
                sidebar_drag_ghost_->Close();
              return false;
            }
            TracePinnedSidebar(301, 0, 0, 0, false);
            if (!sidebar_drag_ghost_)
              sidebar_drag_ghost_ = std::make_unique<SidebarDragGhost>(hwnd_);
            TracePinnedSidebar(302, 0, 0, 0, false);
            const bool shown = sidebar_drag_ghost_->Present(
                origin, view_->Root(), ghost, offset, cues, cue_bounds,
                pinned_focus_site_, source, pointer, serial,
                view_->TabWindowDragOutside());
            TracePinnedSidebar(303, 0, 0, 0, false);
            return shown;
          },
          [this, lifetime] {
            if (!lifetime.expired() && sidebar_drag_ghost_)
              sidebar_drag_ghost_->Close();
          });
    }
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
    if (view_ && view_->website && hwnd_ && IsIconic(hwnd_))
      return view_->website.Exit();
    // Minimized windows keep their last usable island and renderer geometry.
    // A zero-size pass would also detach the pane starting automatic PiP.
    if (!view_ || !hwnd_ || IsIconic(hwnd_))
      return;
    RECT rect{};
    if (!GetClientRect(hwnd_, &rect) || rect.right <= 0 || rect.bottom <= 0)
      return;
    if (site_) {
      site_.MoveAndResize({0, 0, rect.right, rect.bottom});
      site_.MoveInZOrderAtBottom();
    }
    backdrop_.Resize();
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

  void InitializeTitleBarRegions() {
    if (!primary_lifetime_ || !primary_ready_ || !custom_title_bar_ ||
        !title_input_ || !hwnd_ || !view_ || primary_close_queued_ ||
        regular_close_queued_)
      return;
    const auto lifetime = std::weak_ptr<int>(primary_lifetime_);
    const auto owner = hwnd_;
    const auto root = view_->Root();
    if (!root.IsLoaded()) {
      title_loaded_ = root.Loaded(
          auto_revoke, [this, lifetime, owner](auto&& sender, auto&&) {
            if (lifetime.expired() || hwnd_ != owner || !view_ ||
                sender != view_->Root())
              return;
            title_loaded_.revoke();
            InitializeTitleBarRegions();
          });
      return;
    }
    try {
      root.UpdateLayout();
      if (lifetime.expired() || hwnd_ != owner || !primary_ready_ ||
          !custom_title_bar_ || !title_input_ || !view_ ||
          view_->Root() != root || primary_close_queued_ ||
          regular_close_queued_)
        return;
      // Initial layout can precede custom caption setup; publish it explicitly.
      title_caption_ = {};
      title_regions_.clear();
      UpdateTitleBarRegions();
    } catch (const hresult_error&) {
      if (lifetime.expired() || hwnd_ != owner || !primary_ready_ ||
          !custom_title_bar_ || !title_input_ || !view_ ||
          view_->Root() != root || primary_close_queued_ ||
          regular_close_queued_)
        return;
      UseSystemTitleBar();
      Resize();
    }
  }

  void UpdateTitleBarRegions() {
    if (!custom_title_bar_ || !title_input_ || !hwnd_ || !view_ ||
        !view_->Root().XamlRoot())
      return;
    using namespace Microsoft::UI::Input;
    try {
      if (view_->website.ClearTitle(title_input_, title_caption_,
                                    title_regions_))
        return;
      RECT client{};
      if (!GetClientRect(hwnd_, &client))
        return;
      const auto title = Caption();
      const double scale = Scale();
      const int left = title.LeftInset();
      const int right =
          std::max(left, static_cast<int>(client.right) - title.RightInset());
      const int height = std::clamp(
          std::max(title.Height(),
                   static_cast<int>(std::ceil(winui::kCaptionHeight * scale))),
          0, static_cast<int>(client.bottom));
      const Windows::Graphics::RectInt32 caption{left, 0, right - left, height};
      std::vector<Windows::Graphics::RectInt32> next;
      for (const auto& control : view_->TitleControls()) {
        if (control.Visibility() != Visibility::Visible ||
            control.ActualWidth() <= 0 || control.ActualHeight() <= 0)
          continue;
        const auto bounds =
            control.TransformToVisual(view_->Root())
                .TransformBounds({0, 0,
                                  static_cast<float>(control.ActualWidth()),
                                  static_cast<float>(control.ActualHeight())});
        const int x = std::clamp(static_cast<int>(std::floor(bounds.X * scale)),
                                 left, right);
        const int y = std::clamp(static_cast<int>(std::floor(bounds.Y * scale)),
                                 0, height);
        const int end = std::clamp(
            static_cast<int>(std::ceil((bounds.X + bounds.Width) * scale)),
            left, right);
        const int bottom = std::clamp(
            static_cast<int>(std::ceil((bounds.Y + bounds.Height) * scale)), 0,
            height);
        if (x < end && y < bottom)
          next.push_back({x, y, end - x, bottom - y});
      }
      if (caption == title_caption_ && next == title_regions_)
        return;
      title_caption_ = caption;
      title_regions_ = std::move(next);
      // Register the native drag band before exposing its WinUI controls.
      if (caption.Width && caption.Height)
        title_input_.SetRegionRects(NonClientRegionKind::Caption,
                                    {&caption, 1});
      else
        title_input_.ClearRegionRects(NonClientRegionKind::Caption);
      if (title_regions_.empty())
        title_input_.ClearRegionRects(NonClientRegionKind::Passthrough);
      else
        title_input_.SetRegionRects(NonClientRegionKind::Passthrough,
                                    title_regions_);
    } catch (const hresult_error&) {
      UseSystemTitleBar();
      Resize();
    }
  }

  void UseSystemTitleBar() {
    using Microsoft::UI::Input::NonClientRegionKind;
    custom_title_bar_ = false;
    title_loaded_.revoke();
    if (auto input = std::exchange(title_input_, nullptr)) {
      for (auto kind :
           {NonClientRegionKind::Passthrough, NonClientRegionKind::Caption}) {
        try {
          input.ClearRegionRects(kind);
        } catch (const hresult_error&) {
        }
      }
    }
    title_caption_ = {};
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
    if (winui::FolioImages::OwnsPicker(hwnd_, active))
      return true;
    const auto style = GetWindowLongPtrW(active, GWL_STYLE);
    return (style & WS_POPUP) && !(style & (WS_CAPTION | WS_THICKFRAME));
  }

  void StopWatchingLibraryPopup() {
    if (const auto popup = std::exchange(library_popup_, nullptr))
      RemoveWindowSubclass(popup, LibraryPopupActivation,
                           reinterpret_cast<UINT_PTR>(hwnd_));
  }

  static LRESULT CALLBACK LibraryPopupActivation(HWND popup,
                                                 UINT message,
                                                 WPARAM wparam,
                                                 LPARAM lparam,
                                                 UINT_PTR id,
                                                 DWORD_PTR context) {
    if ((message == WM_ACTIVATE && LOWORD(wparam) == WA_INACTIVE) ||
        message == WM_NCDESTROY) {
      RemoveWindowSubclass(popup, LibraryPopupActivation, id);
      try {
        const auto owner = FindPinnedRegularOwner(
            reinterpret_cast<HWND>(id), reinterpret_cast<void*>(context));
        if (owner && owner->library_popup_ == popup) {
          owner->library_popup_ = nullptr;
          const HWND next = message == WM_ACTIVATE
                                ? reinterpret_cast<HWND>(lparam)
                                : GetForegroundWindow();
          if (owner->primary_ready_ && next != owner->hwnd_)
            owner->HandlePrimaryDeactivation(next == popup ? nullptr : next);
        }
      } catch (const hresult_error& error) {
        OutputDebugStringW(error.message().c_str());
      }
    }
    return DefSubclassProc(popup, message, wparam, lparam);
  }

  void DeferPinnedLibraryActivation() {
    StopWatchingLibraryPopup();
    const auto queue =
        Microsoft::UI::Dispatching::DispatcherQueue::GetForCurrentThread();
    const auto lifetime = std::weak_ptr<int>(primary_lifetime_);
    if (queue) {
      queue.TryEnqueue([this, lifetime] {
        if (lifetime.lock() && primary_ready_ && view_)
          view_->RefreshClearAvailability();
        if (lifetime.lock() && primary_ready_ && pinned_library_activation_ &&
            GetForegroundWindow() == hwnd_ && IsWindowVisible(hwnd_) &&
            IsWindowEnabled(hwnd_))
          pinned_library_activation_(callbacks_.context, true);
      });
    }
  }

  void HandlePrimaryDeactivation(HWND next) {
    if (view_ && view_->website) {
      view_->website.Exit();
      return;
    }
    StopWatchingLibraryPopup();
    const bool owned =
        PrimaryOwnsActivation(next) || IsDownloadPrintDialog(hwnd_, next);
    // A popup can pass activation outside the owner chain without the host
    // receiving a second WM_ACTIVATE. Follow pending Library actions.
    // If it cannot be observed, cancel pending actions conservatively.
    const bool watch = owned && next != hwnd_ && pinned_library_activation_ &&
                       view_ && view_->WatchLibraryPopup();
    if (watch &&
        SetWindowSubclass(next, LibraryPopupActivation,
                          reinterpret_cast<UINT_PTR>(hwnd_),
                          reinterpret_cast<DWORD_PTR>(callbacks_.context))) {
      library_popup_ = next;
    }
    // WM_ACTIVATE identifies the next owner before the foreground query is
    // reliable. Revoke pending Library actions even on a quick round trip.
    const auto lifetime = std::weak_ptr<int>(primary_lifetime_);
    const bool notified =
        pinned_library_activation_ && (!owned || (watch && !library_popup_));
    if (notified) {
      pinned_library_activation_(callbacks_.context, false);
      if (lifetime.expired())
        return;
    }
    // A rapid return must not restore an in-flight sidebar reveal, even if
    // this window handed activation to its own Downloads popup.
    if (view_) {
      // Timers skip samples while an owned popup has the foreground. Drop
      // the deadline now even if activation returns before the next tick.
      view_->HoldSidebarReveal();
      view_->InterruptSelectedTabReveal();
    }
    if (lifetime.expired() || library_popup_)
      return;
    const auto queue =
        Microsoft::UI::Dispatching::DispatcherQueue::GetForCurrentThread();
    if (queue) {
      queue.TryEnqueue([this, lifetime, notified] {
        if (!lifetime.lock() || !primary_ready_ || !view_)
          return;
        if (PrimaryOwnsActivation(GetForegroundWindow()))
          return;
        try {
          view_->Deactivate(true);
          if (!notified && lifetime.lock() && primary_ready_ &&
              pinned_library_activation_ &&
              !PrimaryOwnsActivation(GetForegroundWindow()))
            pinned_library_activation_(callbacks_.context, false);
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
              MulDiv(winui::BrowserTitleBar::kMinimumWindowWidth, dpi, 96);
          limits->ptMinTrackSize.y =
              MulDiv(desktop::appearance::kMinimumWindowHeight, dpi, 96);
          break;
        }
        case WM_SETTINGCHANGE:
        case WM_THEMECHANGED:
          self->ApplyTheme();
          break;
        case WM_DPICHANGED:
          if (self->sidebar_drag_ghost_) {
            TracePinnedSidebar(350, 1, 0, 0, false);
            self->sidebar_drag_ghost_->Close();
          }
          self->Resize();
          break;
        case WM_ACTIVATE:
          if (LOWORD(wparam) == WA_INACTIVE && self->sidebar_drag_ghost_) {
            TracePinnedSidebar(350, 2, 0, 0, false);
            self->sidebar_drag_ghost_->Close();
          }
          break;
        case WM_WINDOWPOSCHANGED:
          if (self->sidebar_drag_ghost_ &&
              !self->sidebar_drag_ghost_->OwnerGeometryCurrent()) {
            TracePinnedSidebar(350, 3, 0, 0, false);
            self->sidebar_drag_ghost_->Close();
          }
          if (self->view_)
            self->view_->RepositionCommandScrim();
          RepositionApplicationQuitDialogs(hwnd);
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
          self->backdrop_.Open(hwnd, self->view_->TakeBackdrop());
          self->view_->InstallBackdrop(self->backdrop_.Source());
          self->Resize();
          self->site_.Show();
          return 0;
        case WM_SIZE:
          self->Resize();
          break;
        case WM_ENABLE:
          if (wparam && self->hwnd_ == hwnd && self->primary_lifetime_ &&
              self->primary_ready_ &&
              (!self->IsRegularSecondary() ||
               (self->full_regular_window_ &&
                self->OwnsPinnedRegularChildFooter(
                    self->callbacks_.context))) &&
              !self->primary_close_queued_ && !self->regular_close_queued_ &&
              self->view_ && self->island_ && self->site_ &&
              IsWindowEnabled(hwnd) && IsWindowVisible(hwnd) &&
              !IsIconic(hwnd)) {
            // Navigation can dismiss capture while Save disables the owner.
            // Re-evaluate the current page, never the parked preview.
            self->Resize();
          }
          break;
        case WM_WINDOWPOSCHANGED:
          if (self->view_)
            self->view_->HidePinnedSplit();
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
            self->HandlePrimaryDeactivation(reinterpret_cast<HWND>(lparam));
          else if (self->primary_ready_)
            self->DeferPinnedLibraryActivation();
          break;
        case WM_CLOSE: {
          if (!self->primary_ready_ || self->primary_close_queued_ ||
              (self->IsRegularSecondary() &&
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
          self->StopWatchingLibraryPopup();
          self->RetirePinnedQuickView();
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
          limits->ptMinTrackSize = {
              MulDiv(winui::BrowserTitleBar::kMinimumWindowWidth, dpi, 96),
              MulDiv(360, dpi, 96)};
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
  winui::FolioPageOrder folio_order_;
  std::vector<HWND> presented_pages_;
  std::unique_ptr<winui::AvenView> view_;
  std::unique_ptr<SidebarDragGhost> sidebar_drag_ghost_;
  void* pinned_split_context_ = nullptr;
  bool pinned_page_actions_bound_ = false;
  bool pinned_media_library_bound_ = false;
  CanEditPinnedSpace pinned_space_editor_can_edit_ = nullptr;
  std::shared_ptr<int> pinned_space_editor_binding_;
  winui::SettingsWindow settings_;
  ContentDialog unload_dialog_{nullptr};
  uint64_t web_prompt_id_ = 0;
  Windows::Graphics::RectInt32 title_caption_{};
  std::vector<Windows::Graphics::RectInt32> title_regions_;
  Microsoft::UI::Input::InputNonClientPointerSource title_input_{nullptr};
  bool custom_title_bar_ = false;
  event_token theme_changed_{}, layout_updated_{};
  FrameworkElement::Loaded_revoker title_loaded_;
  UINT_PTR sidebar_pointer_timer_ = 0;
  std::shared_ptr<int> primary_lifetime_;
  HRESULT primary_open_error_ = S_OK;
  bool primary_ready_ = false;
  bool pinned_browser_owner_ = false;
  void (*pinned_settings_open_)(void*) = nullptr;
  HMODULE pinned_input_module_ = nullptr;
  BOOL(WINAPI* pinned_pretranslate_)(const MSG*) = nullptr;
  DesktopWindowXamlSource::TakeFocusRequested_revoker pinned_take_focus_;
  winui::PassiveBackdrop backdrop_;
  HWND pinned_focus_site_ = nullptr;
  HWND pinned_focus_viewport_ = nullptr;
  bool entering_pinned_tab_focus_ = false;
  bool primary_close_queued_ = false;
  bool island_initialized_ = false;
  void* placement_context_ = nullptr;
  PrimaryPlacementApi::Moved placement_moved_ = nullptr;
  std::optional<RECT> primary_normal_frame_;
  HWND regular_child_parent_ = nullptr;
  std::weak_ptr<AvenWindow> regular_opener_;
  bool full_regular_window_ = false;
  bool detached_window_ = false, detached_provisional_ = false;
  void* window_drag_context_ = nullptr;
  void* split_resize_context_ = nullptr;
  HWND foreign_tab_source_ = nullptr;
  void* foreign_tab_context_ = nullptr;
  uint64_t foreign_tab_serial_ = 0;
  bool external_regular_window_ = false;
  bool restore_regular_window_ = false;
  const DWORD creation_thread_ = GetCurrentThreadId();
  bool regular_right_ = false;
  bool regular_sidebar_visible_ = true;
  bool regular_close_queued_ = false;
  bool regular_decision_queued_ = false;
  bool regular_closed_ = false;
  bool regular_callbacks_armed_ = false;
  PinnedLibraryActivation pinned_library_activation_ = nullptr;
  HWND library_popup_ = nullptr;
  std::optional<PinnedQuickViewPresentation> pinned_quick_view_;
  PinnedRecentTabsKey pinned_recent_{};
  uint64_t pinned_recent_generation_ = 0;
  void* pinned_recent_context_ = nullptr;
  PinnedRecentTabsActionCallback pinned_recent_action_ = nullptr;
};

std::shared_ptr<AvenWindow> window;
thread_local std::unordered_map<RegularWindowHandle,
                                std::shared_ptr<AvenWindow>>
    regular_windows;
std::atomic<RegularWindowHandle> next_regular_window{0};

std::shared_ptr<AvenWindow> FindRegularOwner(HWND owner);
bool HasPinnedGlances();

RegularWindowHandle NextRegularWindowHandle() {
  auto current = next_regular_window.load(std::memory_order_relaxed);
  while (current != std::numeric_limits<RegularWindowHandle>::max()) {
    if (next_regular_window.compare_exchange_weak(current, current + 1,
                                                  std::memory_order_relaxed))
      return current + 1;
  }
  return 0;
}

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
        const auto handle = NextRegularWindowHandle();
        if (!handle || !regular_windows.emplace(handle, instance).second)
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
          !regular_windows.empty() || HasPinnedGlances()) {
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
        window = std::make_shared<AvenWindow>(callbacks);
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
      window = std::make_shared<AvenWindow>(callbacks);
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
          window = std::make_shared<AvenWindow>(request->callbacks);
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
        const auto target = FindRegularOwner(owner);
        return target && target->PrimaryNormalFrame(owner, frame);
      } catch (const hresult_error& error) {
        OutputDebugStringW(error.message().c_str());
        return false;
      }
    },
};

std::shared_ptr<AvenWindow> FindRegularChild(RegularWindowHandle handle) {
  const auto child = handle ? FindRegularWindow(handle) : nullptr;
  return child && child->hwnd() && child->IsRegularSecondary() ? child
                                                               : nullptr;
}

std::shared_ptr<AvenWindow> FindRegularOwner(HWND owner) {
  if (!regular_window_application_active ||
      regular_window_application_quitting || !owner ||
      GetWindowThreadProcessId(owner, nullptr) != GetCurrentThreadId())
    return {};
  if (window && window->hwnd() == owner)
    return window;
  for (const auto& [handle, candidate] : regular_windows) {
    if (candidate->hwnd() == owner)
      return candidate;
  }
  return {};
}

std::shared_ptr<AvenWindow> FindPinnedRegularOwner(HWND owner, void* context) {
  if (!regular_window_application_active ||
      regular_window_application_quitting || !owner || !context)
    return {};
  if (window && window->OwnsPinnedRegularRegistration(owner, context))
    return window;
  for (const auto& [handle, candidate] : regular_windows) {
    if (candidate->OwnsPinnedRegularRegistration(owner, context))
      return candidate;
  }
  return {};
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
    const auto handle = NextRegularWindowHandle();
    if (!handle || !regular_windows.emplace(handle, child).second)
      return 0;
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
      if (!launch)
        return;
      const auto primary = window;
      if (primary && primary->BindLegacyRegularChild(context, open))
        return;
      if (!context)
        return;
      const auto bind = [context, open](std::shared_ptr<AvenWindow> owner) {
        if (!owner ||
            !owner->OwnsPinnedRegularRegistration(owner->hwnd(), context))
          return false;
        owner->BindRegularChild(context, open);
        return true;
      };
      if (bind(window))
        return;
      for (const auto& [handle, registered] : regular_windows) {
        if (bind(registered))
          return;
      }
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
      // Retirement follows native HWND teardown, unlike live child actions.
      const auto child = FindRegularWindow(handle);
      return child && child->IsRegularSecondary() &&
             regular_window_api.retire(handle);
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

const PinnedRegularWindowUiApi pinned_regular_window_ui_api = {
    [](HWND source,
       void* source_context,
       UiCallbacks callbacks,
       bool right,
       bool sidebar_visible,
       const SpaceStyleDisplay* style,
       const RECT* normal_frame,
       RegularWindowOpenMode mode,
       PrimaryPlacementApi::Moved moved) -> RegularWindowHandle {
      const auto owner = FindPinnedRegularOwner(source, source_context);
      const bool restoring = mode == RegularWindowOpenMode::kRestore;
      if (!pinned_browser_application || !launch || !owner ||
          (mode != RegularWindowOpenMode::kNewWindow && !restoring) ||
          !owner->CanOpenPinnedRegular(source, source_context, restoring) ||
          !callbacks.context || callbacks.context == source_context ||
          !callbacks.action || !callbacks.resolve || !callbacks.submit ||
          !callbacks.layout || !callbacks.closed ||
          !callbacks.command_results || !callbacks.command_submit || !moved ||
          (style && !IsChildBackdropStyle(*style))) {
        return 0;
      }
      const auto frame = normal_frame ? std::optional(*normal_frame)
                         : !restoring
                             ? AvenWindow::NewRegularWindowFrame(source)
                             : std::nullopt;
      if (frame && (IsRectEmpty(&*frame) || !FitPrimaryFrame(*frame, 0)))
        return 0;
      try {
        auto child = std::make_shared<AvenWindow>(callbacks);
        if (!child->UsePinnedBrowserLifetime())
          return 0;
        child->PrepareFullRegularWindow(owner, right, sidebar_visible,
                                        restoring);
        child->TrackPrimaryPlacement(callbacks.context, moved);
        if (!child->OpenBrowserIsland(source, frame, style))
          return 0;
        const auto handle = NextRegularWindowHandle();
        if (!handle || !regular_windows.emplace(handle, child).second)
          return 0;
        child->ArmRegularCallbacks();
        return handle;
      } catch (const hresult_error& error) {
        OutputDebugStringW(error.message().c_str());
        return 0;
      }
    },
    [](HWND owner, void* context, bool focus) {
      const auto target = FindPinnedRegularOwner(owner, context);
      return target && (!focus || GetForegroundWindow() == owner) &&
             target->ShowFind(focus);
    },
    [](HWND owner, void* context) {
      if (const auto target = FindPinnedRegularOwner(owner, context)) {
        target->HideFind();
        return true;
      }
      return false;
    },
    [](HWND owner, void* context, int total, int ordinal) {
      if (const auto target = FindPinnedRegularOwner(owner, context)) {
        target->UpdateFind(total, ordinal);
        return true;
      }
      return false;
    },
    [](HWND owner, void* context, const HWND* pages, size_t count) {
      const auto target = FindPinnedRegularOwner(owner, context);
      if (!target)
        return false;
      try {
        return (!count || target->CanPresentRegularPages(owner)) &&
               target->PresentPrimaryPages(pages, count);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner,
       void* context,
       bool adding,
       double x,
       double y,
       double width,
       double height) {
      const auto target = FindPinnedRegularOwner(owner, context);
      if (!target || !std::isfinite(x) || !std::isfinite(y) ||
          !std::isfinite(width) || !std::isfinite(height))
        return false;
      try {
        target->UpdateSplitCommandPreview(adding, x, y, width, height);
        return true;
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner,
       void* context,
       bool open,
       bool new_tab,
       const wchar_t* text) {
      const auto target = FindPinnedRegularOwner(owner, context);
      if (!target)
        return false;
      try {
        return target->CommandForRegularOwner(owner, context, open, new_tab,
                                              text);
      } catch (const hresult_error&) {
        return false;
      }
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
        const auto target = FindPinnedRegularOwner(owner, context);
        return pinned_browser_application &&
               regular_window_application_active &&
               !regular_window_application_quitting && launch && context &&
               target && target->CanOpenPinnedRegular(owner, context, false);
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

const PinnedRegularChildFooter2Api pinned_regular_child_footer2_api = {
    [](RegularWindowHandle handle, void* context) {
      try {
        const auto child = FindRegularChild(handle);
        return child && child->EnablePinnedRegularChildFooter2(context);
      } catch (const hresult_error& error) {
        OutputDebugStringW(error.message().c_str());
        return false;
      }
    },
    [](RegularWindowHandle handle,
       void* context,
       const DownloadDisplay* rows,
       size_t count,
       size_t active,
       double progress) {
      try {
        const auto child = FindRegularChild(handle);
        return child && child->UpdatePinnedRegularChildDownloads(
                            context, rows, count, active, progress);
      } catch (const hresult_error& error) {
        OutputDebugStringW(error.message().c_str());
        return false;
      }
    },
    [](RegularWindowHandle handle, void* context) {
      try {
        if (const auto child = FindRegularChild(handle))
          child->ClosePinnedRegularChildDownloads(context);
      } catch (const hresult_error& error) {
        OutputDebugStringW(error.message().c_str());
      }
    },
};

const PinnedRegularChildFooterApi pinned_regular_child_footer_api = {
    [](RegularWindowHandle handle,
       void* context,
       const SidebarRowDisplay* rows,
       size_t count,
       SelectSpaceFromPicker select) {
      try {
        const auto child = FindRegularChild(handle);
        return child && child->UpdatePinnedRegularChildFooter(context, rows,
                                                              count, select);
      } catch (const hresult_error& error) {
        OutputDebugStringW(error.message().c_str());
        return false;
      }
    },
    [](RegularWindowHandle handle, void* context) {
      try {
        if (const auto child = FindRegularChild(handle))
          child->FocusPinnedRegularChildFooterEmptyPage(context);
      } catch (const hresult_error& error) {
        OutputDebugStringW(error.message().c_str());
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

std::shared_ptr<winui::PrivateWindow> FindPrivatePageActionsOwner(
    HWND owner,
    void* context);

bool UpdatePageActionOwner(HWND owner,
                           void* context,
                           const PageActionDisplay* display,
                           const PageConnectionDisplay* connection,
                           const PageToolsDisplay* tools = nullptr) {
  try {
    const auto target = FindPinnedRegularOwner(owner, context);
    if (!target) {
      const auto child = FindPrivatePageActionsOwner(owner, context);
      if (!child)
        return false;
      child->UpdatePageActions(display, connection, tools);
      return true;
    }
    if (!target->OwnsPinnedPageActions(owner, context))
      return false;
    target->UpdatePageActions(display, connection, tools);
    return true;
  } catch (const hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

const PinnedPageActionsApi pinned_page_actions_api = {
    [](HWND owner, void* context, PageActionCallback action) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        if (target)
          return target->BindPinnedPageActions(owner, context, action);
        const auto child = FindPrivatePageActionsOwner(owner, context);
        return child && child->BindPageActions(context, action);
      } catch (const hresult_error& error) {
        OutputDebugStringW(error.message().c_str());
        return false;
      }
    },
    [](HWND owner, void* context, const PageActionDisplay* display) {
      return UpdatePageActionOwner(owner, context, display, nullptr);
    },
    [](HWND owner, void* context) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        if (target)
          return target->OpenPinnedPageActions(owner, context);
        const auto child = FindPrivatePageActionsOwner(owner, context);
        return child && child->OpenPageActions();
      } catch (const hresult_error& error) {
        OutputDebugStringW(error.message().c_str());
        return false;
      }
    },
    [](HWND owner, void* context) {
      const auto target = FindPinnedRegularOwner(owner, context);
      if (target)
        return target->CanActInPinnedPageActions(owner, context);
      const auto child = FindPrivatePageActionsOwner(owner, context);
      return child && child->CanActInPageActions();
    },
    [](HWND owner, void* context) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        if (target && target->OwnsPinnedPageActions(owner, context))
          target->ClosePageActions();
        else if (const auto child = FindPrivatePageActionsOwner(owner, context))
          child->ClosePageActions();
      } catch (const hresult_error& error) {
        OutputDebugStringW(error.message().c_str());
      }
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

const PinnedSettingsApi pinned_settings_api = {
    [](HWND owner,
       void* context,
       SettingsValues values,
       uint32_t supported,
       bool (*apply)(void*, Setting, bool),
       void (*closed)(void*)) {
      if (window && window->hwnd() == owner)
        return window->OpenPinnedGeneralSettings(owner, context, values,
                                                 supported, apply, closed);
      for (const auto& [handle, child] : regular_windows) {
        if (child->hwnd() == owner)
          return child->OpenPinnedGeneralSettings(owner, context, values,
                                                  supported, apply, closed);
      }
      return false;
    },
    [](HWND owner, void* context, SettingsValues values) {
      if (window && window->hwnd() == owner)
        return window->UpdatePinnedGeneralSettings(owner, context, values);
      for (const auto& [handle, child] : regular_windows) {
        if (child->hwnd() == owner)
          return child->UpdatePinnedGeneralSettings(owner, context, values);
      }
      return false;
    },
};

const PinnedSearchProviderSettingsApi pinned_search_provider_settings_api = {
    [](HWND owner,
       void* context,
       SettingsValues values,
       uint32_t supported,
       bool (*apply)(void*, Setting, bool),
       void (*closed)(void*),
       SearchProviderSettingsCallbacks callbacks) {
      if (window && window->hwnd() == owner)
        return window->OpenPinnedGeneralSettings(
            owner, context, values, supported, apply, closed, callbacks);
      for (const auto& [handle, child] : regular_windows) {
        if (child->hwnd() == owner)
          return child->OpenPinnedGeneralSettings(
              owner, context, values, supported, apply, closed, callbacks);
      }
      return false;
    },
    [](HWND owner, void* context) {
      if (window && window->hwnd() == owner)
        return window->RefreshPinnedSearchProviders(owner, context);
      for (const auto& [handle, child] : regular_windows) {
        if (child->hwnd() == owner)
          return child->RefreshPinnedSearchProviders(owner, context);
      }
      return false;
    },
};

const PinnedProfileSearchSettingsApi pinned_profile_search_settings_api = {
    [](HWND owner,
       void* context,
       SettingsValues values,
       uint32_t supported,
       bool (*apply)(void*, Setting, bool),
       void (*closed)(void*),
       SearchProviderSettingsCallbacks providers,
       NativeSearchSettingsCallbacks native_search) {
      if (!providers.read || !providers.validate || !providers.add ||
          !providers.remove ||
          !winui::ProfileSearchSettings::Available(native_search))
        return false;
      if (window && window->hwnd() == owner)
        return window->OpenPinnedGeneralSettings(owner, context, values,
                                                 supported, apply, closed,
                                                 providers, native_search);
      for (const auto& [handle, child] : regular_windows) {
        if (child->hwnd() == owner)
          return child->OpenPinnedGeneralSettings(owner, context, values,
                                                  supported, apply, closed,
                                                  providers, native_search);
      }
      return false;
    },
    [](HWND owner, void* context) {
      if (window && window->hwnd() == owner)
        return window->RefreshPinnedSearchProviders(owner, context);
      for (const auto& [handle, child] : regular_windows) {
        if (child->hwnd() == owner)
          return child->RefreshPinnedSearchProviders(owner, context);
      }
      return false;
    },
    [](HWND owner, void* context) {
      if (window && window->hwnd() == owner)
        return window->HidePinnedSearchManagement(owner, context);
      for (const auto& [handle, child] : regular_windows) {
        if (child->hwnd() == owner)
          return child->HidePinnedSearchManagement(owner, context);
      }
      return false;
    },
};

const PinnedProfileDownloadSettingsApi pinned_profile_download_settings_api = {
    [](HWND owner,
       void* context,
       SettingsValues values,
       uint32_t supported,
       bool (*apply)(void*, Setting, bool),
       void (*closed)(void*),
       SearchProviderSettingsCallbacks providers,
       NativeSearchSettingsCallbacks native_search,
       NativeDownloadSettingsCallbacks native_downloads) {
      if (!pinned_browser_application || !providers.read ||
          !providers.validate || !providers.add || !providers.remove ||
          !winui::ProfileDownloadSettings::Available(native_downloads))
        return false;
      const auto target = FindPinnedRegularOwner(owner, context);
      return target && target->OpenPinnedGeneralSettings(
                           owner, context, values, supported, apply, closed,
                           providers, native_search, native_downloads);
    },
    [](HWND owner, void* context) {
      if (!pinned_browser_application)
        return false;
      const auto target = FindPinnedRegularOwner(owner, context);
      return target && target->RefreshPinnedSearchProviders(owner, context);
    },
    [](HWND owner, void* context) {
      if (!pinned_browser_application)
        return false;
      const auto target = FindPinnedRegularOwner(owner, context);
      return target && target->HidePinnedSearchManagement(owner, context);
    },
};

RegularWindowHandle OpenExternalRegular(UiCallbacks,
                                        bool,
                                        bool,
                                        const SpaceStyleDisplay*,
                                        PrimaryPlacementApi::Moved,
                                        void*,
                                        bool (*)(void*));
bool ActivateExternalRegular(RegularWindowHandle, void*);
PinnedGlanceKey OpenExternalGlance(PinnedGlanceCallbacks,
                                   const PinnedGlanceDisplay*,
                                   bool,
                                   void*,
                                   bool (*)(void*),
                                   bool (*)(void*));

const PinnedTrafficControlApi pinned_traffic_control_api = {
    kPinnedTrafficControlVersion,
    sizeof(PinnedTrafficControlApi),
    [](HWND owner, void* context, TrafficControlCallbacks callbacks) {
      if (!pinned_browser_application)
        return false;
      const auto target = FindPinnedRegularOwner(owner, context);
      return target && target->BindPinnedTraffic(owner, context, callbacks);
    },
    [](HWND owner, void* context, HWND settings, bool editing) {
      if (!pinned_browser_application)
        return false;
      const auto target = FindPinnedRegularOwner(owner, context);
      return target &&
             target->AdmitPinnedTraffic(owner, context, settings, editing);
    },
    [](HWND owner, void* context) {
      if (!pinned_browser_application)
        return false;
      const auto target = FindPinnedRegularOwner(owner, context);
      return target && target->RefreshPinnedTraffic(owner, context);
    },
    &OpenExternalRegular,
    &ActivateExternalRegular,
    &OpenExternalGlance,
};

std::shared_ptr<winui::PinnedGlanceWindow> FindPinnedGlance(void*,
                                                            PinnedGlanceKey);
std::map<uint64_t, std::shared_ptr<winui::GlanceQuickView>> glance_quick_views;
uint64_t glance_quick_view_generation = 0;
std::map<void*, winrt::Microsoft::UI::Xaml::Controls::ContentDialog>
    glance_reload_dialogs;
std::shared_ptr<winui::GlanceQuickView> FindGlanceQuickView(
    void* context,
    GlanceQuickViewKey key) {
  const auto found = glance_quick_views.find(key.view.generation);
  return found != glance_quick_views.end() &&
                 found->second->Matches(context, key)
             ? found->second
             : nullptr;
}
std::shared_ptr<winui::GlanceQuickView> FindGlanceQuickView(
    const ShortcutRouteKey& route) {
  if (route.scope != 5)
    return {};
  const auto found = glance_quick_views.find(route.generation);
  if (found == glance_quick_views.end())
    return {};
  const auto key = found->second->Key();
  return key.view.window == route.window && key.view.owner == route.parent &&
                 key.source.window == route.parent &&
                 found->second->Matches(route.context, key)
             ? found->second
             : nullptr;
}
Microsoft::UI::Xaml::XamlRoot PinnedGlanceQuickViewQuitRoot(
    const ShortcutRouteKey& route) {
  const auto view = FindGlanceQuickView(route);
  return view && !glance_reload_dialogs.contains(route.context)
             ? view->QuitRoot()
             : nullptr;
}
bool SuspendPinnedGlanceQuickViewForQuit(const ShortcutRouteKey& route,
                                         bool suspended) {
  const auto view = FindGlanceQuickView(route);
  return view && view->Suspend(suspended);
}
bool SuspendPinnedGlanceQuickViewForQuit(void* context,
                                         GlanceQuickViewKey key,
                                         bool suspended) {
  const auto view = FindGlanceQuickView(context, key);
  return view && view->Suspend(suspended);
}
Microsoft::UI::Xaml::XamlRoot PinnedGlanceQuickViewQuitRoot(
    void* context,
    GlanceQuickViewKey key) {
  const auto view = FindGlanceQuickView(context, key);
  return view ? view->QuitRoot() : nullptr;
}
PinnedGlanceKey OpenAuxiliaryLinkGlance(void*,
                                        PinnedGlanceKey,
                                        void*,
                                        GlanceQuickViewKey,
                                        PinnedGlanceCallbacks,
                                        const PinnedGlanceDisplay*,
                                        bool,
                                        void*,
                                        bool (*)(void*));
uintptr_t OpenPreviewDestination(GlanceDestinationSource,
                                 UiCallbacks,
                                 bool,
                                 bool,
                                 const SpaceStyleDisplay*,
                                 PrimaryPlacementApi::Moved);
HWND ReopenPreviewPrimary(GlanceDestinationSource,
                          void*,
                          void**,
                          UiCallbacks,
                          bool,
                          bool,
                          const SpaceStyleDisplay*,
                          PrimaryPlacementApi::Moved);
bool ConfirmGlanceReload(GlanceDestinationSource,
                         const wchar_t*,
                         void*,
                         void (*)(void*, bool),
                         void (*)(void*, bool));
const PinnedSettingsLinksApi pinned_settings_links_api = {
    kPinnedSettingsLinksVersion,
    sizeof(PinnedSettingsLinksApi),
    [](HWND owner, void* context, LinksSettingsCallbacks callbacks) {
      const auto target = pinned_browser_application
                              ? FindPinnedRegularOwner(owner, context)
                              : nullptr;
      return target && target->BindPinnedLinks(owner, context, callbacks);
    },
    [](HWND owner, void* context, HWND settings, LinksSettingsAction action) {
      const auto target = pinned_browser_application
                              ? FindPinnedRegularOwner(owner, context)
                              : nullptr;
      return target &&
             target->AdmitPinnedLinks(owner, context, settings, action);
    },
    [](HWND owner, void* context) {
      const auto target = pinned_browser_application
                              ? FindPinnedRegularOwner(owner, context)
                              : nullptr;
      return target && target->RefreshPinnedLinks(owner, context);
    },
    [](HWND owner, void* context, HWND settings) {
      const auto target = pinned_browser_application
                              ? FindPinnedRegularOwner(owner, context)
                              : nullptr;
      return target &&
             target->HidePinnedLinksForGlance(owner, context, settings);
    },
    [](void* source,
       PinnedGlanceKey key,
       void* context,
       GlanceQuickViewCallbacks callbacks,
       const RECT* rect,
       const POINT* origin) -> GlanceQuickViewKey {
      try {
        const auto parent = FindPinnedGlance(source, key);
        if (!parent || !context || !rect ||
            glance_quick_view_generation ==
                std::numeric_limits<uint64_t>::max())
          return {};
        for (const auto& [_, view] : glance_quick_views)
          if (view->SourceKey() == key)
            return {};
        const auto generation = ++glance_quick_view_generation;
        auto view = std::make_shared<winui::GlanceQuickView>(
            parent, source, key, context, callbacks);
        const auto opened = view->Open(generation, *rect, origin);
        if (!opened.view.window || !view->Matches(context, opened) ||
            !glance_quick_views.emplace(generation, view).second) {
          view->Close();
          return {};
        }
        return opened;
      } catch (...) {
        return {};
      }
    },
    [](void* context, GlanceQuickViewKey key) {
      return !!FindGlanceQuickView(context, key);
    },
    [](void* context, GlanceQuickViewKey key, RECT* bounds) {
      try {
        const auto view = FindGlanceQuickView(context, key);
        return view && view->Layout(bounds);
      } catch (...) {
        return false;
      }
    },
    [](void* context,
       GlanceQuickViewKey key,
       PinnedQuickViewMotionFrame frame) {
      try {
        const auto view = FindGlanceQuickView(context, key);
        return view && view->Frame(frame);
      } catch (...) {
        return false;
      }
    },
    [](void* context, GlanceQuickViewKey key) {
      try {
        const auto view = FindGlanceQuickView(context, key);
        return view && view->Settle();
      } catch (...) {
        return false;
      }
    },
    [](void* context, GlanceQuickViewKey key, PinnedQuickViewDisplay display) {
      try {
        const auto view = FindGlanceQuickView(context, key);
        return view && view->Update(display);
      } catch (...) {
        return false;
      }
    },
    [](void* context, GlanceQuickViewKey key, uint64_t prompt, bool reload) {
      try {
        const auto view = FindGlanceQuickView(context, key);
        return view && view->Prompt(prompt, reload);
      } catch (...) {
        return false;
      }
    },
    [](void* context, GlanceQuickViewKey key) {
      try {
        const auto view = FindGlanceQuickView(context, key);
        if (!view)
          return false;
        view->Close();
        glance_quick_views.erase(key.view.generation);
        return true;
      } catch (...) {
        return false;
      }
    },
    &OpenAuxiliaryLinkGlance,
    [](void* context, GlanceQuickViewKey key, bool suspended) {
      try {
        const auto view = FindGlanceQuickView(context, key);
        return view && view->Suspend(suspended);
      } catch (...) {
        return false;
      }
    },
    &OpenPreviewDestination,
    &ReopenPreviewPrimary,
    &ConfirmGlanceReload,
    [](void* source) {
      const auto found = glance_reload_dialogs.find(source);
      if (found != glance_reload_dialogs.end()) {
        try {
          found->second.Hide();
        } catch (...) {
        }
      }
    }};

bool BindGlobalGlanceSettings(HWND owner,
                              void* context,
                              GlanceShortcutCallbacks callbacks) {
  const auto target = pinned_browser_application
                          ? FindPinnedRegularOwner(owner, context)
                          : nullptr;
  return target &&
         target->BindGlanceShortcutSettings(owner, context, callbacks);
}
bool BindModifierGlanceSettings(HWND owner,
                                void* context,
                                PinnedLinksSettingsCallbacks callbacks) {
  const auto target = pinned_browser_application
                          ? FindPinnedRegularOwner(owner, context)
                          : nullptr;
  return target &&
         target->BindGlanceModifierSettings(owner, context, callbacks);
}
bool BindArchiveGlanceSettings(HWND owner,
                               void* context,
                               GlanceArchiveCallbacks callbacks) {
  const auto target = pinned_browser_application
                          ? FindPinnedRegularOwner(owner, context)
                          : nullptr;
  return target && target->BindGlanceArchiveSettings(owner, context, callbacks);
}
const GlanceLauncherSettingsApi glance_launcher_settings_api = {
    1,
    sizeof(GlanceLauncherSettingsApi),
    [](HWND owner, void* context, GlanceLauncherCallbacks callbacks) {
      const auto target = pinned_browser_application
                              ? FindPinnedRegularOwner(owner, context)
                              : nullptr;
      return target && target->BindGlanceLauncher(owner, context, callbacks);
    },
    [](HWND owner, void* context, HWND settings, bool editing) {
      const auto target = pinned_browser_application
                              ? FindPinnedRegularOwner(owner, context)
                              : nullptr;
      return target &&
             target->AdmitGlanceLauncher(owner, context, settings, editing);
    },
    [](HWND owner, void* context) {
      const auto target = pinned_browser_application
                              ? FindPinnedRegularOwner(owner, context)
                              : nullptr;
      return target && target->RefreshGlanceLauncher(owner, context);
    },
    [](HWND owner, void* context, HWND settings) {
      const auto target = pinned_browser_application
                              ? FindPinnedRegularOwner(owner, context)
                              : nullptr;
      return target && target->HideForGlanceLauncher(owner, context, settings);
    },
};
const PinnedLinksSettingsApi pinned_links_settings_api = {
    1,
    sizeof(PinnedLinksSettingsApi),
    [](HWND owner, void* context, PinnedLinksSettingsCallbacks callbacks) {
      const auto target = pinned_browser_application
                              ? FindPinnedRegularOwner(owner, context)
                              : nullptr;
      return target &&
             target->BindPinnedLinksSettings(owner, context, callbacks);
    },
    [](HWND owner, void* context, HWND settings, bool editing) {
      const auto target = pinned_browser_application
                              ? FindPinnedRegularOwner(owner, context)
                              : nullptr;
      return target && target->AdmitPinnedLinksSettings(owner, context,
                                                        settings, editing);
    },
    [](HWND owner, void* context) {
      const auto target = pinned_browser_application
                              ? FindPinnedRegularOwner(owner, context)
                              : nullptr;
      return target && target->RefreshPinnedLinksSettings(owner, context);
    },
};

const PinnedWebsiteSettingsApi pinned_website_settings_api = {
    1,
    sizeof(PinnedWebsiteSettingsApi),
    [](HWND owner, void* context, WebsiteSettingsCallbacks callbacks) {
      const auto target = pinned_browser_application
                              ? FindPinnedRegularOwner(owner, context)
                              : nullptr;
      return target && target->BindWebsiteSettings(owner, context, callbacks);
    },
    [](HWND owner, void* context, HWND settings, bool editing) {
      const auto target = pinned_browser_application
                              ? FindPinnedRegularOwner(owner, context)
                              : nullptr;
      return target &&
             target->AdmitWebsiteSettings(owner, context, settings, editing);
    },
    [](HWND owner, void* context) {
      const auto target = pinned_browser_application
                              ? FindPinnedRegularOwner(owner, context)
                              : nullptr;
      return target && target->RefreshWebsiteSettings(owner, context);
    },
};

const PinnedSettingsProfilesApi pinned_settings_profiles_api = {
    kPinnedSettingsProfilesVersion,
    sizeof(PinnedSettingsProfilesApi),
    [](HWND owner, void* context, ProfilesSettingsCallbacks callbacks) {
      if (!pinned_browser_application ||
          !winui::CompleteProfilesSettings(callbacks))
        return false;
      const auto target = FindPinnedRegularOwner(owner, context);
      return target && target->BindPinnedProfiles(owner, context, callbacks);
    },
    [](HWND owner,
       void* context,
       HWND settings,
       ProfileSettingsArea area,
       const char* profile,
       bool editing,
       bool editing_draft) {
      if (!pinned_browser_application)
        return false;
      const auto target = FindPinnedRegularOwner(owner, context);
      return target &&
             target->AdmitPinnedProfiles(owner, context, settings, area,
                                         profile, editing, editing_draft);
    },
    [](HWND owner, void* context) {
      if (!pinned_browser_application)
        return false;
      const auto target = FindPinnedRegularOwner(owner, context);
      return target && target->RefreshPinnedProfiles(owner, context);
    },
    [](HWND owner,
       void* context,
       HWND settings,
       ProfileSettingsArea area,
       const char* profile) {
      if (!pinned_browser_application)
        return false;
      const auto target = FindPinnedRegularOwner(owner, context);
      return target && target->HidePinnedProfileManagement(
                           owner, context, settings, area, profile);
    },
    [](HWND owner, void* context, void (*open)(void*)) {
      const auto target = pinned_browser_application
                              ? FindPinnedRegularOwner(owner, context)
                              : nullptr;
      return target && target->OfferSetupImport(owner, context, open);
    },
    [](HWND owner, void* context) {
      const auto target = pinned_browser_application
                              ? FindPinnedRegularOwner(owner, context)
                              : nullptr;
      return target && target->StartSetupImport(owner, context);
    },
};

bool SetBrowserShortcutLabels(ShortcutRouteKey,
                              const BrowserShortcutLabel*,
                              size_t);
bool BindBrowserShortcutRoute(ShortcutRouteKey key);
bool CanBrowserShortcutRoute(ShortcutRouteKey key, const char* command);
bool PerformBrowserShortcutRoute(ShortcutRouteKey key, const char* command);
bool ApplicationQuitUi(ShortcutRouteKey, const PreparedCloseKey&, int32_t);
bool ApplicationQuitDraft(ShortcutRouteKey,
                          const PreparedCloseKey&,
                          void*,
                          void (*)(void*,
                                   const SpaceStyleDisplay*,
                                   const SpaceStyleDisplay*));
bool ConfirmApplicationQuit(ShortcutRouteKey,
                            const PreparedCloseKey&,
                            bool,
                            bool,
                            void*,
                            void (*)(void*, QuitAction, bool));

const PinnedSettingsShortcutIconApi pinned_settings_shortcut_icon_api = {
    kPinnedSettingsShortcutIconVersion,
    sizeof(PinnedSettingsShortcutIconApi),
    [](HWND owner, void* context, SettingsShortcutIconCallbacks callbacks) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target &&
               target->BindPinnedShortcutIcon(owner, context, callbacks);
      } catch (...) {
        return false;
      }
    },
    [](HWND owner, void* context, HWND settings, bool write) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target &&
               target->AdmitPinnedShortcutIcon(owner, context, settings, write);
      } catch (...) {
        return false;
      }
    },
    [](const char* name) {
      return name && winui::ValidateApplicationIcon(name);
    },
    [](const char* name) {
      try {
        return name && winui::ApplyApplicationIcon(name);
      } catch (...) {
        return false;
      }
    },
    BindBrowserShortcutRoute,
    CanBrowserShortcutRoute,
    PerformBrowserShortcutRoute,
    [](HWND owner,
       void* context,
       HWND settings,
       const char* command,
       bool recording,
       const wchar_t* error) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target && target->ShortcutRecordState(owner, context, settings,
                                                     command, recording, error);
      } catch (...) {
        return false;
      }
    },
    [](HWND owner, void* context) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target && target->RefreshShortcuts(owner, context);
      } catch (...) {
        return false;
      }
    },
    [](HWND owner, void* context, HWND settings, bool write) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target &&
               target->AdmitPinnedShortcuts(owner, context, settings, write);
      } catch (...) {
        return false;
      }
    },
    ApplicationQuitUi,
    ApplicationQuitDraft,
    ConfirmApplicationQuit,
    SetBrowserShortcutLabels,
    [](HWND owner, void* context, IntegrationQuery query) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target && target->BindIntegrations(owner, context, query);
      } catch (...) {
        return false;
      }
    }};

const DiagnosticsSettingsApi diagnostics_settings_api = {
    sizeof(DiagnosticsSettingsApi),
    [](HWND owner, void* context, DiagnosticsControl control) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target && target->BindDiagnostics(owner, context, control);
      } catch (...) {
        return false;
      }
    },
    [](HWND owner, void* context, HWND settings, bool write) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target && target->AdmitDiagnostics(owner, context, settings, write);
      } catch (...) {
        return false;
      }
    },
};

const ContentBlockingSettingsApi content_blocking_settings_api = {
    1, sizeof(ContentBlockingSettingsApi),
    [](HWND owner, void* context, ContentBlockingSettingsCallbacks callbacks) {
      const auto target = pinned_browser_application ? FindPinnedRegularOwner(owner, context) : nullptr;
      return target && target->BindBlockingSettings(owner, context, callbacks);
    },
    [](HWND owner, void* context, HWND settings, bool write) {
      const auto target = pinned_browser_application ? FindPinnedRegularOwner(owner, context) : nullptr;
      return target && target->AdmitBlockingSettings(owner, context, settings, write);
    },
};

const PinnedSettingsGeneralApi pinned_settings_general_api = {
    kPinnedSettingsGeneralVersion,
    sizeof(PinnedSettingsGeneralApi),
    [](HWND owner,
       void* context,
       SettingsValues values,
       uint32_t supported,
       bool (*apply)(void*, Setting, bool),
       void (*closed)(void*),
       SearchProviderSettingsCallbacks providers,
       NativeSearchSettingsCallbacks search,
       NativeDownloadSettingsCallbacks downloads,
       GeneralSettingsCallbacksV2 legacy) {
      const auto general =
          legacy.WithStyles(SiteStyleSettingsCallbacks{legacy.styles});
      if (!pinned_browser_application ||
          !winui::GeneralSettings::Available(general))
        return false;
      const auto target = FindPinnedRegularOwner(owner, context);
      return target && target->OpenPinnedGeneralSettings(
          owner, context, values, supported, apply, closed,
          providers, search, downloads, general);
    },
    [](HWND owner, void* context) {
      if (!pinned_browser_application)
        return false;
      const auto target = FindPinnedRegularOwner(owner, context);
      return target && target->RefreshPinnedGeneralSettings(owner, context);
    },
    [](HWND owner, void* context) {
      const auto target = FindPinnedRegularOwner(owner, context);
      return pinned_browser_application && target &&
             target->ClosePinnedGeneralSettings(owner, context);
    },
    [](HWND owner,
       void* context,
       bool restore_session,
       bool can_close_tab,
       void* result_context,
       void (*resolved)(void*, QuitAction, bool)) {
      if (!pinned_browser_application)
        return false;
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target && target->ConfirmQuit(restore_session, can_close_tab,
                                             result_context, resolved, target);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner, void* context) {
      const auto target = FindPinnedRegularOwner(owner, context);
      return pinned_browser_application && target &&
             target->EditCurrentAppearance(owner, context);
    },
};

std::shared_ptr<winui::PrivateWindow> private_window;
uint64_t private_window_generation = 0;

std::shared_ptr<winui::PrivateWindow> FindPrivatePageActionsOwner(
    HWND owner,
    void* context) {
  return private_window && private_window->OwnsRecentOwner(owner, context)
             ? private_window
             : nullptr;
}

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
      const auto target = FindRegularOwner(owner);
      if (!child || !target || GetWindow(key.window, GW_OWNER) != owner ||
          !IsWindowVisible(key.window) || !child->ShowInSwitchers(true)) {
        return false;
      }
      if (target->SetVisibilityForPrivateWindow(false, false) &&
          IsWindowVisible(key.window) &&
          GetWindow(key.window, GW_OWNER) == owner) {
        return true;
      }
      target->SetVisibilityForPrivateWindow(true, false);
      child->ShowInSwitchers(false);
      return false;
    },
    [](HWND owner, bool activate) {
      const auto target = FindRegularOwner(owner);
      return target && target->SetVisibilityForPrivateWindow(true, activate);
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

// The pinned application also uses AvenRunApplication's launch callback.
const PinnedPrivateWindowApi pinned_private_window_api = {
    [](HWND owner, void* context, void (*open)(void*)) {
      const auto target = FindPinnedRegularOwner(owner, context);
      return pinned_browser_application && target &&
             target->BindPinnedPrivate(owner, context, open);
    },
    [](HWND owner,
       void* context,
       bool right,
       PrivateWindowCallbacks callbacks) {
      const auto target = FindPinnedRegularOwner(owner, context);
      if (!pinned_browser_application || !target || private_window ||
          !target->CanOpenPinnedRegular(owner, context, false) ||
          !callbacks.closed) {
        return PrivateWindowKey{};
      }
      auto opening = std::make_shared<winui::PrivateWindow>(
          callbacks, [] { private_window.reset(); }, /*pinned=*/true);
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
      if (!pinned_browser_application)
        return;
      if (auto child = FindPrivateWindow(key)) {
        private_window.reset();
        child->AbortOpen();
      }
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

std::unordered_map<uint64_t, std::shared_ptr<winui::PinnedGlanceWindow>>
    pinned_glance_windows;
uint64_t pinned_glance_generation = 0;

bool HasPinnedGlances() {
  return !pinned_glance_windows.empty();
}

std::shared_ptr<winui::PinnedGlanceWindow> FindPinnedGlance(
    void* controller,
    PinnedGlanceKey key) {
  if (!controller || !key.window || !key.generation ||
      GetWindowThreadProcessId(key.window, nullptr) != GetCurrentThreadId())
    return {};
  const auto found = pinned_glance_windows.find(key.generation);
  if (found == pinned_glance_windows.end() ||
      (!key.owner && !found->second->Ownerless()) ||
      !found->second->Matches(controller, key))
    return {};
  return found->second;
}

PinnedGlanceKey OpenAuxiliaryLinkGlance(void* source_context,
                                        PinnedGlanceKey source,
                                        void* preview_context,
                                        GlanceQuickViewKey preview,
                                        PinnedGlanceCallbacks callbacks,
                                        const PinnedGlanceDisplay* display,
                                        bool editing,
                                        void* admission,
                                        bool (*admit)(void*)) {
  try {
    const auto parent = FindPinnedGlance(source_context, source);
    const std::weak_ptr<winui::PinnedGlanceWindow> weak_parent = parent;
    const auto eligible = [=] {
      const auto parent = weak_parent.lock();
      const bool from_preview = preview.view.window != nullptr;
      const auto view = from_preview
                            ? FindGlanceQuickView(preview_context, preview)
                            : nullptr;
      const HWND foreground =
          from_preview ? preview.view.window : source.window;
      return pinned_browser_application && launch && parent && admit &&
             admit(admission) && !regular_window_application_quitting &&
             FindPinnedGlance(source_context, source) == parent &&
             (!from_preview || (view && preview.source == source)) &&
             IsWindowVisible(foreground) && IsWindowEnabled(foreground) &&
             !IsIconic(foreground) && GetForegroundWindow() == foreground &&
             !GetCapture() && PinnedGlancePopupsClear(foreground);
    };
    if (!eligible() || !callbacks.context || !display ||
        pinned_glance_generation == std::numeric_limits<uint64_t>::max())
      return {};
    const auto generation = ++pinned_glance_generation;
    auto child = std::make_shared<winui::PinnedGlanceWindow>(
        callbacks, eligible, [](PinnedGlanceKey key) {
          const auto found = pinned_glance_windows.find(key.generation);
          if (found != pinned_glance_windows.end() &&
              found->second->OpeningKey() == key)
            pinned_glance_windows.erase(found);
        });
    // A genuine independent Glance. Its source is checked above, not installed
    // as a borrowed regular owner or an HWND that may retire after handoff.
    if (!child->Open(nullptr, generation, display, editing, true) ||
        !eligible())
      return {};
    const auto key = child->OpeningKey();
    const std::weak_ptr<winui::PinnedGlanceWindow> weak = child;
    if (!Microsoft::UI::Dispatching::DispatcherQueue::GetForCurrentThread()
             .TryEnqueue([weak] {
               if (const auto child = weak.lock()) {
                 try {
                   child->Show(true);
                 } catch (...) {
                 }
               }
             }))
      return {};
    if (!pinned_glance_windows.emplace(generation, child).second ||
        !child->Publish()) {
      pinned_glance_windows.erase(generation);
      return {};
    }
    return key;
  } catch (...) {
    return {};
  }
}

bool AdmitPreviewDestination(GlanceDestinationSource source) {
  return source.is_preview() && source.admit && source.admit(source.context) &&
         FindGlanceQuickView(source.context, source.preview) &&
         pinned_browser_application && launch &&
         !regular_window_application_quitting &&
         GetForegroundWindow() == source.preview.view.window &&
         IsWindowVisible(source.preview.view.window) &&
         IsWindowEnabled(source.preview.view.window) &&
         !IsIconic(source.preview.view.window) && !GetCapture() &&
         PinnedGlancePopupsClear(source.preview.view.window);
}
uintptr_t OpenPreviewDestination(GlanceDestinationSource source,
                                 UiCallbacks callbacks,
                                 bool right,
                                 bool sidebar_visible,
                                 const SpaceStyleDisplay* style,
                                 PrimaryPlacementApi::Moved moved) {
  try {
    if (!AdmitPreviewDestination(source) || !callbacks.context ||
        !callbacks.action || !callbacks.resolve || !callbacks.submit ||
        !callbacks.layout || !callbacks.closed || !callbacks.command_results ||
        !callbacks.command_submit || !moved ||
        (style && !IsChildBackdropStyle(*style)))
      return 0;
    auto child = std::make_shared<AvenWindow>(callbacks);
    if (!child->UsePinnedBrowserLifetime() || !AdmitPreviewDestination(source))
      return 0;
    child->PrepareFullRegularWindow({}, right, sidebar_visible, true);
    child->TrackPrimaryPlacement(callbacks.context, moved);
    if (!child->OpenBrowserIsland(source.preview.view.window, {}, style))
      return 0;
    if (!AdmitPreviewDestination(source) ||
        GetWindow(child->hwnd(), GW_OWNER)) {
      child->RetirePinnedBrowser(callbacks.context, nullptr, false);
      return 0;
    }
    const auto handle = NextRegularWindowHandle();
    if (!handle || !regular_windows.emplace(handle, child).second) {
      child->RetirePinnedBrowser(callbacks.context, nullptr, false);
      return 0;
    }
    child->ArmRegularCallbacks();
    return handle;
  } catch (...) {
    return 0;
  }
}
HWND ReopenPreviewPrimary(GlanceDestinationSource source,
                          void* retired,
                          void** retained,
                          UiCallbacks callbacks,
                          bool right,
                          bool sidebar_visible,
                          const SpaceStyleDisplay* style,
                          PrimaryPlacementApi::Moved moved) {
  if (!retained)
    return nullptr;
  *retained = retired;
  std::shared_ptr<AvenWindow> created;
  const auto abandon = [&] {
    if (created)
      created->RetirePinnedBrowser(callbacks.context, nullptr, false);
  };
  try {
    const auto previous = window;
    if (!AdmitPreviewDestination(source) || !previous ||
        !previous->CanReplaceRetiredPrimary(retired) || pinned_primary_open ||
        !callbacks.context || callbacks.context == retired ||
        !callbacks.action || !callbacks.resolve || !callbacks.submit ||
        !callbacks.layout || !callbacks.closed || !callbacks.command_results ||
        !callbacks.command_submit || !moved ||
        (style && !IsChildBackdropStyle(*style)))
      return nullptr;
    created = std::make_shared<AvenWindow>(callbacks);
    if (!created->UsePinnedBrowserLifetime() ||
        !AdmitPreviewDestination(source) || window != previous)
      return nullptr;
    created->PrepareFullRegularWindow({}, right, sidebar_visible, true);
    created->TrackPrimaryPlacement(callbacks.context, moved);
    window = created;
    *retained = callbacks.context;
    const HWND owner = created->OpenBrowserIsland(nullptr, {}, style);
    if (!owner || window != created ||
        !created->OwnsPinnedRegularRegistration(owner, callbacks.context) ||
        !AdmitPreviewDestination(source) || GetWindow(owner, GW_OWNER)) {
      abandon();
      return nullptr;
    }
    return owner;
  } catch (...) {
    abandon();
    return nullptr;
  }
}

bool ConfirmGlanceReload(GlanceDestinationSource source,
                         const wchar_t* destination,
                         void* context,
                         void (*resolved)(void*, bool),
                         void (*suspend_page)(void*, bool)) {
  using namespace winrt::Microsoft::UI::Xaml::Controls;
  if (!context || !resolved || !suspend_page || !destination || !source.admit ||
      !source.admit(source.context) ||
      glance_reload_dialogs.contains(source.context))
    return false;
  const auto preview = source.is_preview()
                           ? FindGlanceQuickView(source.context, source.preview)
                           : nullptr;
  const auto parent =
      preview ? FindPinnedGlance(preview->SourceContext(), preview->SourceKey())
      : source.is_preview() ? nullptr
                            : FindPinnedGlance(source.context, source.glance);
  const auto root = preview  ? preview->QuitRoot()
                    : parent ? parent->QuickViewRoot()
                             : nullptr;
  if (!root)
    return false;
  try {
    if (preview && !preview->Suspend(true))
      return false;
    suspend_page(context, true);
    ContentDialog dialog;
    dialog.XamlRoot(root);
    dialog.Title(winrt::box_value(
        winrt::hstring(L"Open in “" + std::wstring(destination) + L"”?")));
    winui::AvenPrompt::Decorate(dialog, PromptKind::kDestructive);
    dialog.Content(
        winrt::box_value(L"The page will reload with the destination profile’s "
                         L"cookies and logins."));
    dialog.PrimaryButtonText(L"Open in Space");
    dialog.CloseButtonText(L"Cancel");
    dialog.DefaultButton(ContentDialogButton::Close);
    glance_reload_dialogs.emplace(source.context, dialog);
    auto result = dialog.ShowAsync();
    result.Completed([source, context, resolved, suspend_page, preview](
                         const auto& complete, auto status) {
      bool allow = false;
      try {
        allow = status == winrt::Windows::Foundation::AsyncStatus::Completed &&
                complete.GetResults() == ContentDialogResult::Primary;
      } catch (...) {
      }
      glance_reload_dialogs.erase(source.context);
      if (preview && preview->SourceCurrent())
        preview->Suspend(false);
      suspend_page(context, false);
      resolved(context, allow);
    });
    return true;
  } catch (...) {
    glance_reload_dialogs.erase(source.context);
    if (preview && preview->SourceCurrent())
      preview->Suspend(false);
    suspend_page(context, false);
    return false;
  }
}

bool SetBrowserShortcutLabels(ShortcutRouteKey key,
                              const BrowserShortcutLabel* rows,
                              size_t count) {
  try {
    if (count > 160 || (count && !rows))
      return false;
    std::map<std::string, std::wstring> labels;
    for (size_t i = 0; i < count; ++i) {
      if (!rows[i].command || !rows[i].label)
        return false;
      labels[rows[i].command] = rows[i].label;
    }
    if (key.scope == 0) {
      const auto target = FindPinnedRegularOwner(key.window, key.context);
      return target && target->SetShortcutLabels(key, std::move(labels));
    }
    if (key.scope == 1) {
      const auto target = FindPrivateWindow({key.window, key.generation});
      if (!target || GetWindow(key.window, GW_OWNER) != key.parent ||
          !target->OwnsRecentOwner(key.window, key.context))
        return false;
      target->SetBrowserShortcutLabels(std::move(labels));
      return true;
    }
  } catch (...) {
  }
  return false;
}
bool BindBrowserShortcutRoute(ShortcutRouteKey key) {
  try {
    if (key.scope == 0) {
      const auto target = FindPinnedRegularOwner(key.window, key.context);
      return target && target->BindShortcutRoute(key);
    }
    if (key.scope == 1) {
      const auto target = FindPrivateWindow({key.window, key.generation});
      if (!target || GetWindow(key.window, GW_OWNER) != key.parent ||
          !target->OwnsRecentOwner(key.window, key.context))
        return false;
      target->BindBrowserShortcutRouting();
      return true;
    }
    if (key.scope == 2) {
      const auto target = FindPinnedGlance(
          key.context, {key.parent, key.window, key.generation});
      if (!target)
        return false;
      target->BindBrowserShortcutRouting();
      return true;
    }
  } catch (...) {
  }
  return false;
}
bool CanBrowserShortcutRoute(ShortcutRouteKey key, const char* command) {
  try {
    if (!command)
      return false;
    if (key.scope == 0 || key.scope == 4) {
      const auto target = FindPinnedRegularOwner(
          key.scope == 4 ? key.parent : key.window, key.context);
      return target && target->CanShortcutRoute(key, command);
    }
    if (key.scope == 1) {
      const auto target = FindPrivateWindow({key.window, key.generation});
      return target && GetWindow(key.window, GW_OWNER) == key.parent &&
             target->OwnsRecentOwner(key.window, key.context) &&
             target->CanBrowserShortcut(command);
    }
    if (key.scope == 2) {
      const auto target = FindPinnedGlance(
          key.context, {key.parent, key.window, key.generation});
      return target && target->CanBrowserShortcut(command);
    }
  } catch (...) {
  }
  return false;
}
bool PerformBrowserShortcutRoute(ShortcutRouteKey key, const char* command) {
  try {
    if (!CanBrowserShortcutRoute(key, command))
      return false;
    if (key.scope == 0 || key.scope == 4) {
      const auto target = FindPinnedRegularOwner(
          key.scope == 4 ? key.parent : key.window, key.context);
      return target && target->PerformShortcutRoute(key, command);
    }
    if (key.scope == 1) {
      const auto target = FindPrivateWindow({key.window, key.generation});
      return target && target->PerformBrowserShortcut(command);
    }
    if (key.scope == 2) {
      const auto target = FindPinnedGlance(
          key.context, {key.parent, key.window, key.generation});
      return target && target->PerformBrowserShortcut(command);
    }
  } catch (...) {
  }
  return false;
}

#include "ApplicationQuitUi.h"
#include "AvenPromptUi.h"
#include "DebuggingApproval.h"

const ApplicationQuitUiApi application_quit_ui_api = {
    kApplicationQuitUiVersion, sizeof(ApplicationQuitUiApi),
    [](ShortcutRouteKey source, bool (*request)(ShortcutRouteKey)) {
      try {
        const auto owner = FindPinnedRegularOwner(source.window, source.context);
        return owner && owner->BindApplicationQuit(source, request);
      } catch (...) {
        return false;
      }
    },
    ApplicationQuitUi, ApplicationQuitDraft, ConfirmApplicationQuit};


const PinnedGlanceRegularFactoryApi pinned_glance_regular_factory_api = {
    kPinnedGlanceRegularFactoryVersion,
    sizeof(PinnedGlanceRegularFactoryApi),
    [](void* controller,
       PinnedGlanceKey source,
       UiCallbacks callbacks,
       bool right,
       bool sidebar_visible,
       const SpaceStyleDisplay* style,
       PrimaryPlacementApi::Moved moved) -> RegularWindowHandle {
      try {
        const auto glance = FindPinnedGlance(controller, source);
        const auto eligible = [&] {
          return pinned_browser_application && launch &&
                 !regular_window_application_quitting && glance &&
                 FindPinnedGlance(controller, source) == glance &&
                 IsWindowVisible(source.window) &&
                 IsWindowEnabled(source.window) && !IsIconic(source.window) &&
                 GetForegroundWindow() == source.window && !GetCapture() &&
                 PinnedGlancePopupsClear(source.window) &&
                 !GetWindow(source.window, GW_OWNER);
        };
        if (!eligible() || !callbacks.context ||
            callbacks.context == controller || !callbacks.action ||
            !callbacks.resolve || !callbacks.submit || !callbacks.layout ||
            !callbacks.closed || !callbacks.command_results ||
            !callbacks.command_submit || !moved ||
            (style && !IsChildBackdropStyle(*style)))
          return 0;
        auto child = std::make_shared<AvenWindow>(callbacks);
        if (!child->UsePinnedBrowserLifetime() || !eligible())
          return 0;
        // Preparation is visible without activation; only a committed native
        // promotion may subsequently focus this regular destination.
        child->PrepareFullRegularWindow({}, right, sidebar_visible, true);
        child->TrackPrimaryPlacement(callbacks.context, moved);
        if (!child->OpenBrowserIsland(source.window, {}, style))
          return 0;
        // Creation can reenter native callbacks and retire the source. A newly
        // activated child is permitted; a foreign foreground is not.
        if (!pinned_browser_application || !launch ||
            regular_window_application_quitting ||
            FindPinnedGlance(controller, source) != glance ||
            !IsWindowVisible(source.window) ||
            !IsWindowEnabled(source.window) || IsIconic(source.window) ||
            GetCapture() || !PinnedGlancePopupsClear(source.window) ||
            (GetForegroundWindow() != source.window &&
             GetForegroundWindow() != child->hwnd()) ||
            GetWindow(child->hwnd(), GW_OWNER))
          return 0;
        const auto handle = NextRegularWindowHandle();
        if (!handle || !regular_windows.emplace(handle, child).second)
          return 0;
        child->ArmRegularCallbacks();
        return handle;
      } catch (...) {
        return 0;
      }
    },
    [](void* controller,
       PinnedGlanceKey source,
       PinnedGlanceCallbacks callbacks,
       const PinnedGlanceDisplay* display,
       bool initial_editing,
       bool request_focus) -> PinnedGlanceKey {
      try {
        const auto origin = FindPinnedGlance(controller, source);
        const std::weak_ptr<winui::PinnedGlanceWindow> weak_origin = origin;
        const auto eligible = [controller, source, weak_origin] {
          const auto origin = weak_origin.lock();
          return pinned_browser_application && launch && origin &&
                 !regular_window_application_quitting &&
                 FindPinnedGlance(controller, source) == origin &&
                 IsWindowVisible(source.window) &&
                 IsWindowEnabled(source.window) && !IsIconic(source.window) &&
                 GetForegroundWindow() == source.window && !GetCapture() &&
                 PinnedGlancePopupsClear(source.window) &&
                 !GetWindow(source.window, GW_OWNER);
        };
        if (!eligible() || !callbacks.context ||
            callbacks.context == controller ||
            pinned_glance_generation == std::numeric_limits<uint64_t>::max())
          return {};
        const auto generation = ++pinned_glance_generation;
        auto child = std::make_shared<winui::PinnedGlanceWindow>(
            callbacks, eligible, [](PinnedGlanceKey key) {
              const auto found = pinned_glance_windows.find(key.generation);
              if (found != pinned_glance_windows.end() &&
                  found->second->OpeningKey() == key)
                pinned_glance_windows.erase(found);
            });
        if (!child->Open(source.window, generation, display, initial_editing) ||
            !eligible())
          return {};
        const auto key = child->OpeningKey();
        const std::weak_ptr<winui::PinnedGlanceWindow> weak = child;
        if (!Microsoft::UI::Dispatching::DispatcherQueue::GetForCurrentThread()
                 .TryEnqueue([weak, request_focus] {
                   if (auto window = weak.lock()) {
                     try {
                       window->Show(request_focus);
                     } catch (...) {
                     }
                   }
                 }))
          return {};
        if (!pinned_glance_windows.emplace(generation, child).second ||
            !child->Publish()) {
          pinned_glance_windows.erase(generation);
          return {};
        }
        return key;
      } catch (...) {
        return {};
      }
    },
    [](void* controller,
       PinnedGlanceKey source,
       void* retired_primary_context,
       void** retained_primary_context,
       UiCallbacks callbacks,
       bool right,
       bool sidebar_visible,
       const SpaceStyleDisplay* style,
       PrimaryPlacementApi::Moved moved) -> HWND {
      if (!retained_primary_context)
        return nullptr;
      *retained_primary_context = nullptr;
      std::shared_ptr<AvenWindow> created;
      const auto abandon = [&] {
        // Keep the exact HWND-less UI identity for a later failed-open retry.
        if (created && window == created) {
          *retained_primary_context = callbacks.context;
          created->RetirePinnedBrowser(callbacks.context, nullptr, false);
        }
      };
      try {
        const auto origin = FindPinnedGlance(controller, source);
        const auto previous = window;
        const auto eligible = [&] {
          return pinned_browser_application && launch && origin && previous &&
                 window == previous &&
                 previous->CanReplaceRetiredPrimary(retired_primary_context) &&
                 !pinned_primary_open && !regular_window_application_quitting &&
                 FindPinnedGlance(controller, source) == origin &&
                 IsWindowVisible(source.window) &&
                 IsWindowEnabled(source.window) && !IsIconic(source.window) &&
                 GetForegroundWindow() == source.window && !GetCapture() &&
                 PinnedGlancePopupsClear(source.window) &&
                 !GetWindow(source.window, GW_OWNER);
        };
        if (!eligible() || !callbacks.context ||
            callbacks.context == retired_primary_context ||
            callbacks.context == controller || !callbacks.action ||
            !callbacks.resolve || !callbacks.submit || !callbacks.layout ||
            !callbacks.closed || !callbacks.command_results ||
            !callbacks.command_submit || !moved ||
            (style && !IsChildBackdropStyle(*style)))
          return nullptr;
        *retained_primary_context = retired_primary_context;
        created = std::make_shared<AvenWindow>(callbacks);
        if (!created->UsePinnedBrowserLifetime() || !eligible())
          return nullptr;
        created->PrepareFullRegularWindow({}, right, sidebar_visible, true);
        created->TrackPrimaryPlacement(callbacks.context, moved);
        if (!eligible())
          return nullptr;
        window = created;
        *retained_primary_context = callbacks.context;
        const HWND owner = created->OpenBrowserIsland(nullptr, {}, style);
        if (!owner || window != created ||
            !created->OwnsPinnedRegularRegistration(owner, callbacks.context) ||
            !pinned_browser_application || !launch ||
            regular_window_application_quitting ||
            FindPinnedGlance(controller, source) != origin ||
            !IsWindowVisible(source.window) ||
            !IsWindowEnabled(source.window) || IsIconic(source.window) ||
            GetCapture() || !PinnedGlancePopupsClear(source.window) ||
            GetForegroundWindow() != source.window ||
            GetWindow(owner, GW_OWNER)) {
          abandon();
          return nullptr;
        }
        return owner;
      } catch (...) {
        abandon();
        return nullptr;
      }
    },
};

const PinnedGlanceUiApi pinned_glance_ui_api = {
    kPinnedGlanceUiVersion,
    sizeof(PinnedGlanceUiApi),
    [](HWND owner,
       void* context,
       void (*open)(void*),
       bool enabled,
       const wchar_t* shortcut) {
      try {
        if (!owner || !context ||
            GetWindowThreadProcessId(owner, nullptr) != GetCurrentThreadId())
          return false;
        const auto target = FindPinnedRegularOwner(owner, context);
        return pinned_browser_application && target &&
               target->BindPinnedGlance(owner, context, open, enabled,
                                        shortcut);
      } catch (...) {
        return false;
      }
    },
    [](HWND owner,
       void* owner_context,
       PinnedGlanceCallbacks callbacks,
       const PinnedGlanceDisplay* display,
       bool initial_editing,
       bool request_focus) {
      try {
        if (!owner || !owner_context ||
            GetWindowThreadProcessId(owner, nullptr) != GetCurrentThreadId())
          return PinnedGlanceKey{};
        const auto target = FindPinnedRegularOwner(owner, owner_context);
        if (!pinned_browser_application || !target ||
            (request_focus &&
             !target->CanOpenPinnedRegular(owner, owner_context, false)) ||
            pinned_glance_generation == std::numeric_limits<uint64_t>::max())
          return PinnedGlanceKey{};
        const auto generation = ++pinned_glance_generation;
        auto child = std::make_shared<winui::PinnedGlanceWindow>(
            callbacks,
            [owner, owner_context] {
              const auto current = FindPinnedRegularOwner(owner, owner_context);
              return current &&
                     current->CanOpenPinnedRegular(owner, owner_context, false);
            },
            [](PinnedGlanceKey key) {
              const auto found = pinned_glance_windows.find(key.generation);
              if (found != pinned_glance_windows.end() &&
                  found->second->OpeningKey() == key)
                pinned_glance_windows.erase(found);
            });
        if (!child->Open(owner, generation, display, initial_editing) ||
            FindPinnedRegularOwner(owner, owner_context) != target)
          return PinnedGlanceKey{};
        const auto key = child->OpeningKey();
        const std::weak_ptr<winui::PinnedGlanceWindow> weak = child;
        if (!Microsoft::UI::Dispatching::DispatcherQueue::GetForCurrentThread()
                 .TryEnqueue([weak, request_focus] {
                   if (auto window = weak.lock()) {
                     try {
                       window->Show(request_focus);
                     } catch (...) {
                       // A published native page may already exist. Only its
                       // controller may approve retirement after detaching it.
                     }
                   }
                 }))
          return PinnedGlanceKey{};
        pinned_glance_windows.emplace(generation, child);
        if (!child->Publish()) {
          pinned_glance_windows.erase(generation);
          return PinnedGlanceKey{};
        }
        return key;
      } catch (...) {
        return PinnedGlanceKey{};
      }
    },
    [](void* context, PinnedGlanceKey key, const PinnedGlanceDisplay* display) {
      try {
        const auto child = FindPinnedGlance(context, key);
        return child && child->Update(display);
      } catch (...) {
        return false;
      }
    },
    [](void* context, PinnedGlanceKey key, RECT* bounds) {
      try {
        const auto child = FindPinnedGlance(context, key);
        return child && child->Viewport(bounds);
      } catch (...) {
        return false;
      }
    },
    [](void* context, PinnedGlanceKey key) {
      try {
        const auto child = FindPinnedGlance(context, key);
        return child && child->Edit();
      } catch (...) {
        return false;
      }
    },
    [](void* context, PinnedGlanceKey key) {
      try {
        const auto child = FindPinnedGlance(context, key);
        return child && child->Focus();
      } catch (...) {
        return false;
      }
    },
    [](void* context, PinnedGlanceKey key, uint64_t prompt, bool reload) {
      try {
        const auto child = FindPinnedGlance(context, key);
        return child && child->Prompt(prompt, reload);
      } catch (...) {
        return false;
      }
    },
    [](void* context, PinnedGlanceKey key) {
      try {
        const auto child = FindPinnedGlance(context, key);
        return child && child->Retire();
      } catch (...) {
        return false;
      }
    },
};

bool HasExternalRegularPresentation() {
  if (window && window->hwnd())
    return true;
  return std::ranges::any_of(regular_windows, [](const auto& entry) {
    return entry.second->hwnd() != nullptr;
  });
}

RegularWindowHandle OpenExternalRegular(UiCallbacks callbacks,
                                        bool right,
                                        bool visible,
                                        const SpaceStyleDisplay* style,
                                        PrimaryPlacementApi::Moved moved,
                                        void* admission,
                                        bool (*admit)(void*)) {
  const auto eligible = [&] {
    return external_application_thread == GetCurrentThreadId() &&
           pinned_browser_application && launch &&
           regular_window_application_active &&
           !regular_window_application_quitting &&
           !HasExternalRegularPresentation() && admission && admit &&
           admit(admission);
  };
  if (!eligible() || !callbacks.context || !callbacks.action ||
      !callbacks.resolve || !callbacks.submit || !callbacks.layout ||
      !callbacks.closed || !callbacks.command_results ||
      !callbacks.command_submit || !moved ||
      (style && !IsChildBackdropStyle(*style)))
    return 0;
  try {
    auto child = std::make_shared<AvenWindow>(callbacks);
    if (!child->UsePinnedBrowserLifetime() || !eligible())
      return 0;
    child->PrepareExternalRegularWindow(right, visible);
    child->TrackPrimaryPlacement(callbacks.context, moved);
    if (!child->OpenBrowserIsland(nullptr, {}, style) || !eligible() ||
        GetWindow(child->hwnd(), GW_OWNER))
      return 0;
    const auto handle = NextRegularWindowHandle();
    if (!handle || !regular_windows.emplace(handle, child).second)
      return 0;
    child->ArmRegularCallbacks();
    return handle;
  } catch (...) {
    return 0;
  }
}

bool ActivateExternalRegular(RegularWindowHandle handle, void* context) {
  const auto child = FindRegularChild(handle);
  return child && child->ActivateExternalRegular(context);
}

PinnedGlanceKey OpenExternalGlance(PinnedGlanceCallbacks callbacks,
                                   const PinnedGlanceDisplay* display,
                                   bool editing,
                                   void* admission,
                                   bool (*admit)(void*),
                                   bool (*can_activate)(void*)) {
  const auto eligible = [&] {
    return external_application_thread == GetCurrentThreadId() &&
           pinned_browser_application && launch &&
           regular_window_application_active &&
           !regular_window_application_quitting && admission && admit &&
           admit(admission);
  };
  if (!eligible() || !can_activate || !callbacks.context ||
      pinned_glance_generation == std::numeric_limits<uint64_t>::max())
    return {};
  try {
    const auto generation = ++pinned_glance_generation;
    auto child = std::make_shared<winui::PinnedGlanceWindow>(
        callbacks,
        [context = callbacks.context, can_activate] {
          return can_activate(context);
        },
        [](PinnedGlanceKey key) {
          const auto found = pinned_glance_windows.find(key.generation);
          if (found != pinned_glance_windows.end() &&
              found->second->OpeningKey() == key)
            pinned_glance_windows.erase(found);
        });
    if (!child->Open(nullptr, generation, display, editing, true) ||
        !eligible())
      return {};
    const auto key = child->OpeningKey();
    const std::weak_ptr<winui::PinnedGlanceWindow> weak = child;
    if (!Microsoft::UI::Dispatching::DispatcherQueue::GetForCurrentThread()
             .TryEnqueue([weak] {
               if (const auto child = weak.lock()) {
                 try {
                   child->Show(true);
                 } catch (...) { /* Native owns approved retirement. */
                 }
               }
             }))
      return {};
    pinned_glance_windows.emplace(generation, child);
    if (!child->Publish()) {
      pinned_glance_windows.erase(generation);
      return {};
    }
    return key;
  } catch (...) {
    return {};
  }
}

std::shared_ptr<AvenWindow> FindPinnedQuickViewOwner(HWND owner,
                                                     void* context) {
  const auto candidate = FindPinnedRegularOwner(owner, context);
  return candidate && candidate->OwnsPinnedQuickViewOwner(owner, context)
             ? candidate
             : nullptr;
}

const PinnedQuickViewApi private_hover_quick_view_api = {
    nullptr,
    [](void* context,
       PinnedQuickViewKey key,
       const RECT* source,
       RECT* viewport) {
      try {
        return private_window && private_window->LayoutHoverQuickView(
                                     context, key, source, viewport);
      } catch (...) {
        return false;
      }
    },
    [](void* context, PinnedQuickViewKey key, PinnedQuickViewDisplay display) {
      try {
        return private_window &&
               private_window->UpdateHoverQuickView(context, key, display);
      } catch (...) {
        return false;
      }
    },
    [](void* context, PinnedQuickViewKey key, bool presented) {
      try {
        return private_window &&
               private_window->PromptHoverQuickView(context, key, presented);
      } catch (...) {
        return false;
      }
    },
    [](void* context, PinnedQuickViewKey key) {
      try {
        return private_window &&
               private_window->CloseHoverQuickView(context, key);
      } catch (...) {
        return false;
      }
    },
};
const PinnedQuickViewMotionApi private_hover_motion_api = {
    nullptr,
    [](void* context,
       PinnedQuickViewKey key,
       PinnedQuickViewMotionFrame frame) {
      try {
        return private_window &&
               private_window->FrameHoverQuickView(context, key, frame);
      } catch (...) {
        return false;
      }
    },
    [](void* context, PinnedQuickViewKey key) {
      try {
        return private_window &&
               private_window->SettleHoverQuickView(context, key);
      } catch (...) {
        return false;
      }
    },
};
std::map<HWND, std::unique_ptr<winui::LinkHoverPreview>> hover_previews;
uint64_t hover_preview_generation = 0;
const PinnedLinkHoverApi pinned_link_hover_api = {
    kPinnedLinkHoverVersion,
    sizeof(PinnedLinkHoverApi),
    [](HWND owner,
       void* context,
       PrivateWindowKey private_key,
       const RECT* bounds) {
      if (!owner || !bounds || !IsWindowVisible(owner) ||
          !IsWindowEnabled(owner) || GetForegroundWindow() != owner ||
          IsIconic(owner) ||
          GetWindowThreadProcessId(owner, nullptr) != GetCurrentThreadId())
        return LinkHoverKey{};
      const auto regular =
          private_key.window ? nullptr : FindPinnedRegularOwner(owner, context);
      const auto private_owner =
          private_key.window ? FindPrivateWindow(private_key) : nullptr;
      if ((!regular && !private_owner) ||
          (private_owner && (private_key.window != owner ||
                             !private_owner->OwnsRecentOwner(owner, context))))
        return LinkHoverKey{};
      if (hover_preview_generation == std::numeric_limits<uint64_t>::max())
        return LinkHoverKey{};
      const auto generation = ++hover_preview_generation;
      if (!generation)
        return LinkHoverKey{};
      try {
        auto card = std::make_unique<winui::LinkHoverPreview>();
        if (!card->Open(
                {owner, nullptr, generation}, *bounds,
                private_owner ? ElementTheme::Dark : regular->HoverTheme()))
          return LinkHoverKey{};
        const auto key = card->key();
        hover_previews.emplace(key.window, std::move(card));
        return key;
      } catch (...) {
        return LinkHoverKey{};
      }
    },
    [](LinkHoverKey key,
       const wchar_t* title,
       const wchar_t* error,
       bool loading,
       RECT* viewport) {
      const auto found = hover_previews.find(key.window);
      if (found == hover_previews.end() || found->second->key() != key ||
          GetWindowThreadProcessId(key.window, nullptr) != GetCurrentThreadId())
        return false;
      try {
        return found->second->Update(title, error, loading, viewport);
      } catch (...) {
        return false;
      }
    },
    [](LinkHoverKey key, double opacity, int offset) {
      const auto found = hover_previews.find(key.window);
      if (found == hover_previews.end() || found->second->key() != key)
        return false;
      try {
        return found->second->Frame(opacity, offset);
      } catch (...) {
        return false;
      }
    },
    [](LinkHoverKey key) {
      const auto found = hover_previews.find(key.window);
      if (found == hover_previews.end() || found->second->key() != key ||
          (IsWindow(key.window) &&
           GetWindowThreadProcessId(key.window, nullptr) !=
               GetCurrentThreadId()))
        return false;
      hover_previews.erase(found);
      return true;
    },
    [](HWND owner, void* context, HWND settings, bool editing) {
      const auto target = FindPinnedRegularOwner(owner, context);
      return target &&
             target->AdmitPinnedHover(owner, context, settings, editing);
    },
    [](HWND owner, void* context, LinkHoverSettingsCallbacks callbacks) {
      const auto target = FindPinnedRegularOwner(owner, context);
      return target && target->BindPinnedHover(owner, context, callbacks);
    },
    [](PrivateWindowKey key,
       void* context,
       PinnedQuickViewCallbacks callbacks,
       const RECT* source,
       const POINT* origin) {
      try {
        const auto owner = FindPrivateWindow(key);
        return owner && source ? owner->OpenHoverQuickView(context, callbacks,
                                                           *source, origin)
                               : PinnedQuickViewKey{};
      } catch (...) {
        return PinnedQuickViewKey{};
      }
    },
    &private_hover_quick_view_api,
    &private_hover_motion_api,
};

const PinnedQuickViewApi pinned_quick_view_api = {
    [](HWND owner,
       void* context,
       PinnedQuickViewCallbacks callbacks,
       const RECT* source) {
      try {
        const auto target = FindPinnedQuickViewOwner(owner, context);
        return target ? target->OpenPinnedQuickView(owner, context, callbacks,
                                                    source)
                      : PinnedQuickViewKey{};
      } catch (const hresult_error&) {
        return PinnedQuickViewKey{};
      }
    },
    [](void* context,
       PinnedQuickViewKey key,
       const RECT* source,
       RECT* viewport) {
      try {
        const auto target = FindPinnedQuickViewOwner(key.owner, context);
        return target &&
               target->LayoutPinnedQuickView(context, key, source, viewport);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](void* context, PinnedQuickViewKey key, PinnedQuickViewDisplay display) {
      try {
        const auto target = FindPinnedQuickViewOwner(key.owner, context);
        return target && target->UpdatePinnedQuickView(context, key, display);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](void* context, PinnedQuickViewKey key, bool presented) {
      try {
        const auto target = FindPinnedQuickViewOwner(key.owner, context);
        return target && target->PromptPinnedQuickView(context, key, presented);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](void* context, PinnedQuickViewKey key) {
      try {
        const auto target = FindPinnedQuickViewOwner(key.owner, context);
        return target && target->ClosePinnedQuickView(context, key);
      } catch (const hresult_error&) {
        return false;
      }
    },
};

const PinnedQuickViewMotionApi pinned_quick_view_motion_api = {
    [](HWND owner,
       void* context,
       PinnedQuickViewCallbacks callbacks,
       const RECT* source,
       const POINT* origin) {
      try {
        const auto target = FindPinnedQuickViewOwner(owner, context);
        return target ? target->OpenPinnedQuickView(owner, context, callbacks,
                                                    source, true, origin)
                      : PinnedQuickViewKey{};
      } catch (...) {
        return PinnedQuickViewKey{};
      }
    },
    [](void* context,
       PinnedQuickViewKey key,
       PinnedQuickViewMotionFrame frame) {
      try {
        const auto target = FindPinnedQuickViewOwner(key.owner, context);
        return target && target->FramePinnedQuickView(context, key, frame);
      } catch (...) {
        return false;
      }
    },
    [](void* context, PinnedQuickViewKey key) {
      try {
        const auto target = FindPinnedQuickViewOwner(key.owner, context);
        return target && target->SettlePinnedQuickViewMotion(context, key);
      } catch (...) {
        return false;
      }
    },
};

static_assert(sizeof(void*) != 8 || (sizeof(SplitResizeApi) == 40 &&
                                     sizeof(SplitResizeCallbacks) == 48 &&
                                     sizeof(SplitResizeDisplay) == 48));
const SplitResizeApi split_resize_api = {
    kSplitResizeApiVersion,
    sizeof(SplitResizeApi),
    [](HWND owner, void* context, SplitResizeCallbacks callbacks) {
      try {
        if (private_window && private_window->key().window == owner) {
          const auto key = private_window->key();
          const auto target = FindPrivateWindow(key);
          return target && target->BindSplitResize(key, context, callbacks);
        }
        const auto target = FindPinnedRegularOwner(owner, context);
        return target &&
               target->BindPinnedSplitResize(owner, context, callbacks);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner,
       void* context,
       uint64_t generation,
       const SplitResizeDisplay* records,
       size_t count) {
      if ((count && !records) || count > 4)
        return false;
      try {
        if (private_window && private_window->key().window == owner) {
          const auto key = private_window->key();
          const auto target = FindPrivateWindow(key);
          return target && target->UpdateSplitResize(key, context, generation,
                                                     std::span(records, count));
        }
        const auto target = FindPinnedRegularOwner(owner, context);
        return target && target->UpdatePinnedSplitResize(
                             context, generation, std::span(records, count));
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner,
       void* context,
       uint64_t serial,
       HWND capture,
       bool released) {
      try {
        if (private_window && private_window->key().window == owner) {
          const auto key = private_window->key();
          const auto target = FindPrivateWindow(key);
          return target && target->CaptureSplitResize(key, context, serial,
                                                      capture, released);
        }
        const auto target = FindPinnedRegularOwner(owner, context);
        return target && target->PinnedSplitResizeCaptured(context, serial,
                                                           capture, released);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner, void* context, uint64_t serial) {
      try {
        if (private_window && private_window->key().window == owner) {
          const auto key = private_window->key();
          const auto target = FindPrivateWindow(key);
          return target && target->InvalidateSplitResize(key, context, serial);
        }
        const auto target = FindPinnedRegularOwner(owner, context);
        return target && target->InvalidatePinnedSplitResize(context, serial);
      } catch (const hresult_error&) {
        return false;
      }
    },
};

const TabWindowDragApi tab_window_drag_api = {
    kTabWindowDragApiVersion,
    sizeof(TabWindowDragApi),
    [](HWND owner, void* context, TabWindowDragCallbacks callbacks) {
      const auto target = FindPinnedRegularOwner(owner, context);
      return target && target->BindTabWindowDrag(owner, context, callbacks);
    },
    [](HWND owner,
       void* context,
       uint64_t serial,
       HWND capture,
       bool released) {
      const auto target = FindPinnedRegularOwner(owner, context);
      return target &&
             target->TabWindowDragCaptured(context, serial, capture, released);
    },
    [](HWND owner,
       void* context,
       uint64_t serial,
       const TabWindowDragSnapshot* snapshot) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target && target->TabWindowSnapshot(context, serial, snapshot);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner, void* context, uint64_t serial) {
      const auto target = FindPinnedRegularOwner(owner, context);
      return target && target->InvalidateTabWindowDrag(context, serial);
    },
    [](HWND owner, void* context, POINT point, TabWindowDropTarget* output) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target && target->PickTabWindowDrop(context, point, output);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner,
       void* context,
       HWND source,
       void* source_context,
       uint64_t serial,
       const RECT* cue) {
      const auto target = FindPinnedRegularOwner(owner, context);
      if (!target)
        return false;
      if (cue) {
        const auto origin = FindPinnedRegularOwner(source, source_context);
        if (!origin || !origin->TabWindowDragCaptured(source_context, serial,
                                                      GetCapture(), false))
          return false;
      }
      return target->PresentTabWindowCue(context, source, source_context,
                                         serial, cue);
    },
    [](HWND source,
       void* source_context,
       uint64_t serial,
       UiCallbacks callbacks,
       bool right,
       bool visible,
       const SpaceStyleDisplay* style,
       const RECT* normal_frame,
       PrimaryPlacementApi::Moved moved) -> RegularWindowHandle {
      const auto owner = FindPinnedRegularOwner(source, source_context);
      if (!pinned_browser_application || !launch || !owner ||
          !owner->CanOpenPinnedRegular(source, source_context, false) ||
          !(serial ? owner->TabWindowDragCaptured(source_context, serial,
                                                  nullptr, true)
                   : owner->TabWindowMenuIdle()) ||
          !callbacks.context || callbacks.context == source_context ||
          !callbacks.action || !callbacks.resolve || !callbacks.submit ||
          !callbacks.layout || !callbacks.closed ||
          !callbacks.command_results || !callbacks.command_submit || !moved ||
          (style && !IsChildBackdropStyle(*style)))
        return 0;
      const auto frame = normal_frame
                             ? std::optional(*normal_frame)
                             : AvenWindow::NewRegularWindowFrame(source);
      if (frame && (IsRectEmpty(&*frame) || !FitPrimaryFrame(*frame, 0)))
        return 0;
      try {
        auto child = std::make_shared<AvenWindow>(callbacks);
        if (!child->UsePinnedBrowserLifetime())
          return 0;
        child->PrepareDetachedWindow(owner, right, visible);
        child->TrackPrimaryPlacement(callbacks.context, moved);
        const HWND hwnd = child->OpenBrowserIsland(source, frame, style);
        if (!hwnd || GetWindow(hwnd, GW_OWNER) ||
            (GetWindowLongPtrW(hwnd, GWL_STYLE) & WS_CHILD)) {
          child->Close();
          return 0;
        }
        const auto handle = NextRegularWindowHandle();
        if (!handle || !regular_windows.emplace(handle, child).second) {
          child->Close();
          return 0;
        }
        child->ArmRegularCallbacks();
        return handle;
      } catch (const hresult_error&) {
        return 0;
      }
    },
};

const PinnedSplitDropApi pinned_split_drop_api = {
    kPinnedSplitDropApiVersion,
    static_cast<uint32_t>(sizeof(PinnedSplitDropApi)),
    [](HWND owner,
       void* context,
       PreviewPinnedSplitDrop preview,
       CommitPinnedSplitDrop commit,
       CancelPinnedSplitDrop cancel) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target && target->BindPinnedSplitDrop(owner, context, preview,
                                                     commit, cancel);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner,
       void* context,
       uint64_t serial,
       HWND capture,
       bool released) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target && target->OwnsSplitDropCapture(owner, context, serial,
                                                      capture, released);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner,
       void* context,
       ReadPinnedSplitDragSource source,
       PreparePinnedSplitSidebarDrop prepare) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target &&
               target->BindPinnedSplitSidebar(owner, context, source, prepare);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner, uint64_t generation, PrivateSplitCallbacks callbacks) {
      try {
        const auto child = FindPrivateWindow({owner, generation});
        if (!child)
          return false;
        const auto ghost = std::make_shared<SidebarDragGhost>(owner);
        return child->BindSplit(
            {owner, generation}, callbacks,
            [owner, ghost](
                const FrameworkElement& origin, const FrameworkElement& face,
                Windows::Foundation::Point offset, const FrameworkElement& cues,
                std::optional<Windows::Foundation::Rect> bounds,
                const Button& source, uint32_t pointer, uint64_t serial) {
              HWND site = GetCapture();
              if (!site || !IsChild(owner, site))
                return false;
              while (site && GetParent(site) != owner)
                site = GetParent(site);
              const auto xaml = origin ? origin.XamlRoot() : nullptr;
              const auto root =
                  xaml ? xaml.Content().try_as<FrameworkElement>() : nullptr;
              return site && root &&
                     ghost->Present(origin, root, face, offset, cues, bounds,
                                    site, source, pointer, serial);
            },
            [ghost] { ghost->Close(); });
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner,
       uint64_t generation,
       void* context,
       const SidebarRowDisplay* rows,
       size_t count,
       const PinnedSidebarTarget* targets,
       size_t target_count,
       const PinnedSplitPaneDisplay* panes,
       size_t pane_count) {
      try {
        if ((count && !rows) || (target_count && !targets) ||
            (pane_count && !panes) || pane_count > 4)
          return false;
        const auto child = FindPrivateWindow({owner, generation});
        return child && child->UpdateSplit({owner, generation}, context,
                                           std::span(rows, count),
                                           std::span(targets, target_count),
                                           std::span(panes, pane_count));
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner, uint64_t generation, void* context, const char* id) {
      try {
        const auto child = FindPrivateWindow({owner, generation});
        return child && child->HoverSplit({owner, generation}, context, id);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner,
       uint64_t generation,
       void* context,
       uint64_t serial,
       HWND capture,
       bool released) {
      try {
        const auto child = FindPrivateWindow({owner, generation});
        return child && child->CaptureSplit({owner, generation}, context,
                                            serial, capture, released);
      } catch (const hresult_error&) {
        return false;
      }
    }};

const PinnedSplitApi pinned_split_api = {
    [](HWND owner,
       void* context,
       QueryPinnedSplit query,
       PreparePinnedSplit prepare,
       CommitPinnedSplit commit) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target &&
               target->BindPinnedSplit(owner, context, query, prepare, commit);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner, void* context) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target && target->CanUsePinnedSplit(owner, context);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner,
       void* context,
       const PinnedSplitPaneDisplay* panes,
       size_t count) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target &&
               target->UpdatePinnedSplit(owner, context, panes, count);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner, void* context, const char* pane) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target && target->HoverPinnedSplit(owner, context, pane);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner, void* context) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target && target->HidePinnedSplit(owner, context);
      } catch (const hresult_error&) {
        return false;
      }
    }};

const PinnedRecentTabsApi pinned_recent_tabs_api = {
    [](HWND owner, void* context) {
      try {
        if (const auto target = FindPinnedRegularOwner(owner, context))
          return target->CanOpenPinnedRecentTabs(owner, context);
        return private_window &&
               private_window->CanOpenPinnedRecentTabs(owner, context);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner, void* context, PinnedRecentTabsActionCallback action) {
      try {
        if (const auto target = FindPinnedRegularOwner(owner, context))
          return target->OpenPinnedRecentTabs(owner, context, action);
        if (const auto child = private_window)
          return child->OpenPinnedRecentTabs(owner, context, action);
      } catch (const hresult_error&) {
      }
      return PinnedRecentTabsKey{};
    },
    [](void* context,
       PinnedRecentTabsKey key,
       const RecentTabDisplay* rows,
       size_t count) {
      try {
        if (const auto target = FindPinnedRegularOwner(key.owner, context))
          return target->UpdatePinnedRecentTabs(context, key, rows, count);
        return private_window &&
               private_window->OwnsRecentOwner(key.owner, context) &&
               private_window->UpdatePinnedRecentTabs(context, key, rows,
                                                      count);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](void* context,
       PinnedRecentTabsKey key,
       void* focus_context,
       PinnedRecentTabsFocusCallback can_restore) {
      try {
        if (const auto target = FindPinnedRegularOwner(key.owner, context))
          return target->ClosePinnedRecentTabs(context, key, focus_context,
                                               can_restore);
        const auto child = private_window;
        return child && child->OwnsRecentOwner(key.owner, context) &&
               child->ClosePinnedRecentTabs(context, key, focus_context,
                                            can_restore);
      } catch (const hresult_error&) {
        return false;
      }
    },
};

std::shared_ptr<AvenWindow> FindPinnedLibraryOwner(HWND owner, void* context) {
  const auto candidate = FindPinnedRegularOwner(owner, context);
  return candidate && candidate->OwnsPinnedLibrary(owner, context) ? candidate
                                                                   : nullptr;
}

std::shared_ptr<winui::PrivateWindow> FindPinnedPrivateLibraryOwner(
    HWND owner,
    void* context) {
  return private_window && private_window->OwnsRecentOwner(owner, context)
             ? private_window
             : nullptr;
}

const DeviceCaptureApi device_capture_api = {
    1, sizeof(DeviceCaptureApi),
    [](HWND owner,
       void* context,
       const DeviceCaptureDisplay* rows,
       size_t count,
       DeviceCaptureCallback action) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target &&
               target->UpdateCaptures(owner, context, rows, count, action);
      } catch (...) {
        return false;
      }
    },
    [](HWND owner, void* context) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target && target->PrepareCaptureSelection(owner, context);
      } catch (...) {
        return false;
      }
    }};

const SidebarFaviconsApi sidebar_favicons_api = {
    kSidebarFaviconsVersion, sizeof(SidebarFaviconsApi),
    [](HWND owner,
       void* context,
       const SidebarFaviconDisplay* rows,
       size_t count) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target && target->UpdateFavicons(owner, context, rows, count);
      } catch (...) {
        return false;
      }
    },
    [](PrivateWindowKey key, const SidebarFaviconDisplay* rows, size_t count) {
      try {
        const auto target = private_window;
        return key.window && key.generation && target && target->key() == key &&
               GetWindowThreadProcessId(key.window, nullptr) ==
                   GetCurrentThreadId() &&
               (!count || rows) && target->SetFavicons(key, {rows, count});
      } catch (...) {
        return false;
      }
    }};

const CommandPresentationApi command_presentation_api = {
    kCommandPresentationVersion, sizeof(CommandPresentationApi),
    [](HWND owner,
       void* context,
       const CommandPresentationCallbacks& callbacks) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target &&
               target->BindCommandPresentation(owner, context, callbacks);
      } catch (...) {
        return false;
      }
    },
    [](PrivateWindowKey key, const CommandPresentationCallbacks& callbacks) {
      try {
        const auto target = FindPrivateWindow(key);
        return key.window && key.generation && target &&
               GetWindowThreadProcessId(key.window, nullptr) ==
                   GetCurrentThreadId() &&
               target->BindCommandPresentation(key, callbacks);
      } catch (...) {
        return false;
      }
    },
    [](HWND owner, void* context, uint64_t ticket, uint32_t key, bool repeat) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target &&
               target->TryFrequentShortcut(owner, context, ticket, key, repeat);
      } catch (...) {
        return false;
      }
    }};

const ArchiveTools archive_tools = {
    1, sizeof(ArchiveTools),
    [](HWND owner, void* context, ClearArchiveMenuCallback clear) {
      try {
        const auto target = FindPinnedLibraryOwner(owner, context);
        return target && target->BindClearArchive(owner, context, clear);
      } catch (...) {
        return false;
      }
    },
    [](void* token) { EndPrompt(token, false); },
    [](HWND owner,
       void* context,
       const ArchiveRowDisplay* rows,
       const SidebarFaviconDisplay* icons,
       const double* closed,
       size_t count,
       const wchar_t* message,
       bool restoring) {
      try {
        const auto target = FindPinnedLibraryOwner(owner, context);
        if (!target || (count && (!rows || !icons || !closed)) || !message ||
            !target->CanPresentPinnedLibrary(owner, context))
          return false;
        target->UpdateArchive(rows, count, message, restoring, icons, closed);
        return true;
      } catch (...) {
        return false;
      }
    }};

const FolioLinksApi folio_links_api = {
    [](HWND owner, void* context, FolioLinkActions actions) {
      try {
        auto target = FindPinnedLibraryOwner(owner, context);
        return target && target->BindFolioLinks(actions);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner,
       void* context,
       uint64_t id,
       const uint8_t* bytes,
       size_t length) {
      try {
        if (auto target = FindPinnedRegularOwner(owner, context))
          target->FinishFolioLink(id, bytes, length);
      } catch (const hresult_error&) {
      }
    },
};

const FolioTabsApi folio_tabs_api = {
    [](HWND owner, void* context, FolioTabsChanged changed) {
      try {
        auto target = FindPinnedLibraryOwner(owner, context);
        return target && target->BindFolioTabs(changed);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner, void* context, const FolioTabDisplay* rows, size_t count) {
      try {
        auto target = FindPinnedRegularOwner(owner, context);
        return target && target->UpdateFolioTabs(rows, count);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner, void* context, FolioTabAction action, const char* id) {
      try {
        auto target = FindPinnedLibraryOwner(owner, context);
        return target && target->RunFolioTab(action, id);
      } catch (const hresult_error&) {
        return false;
      }
    },
};

const FolioLibraryApi folio_library_api = {
    [](HWND owner, void* context, HMODULE module, FolioOwner resolve) {
      try {
        const auto target = FindPinnedLibraryOwner(owner, context);
        return target && target->BindFolios(owner, context, module, resolve);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner, void* context) {
      try {
        const auto target = FindPinnedRegularOwner(owner, context);
        return target && target->FlushFolios();
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner, void* context, bool active) {
      try {
        if (const auto target = FindPinnedLibraryOwner(owner, context))
          target->ActivateFolios(active);
      } catch (const hresult_error& error) {
        OutputDebugStringW(error.message().c_str());
      }
    },
};

const PinnedLibraryApi pinned_library_api = {
    [](HWND owner,
       void* context,
       ArchiveActionCallback archive,
       DownloadLibraryCallback downloads,
       LibrarySectionCallback section,
       PinnedLibraryActivation activation) {
      try {
        const auto target = FindPinnedLibraryOwner(owner, context);
        if (target)
          return target->BindPinnedLibrary(owner, context, archive, downloads,
                                           section, activation);
        const auto child = FindPinnedPrivateLibraryOwner(owner, context);
        return child &&
               child->BindPinnedLibrary(owner, context, archive, downloads,
                                        section, activation);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner, void* context, bool available) {
      try {
        const auto target = FindPinnedLibraryOwner(owner, context);
        if (!target) {
          const auto child = FindPinnedPrivateLibraryOwner(owner, context);
          if (!child)
            return false;
          child->SetDownloadLibraryAvailable(available);
          return true;
        }
        target->SetDownloadLibraryAvailable(available);
        return true;
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner, void* context, LibrarySection section) {
      try {
        const auto target = FindPinnedLibraryOwner(owner, context);
        if (!target) {
          const auto child = FindPinnedPrivateLibraryOwner(owner, context);
          if (!child || !child->CanPresentPinnedLibrary(owner, context) ||
              (section != LibrarySection::kDownloads &&
               section != LibrarySection::kMedia) ||
              (section == LibrarySection::kMedia &&
               !(child->MediaLibraryBound() || child->MediaPanelBound())))
            return false;
          return child->OpenDownloadLibrary(section);
        }
        if (!target->CanPresentPinnedLibrary(owner, context) ||
            (section != LibrarySection::kArchive &&
             section != LibrarySection::kDownloads &&
             section != LibrarySection::kMedia &&
             section != LibrarySection::kFolios &&
             section != LibrarySection::kSpaces) ||
            (section == LibrarySection::kFolios &&
             !target->CanPresentFolios()) ||
            (section == LibrarySection::kMedia &&
             !(target->MediaLibraryBound() || target->MediaPanelBound())) ||
            (section == LibrarySection::kSpaces &&
             !target->SpacesManagerBound()))
          return false;
        return target->OpenLibrarySection(section);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner,
       void* context,
       LibrarySection section,
       const wchar_t* query) {
      try {
        const auto target = FindPinnedLibraryOwner(owner, context);
        if (!target) {
          const auto child = FindPinnedPrivateLibraryOwner(owner, context);
          if (!child || !query ||
              !child->CanPresentPinnedLibrary(owner, context) ||
              (section != LibrarySection::kDownloads &&
               section != LibrarySection::kMedia) ||
              (section == LibrarySection::kMedia &&
               !(child->MediaLibraryBound() || child->MediaPanelBound())))
            return false;
          return child->SelectLibrarySection(section, query);
        }
        if (section == LibrarySection::kDownloads &&
            GetForegroundWindow() != owner)
          return target->UpdateBackgroundDownloadsQuery(owner, context, query);
        if (!query ||
            (section != LibrarySection::kArchive &&
             section != LibrarySection::kDownloads &&
             section != LibrarySection::kMedia &&
             section != LibrarySection::kFolios &&
             section != LibrarySection::kSpaces) ||
            (section == LibrarySection::kFolios &&
             !target->CanPresentFolios()) ||
            (section == LibrarySection::kMedia &&
             !(target->MediaLibraryBound() || target->MediaPanelBound())) ||
            (section == LibrarySection::kSpaces &&
             !target->SpacesManagerBound()) ||
            !target->CanPresentPinnedLibrary(owner, context))
          return false;
        target->SelectLibrarySection(section, query);
        return true;
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner, void* context, bool focus_empty) {
      try {
        const auto target = FindPinnedLibraryOwner(owner, context);
        if (!target) {
          const auto child = FindPinnedPrivateLibraryOwner(owner, context);
          if (!child)
            return false;
          child->CloseLibrary(focus_empty &&
                              child->CanPresentPinnedLibrary(owner, context));
          return true;
        }
        target->CloseLibrary(focus_empty &&
                             target->CanPresentPinnedLibrary(owner, context));
        return true;
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner,
       void* context,
       const ArchiveRowDisplay* rows,
       size_t count,
       const wchar_t* message,
       bool restoring) {
      try {
        const auto target = FindPinnedLibraryOwner(owner, context);
        if (!target || (!rows && count) || !message ||
            !target->CanPresentPinnedLibrary(owner, context))
          return false;
        target->UpdateArchive(rows, count, message, restoring);
        return true;
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner,
       void* context,
       const CompletedDownloadDisplay* rows,
       const uint64_t* tokens,
       const double* started,
       size_t count,
       const wchar_t* message,
       bool more) {
      try {
        const auto target = FindPinnedLibraryOwner(owner, context);
        if (!target || (count && (!rows || !tokens || !started)) || !message ||
            !target->CanPresentPinnedLibrary(owner, context))
          return false;
        target->UpdateDownloadLibrary(rows, count, message, more, tokens,
                                      started);
        return true;
      } catch (const hresult_error&) {
        return false;
      }
    },
};

const PinnedMediaLibraryApi pinned_media_library_api = {
    [](HWND owner, void* context, MediaLibraryCallback action) {
      try {
        const auto target = FindPinnedLibraryOwner(owner, context);
        if (target)
          return target->BindMediaLibrary(owner, context, action);
        const auto child = FindPinnedPrivateLibraryOwner(owner, context);
        return child && child->BindMediaLibrary(owner, context, action);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner,
       void* context,
       LibrarySection section,
       const MediaLibraryRow* rows,
       size_t count,
       const MediaLibraryProfile* profiles,
       size_t profile_count,
       const wchar_t* kind,
       int32_t state,
       const wchar_t* message,
       bool more) {
      try {
        const auto target = FindPinnedLibraryOwner(owner, context);
        if (!target) {
          const auto child = FindPinnedPrivateLibraryOwner(owner, context);
          if (!child || !child->MediaLibraryBound() ||
              !child->CanPresentPinnedLibrary(owner, context) ||
              profile_count ||
              (section != LibrarySection::kMedia &&
               section != LibrarySection::kDownloads) ||
              (!rows && count) || !kind || !message)
            return false;
          child->UpdateMediaLibrary(section, rows, count, nullptr, 0, kind,
                                    state, message, more);
          return true;
        }
        if (!target->MediaLibraryBound() ||
            !target->CanPresentPinnedLibrary(owner, context) ||
            (section != LibrarySection::kMedia &&
             section != LibrarySection::kDownloads) ||
            (!rows && count) || (!profiles && profile_count) || !kind ||
            !message)
          return false;
        target->UpdateMediaLibrary(section, rows, count, profiles,
                                   profile_count, kind, state, message, more);
        return true;
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner,
       void* context,
       uint64_t token,
       MediaPreviewState state,
       const wchar_t* name,
       const wchar_t* detail,
       const wchar_t* mime,
       IStream* stream,
       bool thumbnail) {
      try {
        const auto target = FindPinnedLibraryOwner(owner, context);
        const auto child = FindPinnedPrivateLibraryOwner(owner, context);
        if ((!target && !child) ||
            (target && (!target->MediaLibraryBound() ||
                        !target->CanPresentPinnedLibrary(owner, context))) ||
            (child && (!child->MediaLibraryBound() ||
                       !child->CanPresentPinnedLibrary(owner, context))) ||
            state < MediaPreviewState::kNone ||
            state > MediaPreviewState::kIncomplete ||
            (!token &&
             (state != MediaPreviewState::kNone || stream || thumbnail)) ||
            ((state == MediaPreviewState::kFile) != (stream != nullptr)) ||
            (thumbnail && state != MediaPreviewState::kFile) || !name ||
            !detail || !mime)
          return false;
        if (target)
          target->PreviewMediaLibrary(token, state, name, detail, mime, stream,
                                      thumbnail);
        else
          child->PreviewMediaLibrary(token, state, name, detail, mime, stream,
                                     thumbnail);
        return true;
      } catch (const hresult_error&) {
        return false;
      }
    },
};

const SidebarSelectionApi sidebar_selection_api = {
    1,
    sizeof(SidebarSelectionApi),
    [](HWND owner, void* context, SidebarSelectionCallback callback) {
      try {
        const auto target = FindPinnedLibraryOwner(owner, context);
        return target && target->SpacesManagerBound() &&
               target->BindSidebarSelection(context, callback);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner, void* context) {
      try {
        const auto target = FindPinnedLibraryOwner(owner, context);
        return target && target->SpacesManagerBound() &&
               target->CloseSidebarSelection();
      } catch (const hresult_error&) {
        // Never fall through to closing a different tab.
        return true;
      }
    },
};

const SpacesManagerApi spaces_manager_api = {
    kSpacesManagerVersion,
    sizeof(SpacesManagerApi),
    [](HWND owner,
       void* context,
       SpacesManagerCallback action,
       SpacesManagerCommitStyle save) {
      try {
        const auto target = FindPinnedLibraryOwner(owner, context);
        return target &&
               target->BindSpacesManager(owner, context, action, save);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner,
       void* context,
       const SpacesManagerColumn* columns,
       size_t count,
       const SpacesManagerProfile* profiles,
       size_t profile_count,
       const SpacesManagerProtectionState& protection,
       const SpacesManagerResult& result,
       const wchar_t* status) {
      try {
        const auto target = FindPinnedLibraryOwner(owner, context);
        if (!target || !target->SpacesManagerBound() || (!columns && count) ||
            (!profiles && profile_count) || !status)
          return false;
        for (size_t index = 0; index < count; ++index) {
          const auto& column = columns[index];
          if (!column.id || !*column.id || !column.profile_id || !column.name ||
              !column.symbol || !column.profile_name || !column.tint ||
              (!column.rows && column.row_count) ||
              (!column.favicons && column.favicon_count) ||
              (column.locked && (column.row_count || column.favicon_count)))
            return false;
          for (size_t row = 0; row < column.row_count; ++row) {
            const auto& display = column.rows[row].display;
            if (!display.id || !display.title || !display.icon ||
                (!display.split_panes && display.split_pane_count) ||
                display.split_pane_count > 4)
              return false;
            for (size_t pane = 0; pane < display.split_pane_count; ++pane)
              if (!display.split_panes[pane].id ||
                  !display.split_panes[pane].title)
                return false;
          }
        }
        return target->UpdateSpacesManager(columns, count, profiles,
                                           profile_count, protection, result,
                                           status);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner, void* context, uint64_t request) {
      try {
        const auto target = FindPinnedLibraryOwner(owner, context);
        return target && target->SpacesManagerBound() &&
               target->CanInvokeSpacesManager(request);
      } catch (const hresult_error&) {
        return false;
      }
    },
};

const MediaPanelApi media_panel_api = {
    [](HWND owner, void* context, MediaPanelCallback action) {
      try {
        if (const auto target = FindPinnedLibraryOwner(owner, context))
          return target->BindMediaPanel(owner, context, action);
        const auto child = FindPinnedPrivateLibraryOwner(owner, context);
        return child && child->BindMediaPanel(owner, context, action);
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner,
       void* context,
       const MediaPanelRow* rows,
       size_t count,
       bool loading,
       bool paused,
       bool has_clipboard_entries,
       bool private_window,
       const wchar_t* notice) {
      try {
        if ((!rows && count) || !notice)
          return false;
        for (size_t i = 0; i < count; ++i)
          if (!rows[i].token || !rows[i].title || !rows[i].source ||
              !rows[i].kind)
            return false;
        if (const auto target = FindPinnedLibraryOwner(owner, context)) {
          if (!target->MediaPanelBound())
            return false;
          target->UpdateMediaPanel(rows, count, loading, paused,
                                   has_clipboard_entries, private_window,
                                   notice);
          return true;
        }
        const auto child = FindPinnedPrivateLibraryOwner(owner, context);
        if (!child || !child->MediaPanelBound())
          return false;
        child->UpdateMediaPanel(rows, count, loading, paused,
                                has_clipboard_entries, true, notice);
        return true;
      } catch (const hresult_error&) {
        return false;
      }
    },
    [](HWND owner,
       void* context,
       uint64_t token,
       MediaPreviewState state,
       const wchar_t* name,
       const wchar_t* detail,
       const wchar_t* mime,
       IStream* stream,
       bool thumbnail,
       bool immediate) {
      try {
        if (!name || !detail || !mime || state < MediaPreviewState::kNone ||
            state > MediaPreviewState::kIncomplete ||
            ((state == MediaPreviewState::kFile) != (stream != nullptr)) ||
            (thumbnail && state != MediaPreviewState::kFile) ||
            (!token && state != MediaPreviewState::kNone))
          return false;
        if (const auto target = FindPinnedLibraryOwner(owner, context)) {
          if (!target->MediaPanelBound())
            return false;
          return target->PreviewMediaPanel(token, state, name, detail, mime,
                                           stream, thumbnail, immediate);
        }
        const auto child = FindPinnedPrivateLibraryOwner(owner, context);
        if (!child || !child->MediaPanelBound())
          return false;
        return child->PreviewMediaPanel(token, state, name, detail, mime,
                                        stream, thumbnail, immediate);
      } catch (const hresult_error&) {
        return false;
      }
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

extern "C" __declspec(dllexport) bool AvenShowPrompt1(
    aven::ShortcutRouteKey source,
    aven::PromptKind kind,
    const wchar_t* title,
    const wchar_t* message,
    size_t count,
    const wchar_t* origin,
    const wchar_t* initial,
    size_t length,
    const wchar_t* accept,
    const wchar_t* cancel,
    bool suppress,
    void* token,
    aven::PromptReply reply) {
  return aven::ShowPrompt(source, kind, title, message, count, origin, initial,
                          length, accept, cancel, suppress, token, reply);
}
extern "C" __declspec(dllexport) bool AvenPromptKey1(HWND foreground,
                                                     unsigned key) {
  return aven::HandlePromptKey(foreground, key);
}
extern "C" __declspec(dllexport) void AvenEndPrompt1(void* token,
                                                     bool approved) {
  aven::EndPrompt(token, approved);
}

extern "C" __declspec(dllexport) const aven::UiApi* AvenGetUiApi11() {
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

extern "C" __declspec(dllexport) const aven::PinnedFolderDropApi*
AvenGetPinnedFolderDropApi1() {
  static const aven::PinnedFolderDropApi api{
      aven::kPinnedFolderDropVersion, sizeof(aven::PinnedFolderDropApi),
      [](HWND owner, void* context, aven::PreparePinnedFolderDrop prepare) {
        try {
          const auto target = aven::FindPinnedRegularOwner(owner, context);
          return target && target->BindFolderDrop(owner, context, prepare);
        } catch (...) {
          return false;
        }
      }};
  return &api;
}

extern "C" __declspec(dllexport) const aven::PinnedFolderApi*
AvenGetPinnedFolderApi1() {
  static const aven::PinnedFolderApi api = {
      aven::kPinnedFolderVersion,
      sizeof(aven::PinnedFolderApi),
      [](HWND owner, const aven::PinnedFolderCallbacks& callbacks) -> bool {
        try {
          const auto target =
              aven::FindPinnedRegularOwner(owner, callbacks.context);
          return target && target->BindFolder(owner, callbacks);
        } catch (...) {
          return false;
        }
      },
      [](HWND owner, void* context, const char* folder, uint64_t ticket,
         uint64_t session) -> bool {
        try {
          const auto target = aven::FindPinnedRegularOwner(owner, context);
          return target && target->FolderCanPresent(owner, context, folder,
                                                    ticket, session);
        } catch (...) {
          return false;
        }
      },
      [](HWND owner, void* context, uint64_t session) -> bool {
        try {
          const auto target = aven::FindPinnedRegularOwner(owner, context);
          return target && target->FolderCanInvoke(owner, context, session);
        } catch (...) {
          return false;
        }
      },
      [](HWND owner, void* context, uint64_t token) -> bool {
        try {
          const auto target = aven::FindPinnedRegularOwner(owner, context);
          return target && target->FolderRetire(owner, context, token);
        } catch (...) {
          return false;
        }
      },
      [](HWND owner, void* context, uint64_t old, uint64_t replacement,
         const aven::PinnedFolderRow* rows, size_t count) -> bool {
        try {
          if (count && !rows)
            return false;
          const auto target = aven::FindPinnedRegularOwner(owner, context);
          return target && target->FolderRefresh(owner, context, old,
                                                 replacement, {rows, count});
        } catch (...) {
          return false;
        }
      }};
  return &api;
}

extern "C" __declspec(dllexport) bool AvenCanInvokePinnedReturn1(
    HWND owner,
    void* context) {
  try {
    const auto target = aven::FindPinnedRegularOwner(owner, context);
    return target && target->CanInvokePinnedReturn(owner, context);
  } catch (const winrt::hresult_error&) {
    return false;
  }
}

extern "C" __declspec(dllexport) void AvenUpdatePinnedReturn1(
    HWND owner,
    const aven::PinnedReturnDisplay* rows,
    size_t count,
    void* context,
    aven::RequestPinnedReturn request) {
  const auto target = aven::FindPinnedRegularOwner(owner, context);
  if (target && (!count || rows) && request)
    target->UpdatePinnedReturns(owner, {rows, count}, context, request);
}

extern "C" __declspec(dllexport) const aven::PageActionsApi*
AvenGetPageActionsApi1() {
  return &aven::page_actions_api;
}

extern "C" __declspec(dllexport) const aven::PinnedPageActionsApi*
AvenGetPinnedPageActionsApi1() {
  return &aven::pinned_page_actions_api;
}

extern "C" __declspec(dllexport) bool AvenSetPinnedReader2(
    HWND owner,
    void* context,
    const aven::ReaderDisplay* data,
    const aven::ReaderBlockDisplay* blocks) {
  try {
    const auto target = aven::FindPinnedRegularOwner(owner, context);
    return target && data &&
           target->SetPinnedReaderContent(owner, context, *data, blocks);
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenSetPrivateReader1(
    HWND owner,
    uint64_t generation,
    void* context,
    const aven::ReaderDisplay* data,
    const aven::ReaderBlockDisplay* blocks) {
  try {
    const auto child = aven::FindPrivateWindow({owner, generation});
    return child && data && child->OwnsRecentOwner(owner, context) &&
           child->SetReader(*data, blocks);
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenWindowRelease2(
    HWND owner,
    void* context,
    const wchar_t* version,
    const wchar_t* engine,
    const aven::ReleaseBlockDisplay* blocks,
    size_t count,
    bool first_delivery,
    aven::OpenReleaseLink open) {
  try {
    auto target = aven::FindPinnedRegularOwner(owner, context);
    return target &&
           target->PublishRelease(owner, context, version, engine, blocks,
                                  count, first_delivery, open);
  } catch (...) {
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenWindowUpdateReady1(
    HWND owner,
    void* context,
    const aven::UpdateReadyDisplay& display,
    aven::UpdateReadyRequest request) {
  try {
    auto target = aven::FindPinnedRegularOwner(owner, context);
    return target && (!display.offer || request) &&
           target->PublishUpdateReady(owner, context, display, request);
  } catch (...) {
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenWindowPlayback1(
    HWND owner,
    void* context,
    void* sender,
    aven::PlaybackAction send,
    const aven::PlaybackRow* rows,
    size_t count) {
  try {
    if (!sender || sender != context || !send || (count && !rows))
      return false;
    std::unordered_set<uint64_t> tokens;
    for (size_t i = 0; i < count; ++i) {
      const auto& row = rows[i];
      if (!row.token || !tokens.insert(row.token).second || !row.title ||
          (row.favicon_size && !row.favicon))
        return false;
    }
    auto target = aven::FindPinnedRegularOwner(owner, context);
    return target &&
           target->PublishPlayback(owner, context, sender, send, {rows, count});
  } catch (...) {
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenWindowPdf1(
    HWND owner,
    void* context,
    const aven::PdfDisplay* display,
    aven::PdfCommand command) {
  try {
    if (display && (!command || !display->document || display->page <= 0 ||
                    display->page > display->count || display->zoom <= 0))
      return false;
    if (auto target = aven::FindPinnedRegularOwner(owner, context))
      return target->SetPinnedPdf(owner, context, display, command);
  } catch (const winrt::hresult_error&) {
  }
  return false;
}

extern "C" __declspec(dllexport) bool AvenWindowPageTools2(
    HWND owner,
    void* context,
    const aven::PageToolBinding* binding) {
  try {
    if (binding && (!binding->owner || !binding->perform))
      return false;
    if (auto target = aven::FindPinnedRegularOwner(owner, context))
      return target->SetPinnedPageTools(owner, context, binding);
    auto child = aven::FindPrivatePageActionsOwner(owner, context);
    if (!child)
      return false;
    child->SetPageTools(binding);
    return true;
  } catch (const winrt::hresult_error&) {
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenUpdatePinnedPageActions2(
    HWND owner,
    void* context,
    const aven::PageActionDisplay* display,
    const aven::PageConnectionDisplay* connection) {
  return aven::UpdatePageActionOwner(owner, context, display, connection);
}

extern "C" __declspec(dllexport) bool AvenUpdatePinnedPageActions3(
    HWND owner,
    void* context,
    const aven::PageActionDisplay* display,
    const aven::PageConnectionDisplay* connection,
    const aven::PageToolsDisplay* tools) {
  return aven::UpdatePageActionOwner(owner, context, display, connection,
                                     tools);
}

extern "C" __declspec(dllexport) bool
AvenSetPinnedPageActionDevTools1(HWND owner, void* context, bool available) {
  try {
    const auto target = aven::FindPinnedRegularOwner(owner, context);
    if (target)
      return target->SetPinnedPageActionDevTools(owner, context, available);
    const auto child = aven::FindPrivatePageActionsOwner(owner, context);
    if (!child)
      return false;
    child->SetPageActionDevTools(available);
    return true;
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) bool
AvenSetPinnedPageActionCopy1(HWND owner, void* context, bool available) {
  try {
    const auto target = aven::FindPinnedRegularOwner(owner, context);
    return target && target->SetPinnedPageActionCopy(owner, context, available);
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) bool
AvenSetPinnedPageActionCertificate1(HWND owner, void* context, bool available) {
  try {
    const auto target = aven::FindPinnedRegularOwner(owner, context);
    if (target)
      return target->SetPinnedPageActionCertificate(owner, context, available);
    const auto child = aven::FindPrivatePageActionsOwner(owner, context);
    if (!child)
      return false;
    child->SetPageActionCertificate(available);
    return true;
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenSetGlanceSitePermission1(
    aven::ShortcutRouteKey key,
    const aven::SitePermissionDisplay* display,
    bool auto_open,
    aven::GlancePermissionCallback reply) {
  try {
    if (key.scope == 5) {
      const auto view = aven::FindGlanceQuickView(key);
      return view && view->SetPermission(key, display, auto_open, reply);
    }
    if (key.scope != 2)
      return false;
    const auto window = aven::FindPinnedGlance(
        key.context, {key.parent, key.window, key.generation});
    return window && window->SetPermission(key, display, auto_open, reply);
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenSetPinnedSitePermission1(
    HWND owner,
    void* context,
    const aven::SitePermissionDisplay* request,
    aven::SitePermissionCallback action) {
  try {
    const auto target = aven::FindPinnedRegularOwner(owner, context);
    return target &&
           target->SetPinnedSitePermission(owner, context, request, action);
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenSetPinnedPasswordPrompt1(
    HWND owner,
    void* context,
    const aven::PasswordPromptDisplay* request,
    aven::PasswordPromptCallback action) {
  try {
    const auto target = aven::FindPinnedRegularOwner(owner, context);
    return target &&
           target->SetPinnedPasswordPrompt(owner, context, request, action);
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) void AvenSetPageActionDevTools1(
    bool available) {
  if (aven::window)
    aven::window->SetPageActionDevTools(available);
}

extern "C" __declspec(dllexport) bool AvenCanRestorePageFocus1(HWND owner) {
  try {
    const auto target = aven::FindRegularOwner(owner);
    return target && target->CanRestorePageFocus(owner);
  } catch (const winrt::hresult_error&) {
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenSetWebPrompt1(
    HWND owner,
    void* context,
    uint64_t id,
    const aven::WebPromptDisplay* request,
    aven::WebPromptReply reply) {
  try {
    const auto target = aven::FindPinnedRegularOwner(owner, context);
    return target &&
           target->PresentWebPrompt(owner, context, id, request, reply, target);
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
  const auto target = aven::FindRegularOwner(owner);
  if (!target) {
    resolved(context, false);
    return;
  }
  target->ConfirmUnload(is_reload, context, resolved, page_origin);
}

extern "C" __declspec(dllexport) bool AvenDeveloperCapture1(
    aven::ShortcutRouteKey key,
    const aven::CaptureDisplay& data) {
  try {
    const auto target = aven::FindPinnedRegularOwner(key.window, key.context);
    return target && target->ShowDeveloperCapture(key, data);
  } catch (...) {
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenDeveloperCapture2(
    aven::ShortcutRouteKey key,
    const aven::CaptureDisplay& data) {
  return AvenDeveloperCapture1(key, data);
}

extern "C" __declspec(dllexport) bool AvenWebsiteFullscreen1(
    aven::ShortcutRouteKey key,
    const aven::WebsiteFullscreenDisplay& data) {
  try {
    if (!key.window || !key.context)
      return false;
    if (key.scope == 0 && !key.parent && !key.generation) {
      const auto target = aven::FindPinnedRegularOwner(key.window, key.context);
      return target && target->ShowWebsite(key, data);
    }
    if (key.scope == 1) {
      const auto target = aven::FindPrivateWindow({key.window, key.generation});
      return target && GetWindow(key.window, GW_OWNER) == key.parent &&
             target->OwnsRecentOwner(key.window, key.context) &&
             target->ShowWebsite(key, data);
    }
    if (key.scope == 2) {
      const auto target = aven::FindPinnedGlance(
          key.context, {key.parent, key.window, key.generation});
      return target && target->ShowWebsite(key, data);
    }
  } catch (...) {
  }
  return false;
}

extern "C" __declspec(dllexport) bool AvenSetDeveloperMode1(
    aven::ShortcutRouteKey key,
    uint64_t ticket,
    bool enabled,
    bool source,
    aven::DeveloperMenuAction invoke) {
  try {
    const auto target = aven::FindPinnedRegularOwner(key.window, key.context);
    return target &&
           target->SetDeveloperMode(key, ticket, enabled, source, invoke);
  } catch (const winrt::hresult_error&) {
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenCanReloadSidebar1(
    aven::ShortcutRouteKey key,
    HWND input) {
  try {
    const auto owner = aven::FindPinnedRegularOwner(key.window, key.context);
    return owner && owner->CanReloadSidebar(key, input);
  } catch (const winrt::hresult_error&) {
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenSetPageReloadEligibility1(
    HWND owner,
    void* context,
    uint64_t private_generation,
    bool enabled) {
  try {
    if (private_generation) {
      const auto child = aven::FindPrivateWindow({owner, private_generation});
      return child && child->SetReloadEligibility(context, enabled);
    }
    const auto target = aven::FindRegularOwner(owner);
    return target && target->SetReloadEligibility(context, enabled);
  } catch (const winrt::hresult_error&) {
    return false;
  }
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
          const auto target = aven::FindRegularOwner(owner);
          return target && target->EnableSpaceEditorAutosave(owner);
        } catch (const winrt::hresult_error&) {
          return false;
        }
      },
      [](HWND owner) {
        try {
          const auto target = aven::FindRegularOwner(owner);
          return target && target->FinishSpaceEdit(owner);
        } catch (const winrt::hresult_error&) {
          return false;
        }
      }};
  return &api;
}

extern "C" __declspec(dllexport) const aven::PinnedRegularSpaceEditorApi*
AvenGetPinnedRegularSpaceEditor2() {
  static const aven::PinnedRegularSpaceEditorApi api{
      [](HWND owner, void* context, const aven::SpaceStyleDisplay& style) {
        try {
          const auto target = aven::FindPinnedRegularOwner(owner, context);
          return target &&
                 target->PublishPinnedRegularSpaceStyle(owner, context, style);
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
    const auto target = aven::FindPinnedRegularOwner(owner, context);
    return target && target->BindPinnedSpaceEditor(owner, context, can_edit);
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenBindPinnedCreateNew1(
    HWND owner,
    void* context,
    aven::QueryPinnedCreateNew query,
    aven::CreatePinnedWorkspaceItem create) {
  try {
    if (aven::window && aven::window->hwnd() == owner)
      return aven::window->BindPinnedCreateNew(owner, context, query, create);
    for (const auto& [handle, child] : aven::regular_windows) {
      if (child->hwnd() == owner)
        return child->BindPinnedCreateNew(owner, context, query, create);
    }
    return false;
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenBindPinnedCreateNew2(
    HWND owner,
    void* context,
    aven::QueryPinnedCreateNew query,
    aven::CreatePinnedWorkspaceItem2 create,
    aven::FirstPinnedProfileIconLength first_icon_length) {
  try {
    if (aven::window && aven::window->hwnd() == owner)
      return aven::window->BindPinnedCreateNew(owner, context, query, nullptr,
                                               create, first_icon_length);
    for (const auto& [handle, child] : aven::regular_windows) {
      if (child->hwnd() == owner)
        return child->BindPinnedCreateNew(owner, context, query, nullptr,
                                          create, first_icon_length);
    }
    return false;
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) const aven::GlanceApi* AvenGetGlanceApi1() {
  return &aven::glance_api;
}

extern "C" __declspec(dllexport) aven::PinnedGlanceKey AvenOpenExternalGlance1(
    aven::PinnedGlanceCallbacks callbacks,
    const aven::PinnedGlanceDisplay* display,
    bool editing,
    void* admission,
    bool (*admit)(void*),
    bool (*activate)(void*)) {
  return aven::OpenExternalGlance(callbacks, display, editing, admission, admit,
                                  activate);
}

extern "C" __declspec(dllexport) const aven::PinnedGlanceUiApi*
AvenGetPinnedGlanceUiApi1() {
  return &aven::pinned_glance_ui_api;
}

extern "C" __declspec(dllexport) const aven::PinnedGlanceRegularFactoryApi*
AvenGetPinnedGlanceRegularFactoryApi2() {
  return &aven::pinned_glance_regular_factory_api;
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

extern "C" __declspec(dllexport) const aven::PinnedQuickViewApi*
AvenGetPinnedQuickViewApi1() {
  return &aven::pinned_quick_view_api;
}

extern "C" __declspec(dllexport) const aven::PinnedQuickViewMotionApi*
AvenGetPinnedQuickViewMotionApi1() {
  return &aven::pinned_quick_view_motion_api;
}

extern "C" __declspec(dllexport) const aven::RecentTabsApi*
AvenGetRecentTabsApi() {
  return &aven::recent_tabs_api;
}

extern "C" __declspec(dllexport) const aven::PinnedRegularWindowUiApi*
AvenGetPinnedRegularWindowUiApi2() {
  return &aven::pinned_regular_window_ui_api;
}

extern "C" __declspec(dllexport) const aven::SplitResizeApi*
AvenGetPinnedSplitResizeApi1() {
  return &aven::split_resize_api;
}

extern "C" __declspec(dllexport) const aven::TabWindowDragApi*
AvenGetPinnedTabWindowDragApi3() {
  return &aven::tab_window_drag_api;
}

extern "C" __declspec(dllexport) const aven::PinnedSettingsApi*
AvenGetPinnedSettings2() {
  return &aven::pinned_settings_api;
}

extern "C" __declspec(dllexport) const aven::PinnedSettingsApi*
AvenGetPinnedSettings3() {
  return &aven::pinned_settings_api;
}

extern "C" __declspec(dllexport) const aven::PinnedSearchProviderSettingsApi*
AvenGetPinnedSearchProviderSettingsApi1() {
  return &aven::pinned_search_provider_settings_api;
}

extern "C" __declspec(dllexport) const aven::PinnedProfileSearchSettingsApi*
AvenGetPinnedProfileSearchSettingsApi1() {
  return &aven::pinned_profile_search_settings_api;
}

extern "C" __declspec(dllexport) const aven::PinnedProfileDownloadSettingsApi*
AvenGetPinnedProfileDownloadSettingsApi1() {
  return &aven::pinned_profile_download_settings_api;
}

extern "C" __declspec(dllexport) const aven::SettingsApi* AvenGetSettingsApi() {
  return &aven::settings_api;
}

extern "C" __declspec(dllexport) HWND
AvenShowOnboarding1(HWND parent, aven::SetupCallbacks callbacks) {
  try {
    if (!aven::pinned_browser_application || !callbacks.context ||
        !callbacks.move || !callbacks.closed || !callbacks.defaults ||
        (parent && !aven::FindPinnedRegularOwner(parent, callbacks.context)))
      return nullptr;
    return aven::winui::Onboarding::Show(parent, callbacks);
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return nullptr;
  }
}

extern "C" __declspec(dllexport) bool
AvenBindGettingStarted1(HWND owner, void* context, void (*open)(void*)) {
  const auto target = aven::FindPinnedRegularOwner(owner, context);
  return target && target->BindTour(owner, context, open);
}

extern "C" __declspec(dllexport) bool
AvenBindPinnedSettings1(HWND owner, void* context, void (*open)(void*)) {
  try {
    if (aven::window && aven::window->hwnd() == owner)
      return aven::window->BindPinnedSettings(owner, context, open);
    for (const auto& [handle, child] : aven::regular_windows) {
      if (child->hwnd() == owner)
        return child->BindPinnedSettings(owner, context, open);
    }
    return false;
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) const aven::PrivateWindowApi*
AvenGetPrivateWindowApi1() {
  return &aven::private_window_api;
}

extern "C" __declspec(dllexport) const aven::PinnedPrivateWindowApi*
AvenGetPinnedPrivateWindowApi1() {
  return &aven::pinned_private_window_api;
}

extern "C" __declspec(dllexport) bool AvenBindPrivateCopy1(
    aven::PrivateWindowKey key,
    void* context,
    aven::PrivateCopyCallback copy) {
  try {
    const auto child = aven::FindPrivateWindow(key);
    return child && child->BindCopy(context, copy);
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) const aven::PrivateFindApi*
AvenGetPrivateFindApi1() {
  static const aven::PrivateFindApi api{
      [](aven::PrivateWindowKey key, void* context, bool focus) {
        try {
          const auto child = aven::FindPrivateWindow(key);
          return child && child->ShowFind(context, focus);
        } catch (const winrt::hresult_error&) {
          return false;
        }
      },
      [](aven::PrivateWindowKey key, void* context) {
        if (const auto child = aven::FindPrivateWindow(key))
          child->HideFind(context);
      },
      [](aven::PrivateWindowKey key, void* context, int total, int ordinal) {
        if (const auto child = aven::FindPrivateWindow(key))
          child->UpdateFind(context, total, ordinal);
      }};
  return &api;
}

extern "C" __declspec(dllexport) bool AvenPresentPinnedPrivateWindowPage1(
    aven::PrivateWindowKey key,
    void* context,
    HWND viewport) {
  try {
    const auto child = aven::FindPrivateWindow(key);
    return child && child->PresentNativePage(context, viewport);
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenUpdatePinnedPrivateWindowPage1(
    aven::PrivateWindowKey key,
    aven::PrivateWindowPage page,
    bool loading) {
  try {
    const auto child = aven::FindPrivateWindow(key);
    return child && child->UpdateWithLoading(page, loading);
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenSyncPrivateWindowTabs1(
    aven::PrivateWindowKey key,
    const aven::PrivateTabRow* rows,
    size_t count,
    aven::PrivateTabAction action) {
  try {
    const auto child = aven::FindPrivateWindow(key);
    return child && child->SyncTabs(rows, count, action);
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) uint64_t
AvenUpdateRecentDownloads1(HWND owner,
                           uint64_t private_generation,
                           const aven::RecentDownloads* update) {
  if (!owner || !update || update->count > 12 ||
      (update->count && !update->rows) ||
      GetWindowThreadProcessId(owner, nullptr) != GetCurrentThreadId())
    return 0;
  try {
    using Event = aven::RecentDownloads::Event;
    if (update->event == Event::kDragTicket ||
        update->event == Event::kStartDrag ||
        update->event == Event::kDragging || update->event == Event::kEndDrag)
      return aven::winui::DownloadDrag::Check(owner, *update);
    if (private_generation) {
      if (const auto target =
              aven::FindPrivateWindow({owner, private_generation}))
        return target->Recent(*update);
    } else if (aven::window && aven::window->hwnd() == owner) {
      return aven::window->Recent(*update);
    } else {
      for (const auto& [handle, target] : aven::regular_windows)
        if (target->hwnd() == owner)
          return target->Recent(*update);
    }
  } catch (...) {
    // A retired window cannot validate a file presentation.
  }
  return 0;
}

extern "C" __declspec(dllexport) void AvenWindowDownloadStarted1(
    HWND owner,
    uint64_t private_generation,
    POINT origin) {
  if (!owner ||
      GetWindowThreadProcessId(owner, nullptr) != GetCurrentThreadId())
    return;
  try {
    if (private_generation) {
      if (const auto target =
              aven::FindPrivateWindow({owner, private_generation}))
        target->DownloadStarted(origin);
    } else if (aven::window && aven::window->hwnd() == owner) {
      aven::window->DownloadStarted(origin);
    } else {
      for (const auto& [handle, target] : aven::regular_windows)
        if (target->hwnd() == owner) {
          target->DownloadStarted(origin);
          break;
        }
    }
  } catch (...) {
    // A retiring UI must not affect the download.
  }
}

extern "C" __declspec(dllexport) void AvenUpdateDownloadOpenability1(
    HWND owner,
    uint64_t private_generation,
    const uint64_t* tokens,
    size_t count) {
  if (!owner || (count && !tokens) || count > 12 ||
      GetWindowThreadProcessId(owner, nullptr) != GetCurrentThreadId())
    return;
  try {
    const std::span<const uint64_t> rows(tokens, count);
    if (private_generation) {
      if (const auto target =
              aven::FindPrivateWindow({owner, private_generation}))
        target->UpdateDownloadOpenability(rows);
    } else if (aven::window && aven::window->hwnd() == owner) {
      aven::window->UpdateDownloadOpenability(rows);
    } else {
      for (const auto& [handle, target] : aven::regular_windows)
        if (target->hwnd() == owner) {
          target->UpdateDownloadOpenability(rows);
          break;
        }
    }
  } catch (...) {
    // An expired UI cannot authorize a file action.
  }
}

extern "C" __declspec(dllexport) bool AvenSyncPinnedPrivateWindowDownloads1(
    aven::PrivateWindowKey key,
    const aven::DownloadDisplay* rows,
    size_t count,
    size_t active,
    double progress,
    aven::PrivateDownloadAction action) {
  try {
    const auto child = aven::FindPrivateWindow(key);
    return child && (!count || rows) &&
           child->SyncDownloads(std::span(rows, count), active, progress,
                                action);
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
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

extern "C" __declspec(dllexport) const aven::ArchiveTools*
AvenGetArchiveTools1() {
  return &aven::archive_tools;
}

extern "C" __declspec(dllexport) const aven::FolioLinksApi*
AvenGetFolioLinksApi1() {
  return &aven::folio_links_api;
}

extern "C" __declspec(dllexport) const aven::FolioTabsApi*
AvenGetFolioTabsApi1() {
  return &aven::folio_tabs_api;
}

extern "C" __declspec(dllexport) const aven::FolioLibraryApi*
AvenGetFolioLibraryApi1() {
  return &aven::folio_library_api;
}

extern "C" __declspec(dllexport) const aven::PinnedLibraryApi*
AvenGetPinnedLibraryApi1() {
  return &aven::pinned_library_api;
}

extern "C" __declspec(dllexport) const aven::PinnedMediaLibraryApi*
AvenGetPinnedMediaLibraryApi1() {
  return &aven::pinned_media_library_api;
}

extern "C" __declspec(dllexport) const aven::MediaPanelApi*
AvenGetMediaPanelApi1() {
  return &aven::media_panel_api;
}

extern "C" __declspec(dllexport) const aven::PinnedSpaceProfilesApi*
AvenGetPinnedSpaceProfilesApi1() {
  static const aven::PinnedSpaceProfilesApi api{
      [](HWND owner, void* context, aven::QueryPinnedSpaceProfiles query,
         aven::AssignPinnedSpaceProfile assign,
         aven::CreateAssignedPinnedProfile create) {
        try {
          const auto target = aven::FindPinnedRegularOwner(owner, context);
          return target && target->BindSpaceProfiles(owner, context, query,
                                                     assign, create);
        } catch (const winrt::hresult_error&) {
          return false;
        }
      }};
  return &api;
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
    const auto target = aven::FindPinnedRegularOwner(owner, context);
    const bool updated =
        target && target->UpdatePinnedSidebar(owner, rows, count, targets,
                                              target_count, context, action);
    return updated;
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenShowPinnedToast1(
    HWND owner,
    void* context,
    const wchar_t* message,
    aven::PinnedToastSymbol symbol) {
  try {
    const auto target = aven::FindPinnedRegularOwner(owner, context);
    return target && target->ShowPinnedToast(owner, context, message, symbol);
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenShowPinnedTabToast1(
    HWND owner,
    void* context,
    const wchar_t* message,
    aven::PinnedToastSymbol symbol,
    const char* space,
    const char* tab,
    aven::ActivatePinnedToastTab activate) {
  try {
    const auto target = aven::FindPinnedRegularOwner(owner, context);
    return target && target->ShowPinnedTabToast(owner, context, message, symbol,
                                                space, tab, activate);
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenBindPinnedDuplicateTab1(
    HWND owner,
    void* context,
    aven::PinnedDuplicateTab action) {
  try {
    const auto target = aven::FindPinnedRegularOwner(owner, context);
    return target && target->BindPinnedDuplicateTab(owner, context, action);
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenBindPinnedSidebarPin1(
    HWND owner,
    void* context,
    aven::PreparePinnedSidebarPin prepare,
    aven::CommitPinnedSidebarPin commit) {
  try {
    const auto target = aven::FindPinnedRegularOwner(owner, context);
    return target &&
           target->BindPinnedSidebarPin(owner, context, prepare, commit);
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenBindPinnedOrdinaryTabReorder1(
    HWND owner,
    aven::OrdinaryTabReorderCallbacks callbacks) {
  try {
    const auto target = aven::FindPinnedRegularOwner(owner, callbacks.context);
    return target && target->BindPinnedOrdinaryTabReorder(owner, callbacks);
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenBindPinnedInlineTabRename1(
    HWND owner,
    aven::InlineTabRenameCallbacks callbacks,
    aven::ValidatePinnedInlineTabRename validate) {
  try {
    const auto target = aven::FindPinnedRegularOwner(owner, callbacks.context);
    return target &&
           target->BindPinnedInlineTabRename(owner, callbacks, validate);
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) bool AvenBindPinnedInlineTabRename2(
    HWND owner,
    aven::InlineTabRenameCallbacks callbacks,
    aven::ValidatePinnedInlineTabRename validate,
    aven::PinnedInlineRenameText text) {
  if (!!validate != !!text)
    return false;
  try {
    const auto target = aven::FindPinnedRegularOwner(owner, callbacks.context);
    return target &&
           target->BindPinnedInlineTabRename(owner, callbacks, validate, text);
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
    const auto target = aven::FindPinnedRegularOwner(owner, context);
    return target && target->ConfigurePinnedSidebarPreferences(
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
    const auto target = aven::FindPinnedRegularOwner(owner, context);
    return target && target->CancelPinnedSidebarReveal(owner, context);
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
  aven::external_application_thread = 0;
  aven::regular_windows.clear();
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
      const auto target = FindPinnedRegularOwner(owner, context);
      return target &&
             target->BindPinnedTabFocus(context, owner, viewport, focus_page);
    },
    [](void* context, HWND owner, HWND viewport, bool reverse) {
      const auto target = FindPinnedRegularOwner(owner, context);
      return target &&
             target->EnterPinnedTabFocus(context, owner, viewport, reverse);
    },
};

}  // namespace
}  // namespace aven

extern "C" __declspec(dllexport) bool AvenBindPinnedSelectedClose1(
    HWND owner,
    void* context,
    aven::ClosePinnedSelected close) {
  const auto target = aven::FindPinnedRegularOwner(owner, context);
  return target && target->BindSelectedClose(owner, context, close);
}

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
  const auto target = aven::FindPinnedRegularOwner(owner, context);
  return target &&
         target->PreTranslatePinnedMessage(context, owner, viewport, message);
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
AvenGetPinnedRegularChildAppearance2() {
  return &aven::pinned_regular_child_appearance_api;
}

extern "C" __declspec(dllexport) const aven::PinnedRegularChildFooterApi*
AvenGetPinnedRegularChildFooter1() {
  return &aven::pinned_regular_child_footer_api;
}

extern "C" __declspec(dllexport) const aven::PinnedRegularChildFooter2Api*
AvenGetPinnedRegularChildFooter2() {
  return &aven::pinned_regular_child_footer2_api;
}

BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, LPVOID) {
  if (reason == DLL_PROCESS_ATTACH)
    aven::module = instance;
  return TRUE;
}

extern "C" __declspec(dllexport) bool AvenBindPinnedSidebarPlacement1(
    HWND owner,
    void* context,
    aven::QueryPinnedSidebarPlacementFolders query,
    aven::PreparePinnedSidebarPlacement prepare,
    aven::CommitPinnedSidebarPlacement commit) {
  try {
    const auto target = aven::FindPinnedRegularOwner(owner, context);
    return target && target->BindPinnedSidebarPlacement(owner, context, query,
                                                        prepare, commit);
  } catch (const winrt::hresult_error& error) {
    OutputDebugStringW(error.message().c_str());
    return false;
  }
}

extern "C" __declspec(dllexport) const aven::PinnedRecentTabsApi*
AvenGetPinnedRecentTabsApi1() {
  return &aven::pinned_recent_tabs_api;
}

extern "C" __declspec(dllexport) const aven::PinnedSplitApi*
AvenGetPinnedSplitApi1() {
  return &aven::pinned_split_api;
}

extern "C" __declspec(dllexport) const aven::PinnedSplitDropApi*
AvenGetPinnedSplitDropApi1() {
  return &aven::pinned_split_drop_api;
}

extern "C" __declspec(dllexport) const aven::DeviceCaptureApi*
AvenGetPinnedDeviceCaptureApi1() {
  return &aven::device_capture_api;
}

extern "C" __declspec(dllexport) const aven::SidebarFaviconsApi*
AvenGetPinnedSidebarFaviconsApi1() {
  return &aven::sidebar_favicons_api;
}

extern "C" __declspec(dllexport) const aven::CommandPresentationApi*
AvenGetCommandPresentationApi1() {
  return &aven::command_presentation_api;
}

extern "C" __declspec(dllexport) const aven::SidebarSelectionApi*
AvenGetSidebarSelectionApi1() {
  return &aven::sidebar_selection_api;
}

extern "C" __declspec(dllexport) const aven::SpacesManagerApi*
AvenGetSpacesManagerApi3() {
  return &aven::spaces_manager_api;
}

extern "C" __declspec(dllexport) const aven::PinnedSettingsGeneralApi*
AvenGetPinnedSettingsGeneralApi1() {
  return &aven::pinned_settings_general_api;
}

extern "C" __declspec(dllexport) bool AvenOpenSettingsWithSiteEditor1(
    HWND owner,
    void* context,
    aven::SettingsValues values,
    uint32_t supported,
    bool (*apply)(void*, aven::Setting, bool),
    void (*closed)(void*),
    aven::SearchProviderSettingsCallbacks providers,
    aven::NativeSearchSettingsCallbacks search,
    aven::NativeDownloadSettingsCallbacks downloads,
    aven::GeneralSettingsCallbacks general) {
  if (!aven::pinned_browser_application ||
      !aven::winui::GeneralSettings::Available(general))
    return false;
  const auto target = aven::FindPinnedRegularOwner(owner, context);
  return target && target->OpenPinnedGeneralSettings(
                       owner, context, values, supported, apply, closed,
                       providers, search, downloads, general);
}

extern "C" __declspec(dllexport) const aven::DebuggingSettingsApi*
AvenGetDebuggingSettings1() {
  return &aven::debugging_settings_api;
}

extern "C" __declspec(dllexport) const aven::PinnedTrafficControlApi*
AvenGetPinnedTrafficControlApi2() {
  return &aven::pinned_traffic_control_api;
}

extern "C" __declspec(dllexport) const aven::PinnedLinkHoverApi*
AvenGetPinnedLinkHoverApi1() {
  return &aven::pinned_link_hover_api;
}

extern "C" __declspec(dllexport) const aven::PinnedSettingsShortcutIconApi*
AvenGetPinnedSettingsShortcutIconApi3() {
  return &aven::pinned_settings_shortcut_icon_api;
}

extern "C" __declspec(dllexport) const aven::PinnedSettingsProfilesApi*
AvenGetPinnedSettingsProfilesApi1() {
  return &aven::pinned_settings_profiles_api;
}

extern "C" __declspec(dllexport) const aven::PinnedSettingsLinksApi*
AvenGetPinnedSettingsLinksApi3() {
  return &aven::pinned_settings_links_api;
}

extern "C" __declspec(dllexport) const aven::ApplicationQuitUiApi*
AvenGetApplicationQuitUiApi2() {
  return &aven::application_quit_ui_api;
}

extern "C" __declspec(dllexport) const aven::DiagnosticsSettingsApi*
AvenGetDiagnosticsSettings1() {
  return &aven::diagnostics_settings_api;
}

extern "C" __declspec(dllexport) const aven::ContentBlockingSettingsApi*
AvenGetContentBlockingSettingsApi1() {
  return &aven::content_blocking_settings_api;
}

extern "C" __declspec(dllexport) const aven::PinnedLinksSettingsApi*
AvenGetPinnedLinksSettingsApi1() {
  return &aven::pinned_links_settings_api;
}

extern "C" __declspec(dllexport) const aven::PinnedWebsiteSettingsApi*
AvenGetPinnedWebsiteSettingsApi1() {
  return &aven::pinned_website_settings_api;
}

extern "C" __declspec(dllexport) bool AvenBindGlanceShortcutSettings1(
    HWND owner,
    void* context,
    aven::GlanceShortcutCallbacks callbacks) {
  return aven::BindGlobalGlanceSettings(owner, context, callbacks);
}
extern "C" __declspec(dllexport) bool AvenBindGlanceModifierSettings1(
    HWND owner,
    void* context,
    aven::PinnedLinksSettingsCallbacks callbacks) {
  return aven::BindModifierGlanceSettings(owner, context, callbacks);
}
extern "C" __declspec(dllexport) bool AvenBindGlanceArchiveSettings1(
    HWND owner,
    void* context,
    aven::GlanceArchiveCallbacks callbacks) {
  return aven::BindArchiveGlanceSettings(owner, context, callbacks);
}
extern "C" __declspec(dllexport) const aven::GlanceLauncherSettingsApi*
AvenGetGlanceLauncherSettingsApi1() {
  return &aven::glance_launcher_settings_api;
}
