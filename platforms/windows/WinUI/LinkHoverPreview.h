#ifndef AVEN_WINDOWS_WINUI_LINK_HOVER_PREVIEW_H_
#define AVEN_WINDOWS_WINUI_LINK_HOVER_PREVIEW_H_

#include <utility>

#include <winrt/Microsoft.UI.Content.h>
#include <winrt/Microsoft.UI.Interop.h>
#include <winrt/Microsoft.UI.Xaml.Hosting.h>

#include "SidebarStyle.h"
#include "../chromium/link_hover_bridge.h"

namespace aven::winui {

// The disabled, nonactivating window is paint only. Chromium stays in a
// separate disabled native child; neither surface participates in AX/input.
class LinkHoverPreview {
 public:
  ~LinkHoverPreview() { Close(); }

  bool Open(LinkHoverKey key, const RECT& bounds, ElementTheme theme) {
    if (key_.window || !key.owner || !key.generation || IsRectEmpty(&bounds))
      return false;
    constexpr wchar_t name[] = L"AvenLinkHoverPreview";
    WNDCLASSW type{};
    type.hInstance = GetModuleHandleW(nullptr);
    type.lpfnWndProc = Procedure;
    type.lpszClassName = name;
    if (!RegisterClassW(&type) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS)
      return false;
    key.window = CreateWindowExW(
        WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TRANSPARENT | WS_EX_LAYERED,
        name, L"", WS_POPUP | WS_CLIPCHILDREN | WS_DISABLED, bounds.left,
        bounds.top, bounds.right - bounds.left, bounds.bottom - bounds.top,
        key.owner, nullptr, type.hInstance, nullptr);
    if (!key.window)
      return false;
    key_ = key;
    bounds_ = bounds;
    try {
      root_.IsHitTestVisible(false);
      root_.CornerRadius(Radius(16));
      root_.RequestedTheme(theme);
      const bool dark = theme == ElementTheme::Dark;
      const Windows::UI::ViewManagement::AccessibilitySettings accessibility;
      const bool contrast = accessibility.HighContrast();
      const Windows::UI::ViewManagement::UISettings colors;
      const auto foreground =
          contrast ? colors.GetColorValue(
                         Windows::UI::ViewManagement::UIColorType::Foreground)
          : dark   ? Windows::UI::Color{255, 240, 240, 240}
                   : Windows::UI::Color{255, 24, 24, 24};
      const auto background =
          contrast ? colors.GetColorValue(
                         Windows::UI::ViewManagement::UIColorType::Background)
          : dark   ? Windows::UI::Color{255, 32, 32, 32}
                   : Windows::UI::Color{255, 250, 250, 250};
      style_.Apply(foreground, contrast);
      root_.Background(Brush(background));
      Automation::AutomationProperties::SetAccessibilityView(
          root_, Automation::Peers::AccessibilityView::Raw);
      title_.FontSize(12);
      title_.FontWeight(Windows::UI::Text::FontWeight{600});
      title_.Foreground(style_.primary());
      title_.TextTrimming(TextTrimming::CharacterEllipsis);
      title_.VerticalAlignment(VerticalAlignment::Top);
      title_.Height(32);
      title_.Padding({12, 6, 12, 0});
      error_.Foreground(style_.secondary());
      error_.FontSize(12);
      error_.TextWrapping(TextWrapping::Wrap);
      error_.Margin({12, 44, 12, 12});
      spinner_.Width(20);
      spinner_.Height(20);
      spinner_.IsActive(true);
      for (const auto& element :
           {DependencyObject(title_), DependencyObject(error_),
            DependencyObject(spinner_)})
        Automation::AutomationProperties::SetAccessibilityView(
            element, Automation::Peers::AccessibilityView::Raw);
      root_.Children().Append(title_);
      root_.Children().Append(error_);
      root_.Children().Append(spinner_);
      island_ = Microsoft::UI::Xaml::Hosting::DesktopWindowXamlSource();
      island_.Initialize(Microsoft::UI::GetWindowIdFromWindow(key.window));
      bridge_ = island_.SiteBridge();
      island_.Content(root_);
      RECT client{};
      if (!GetClientRect(key.window, &client)) {
        Close();
        return false;
      }
      bridge_.MoveAndResize({0, 0, client.right, client.bottom});
      bridge_.Show();
      const int radius = MulDiv(16, GetDpiForWindow(key.window), 96);
      HRGN region = CreateRoundRectRgn(0, 0, bounds.right - bounds.left + 1,
                                       bounds.bottom - bounds.top + 1,
                                       2 * radius, 2 * radius);
      if (!region || !SetWindowRgn(key.window, region, FALSE)) {
        if (region)
          DeleteObject(region);
        Close();
        return false;
      }
      ShowWindow(key.window, SW_SHOWNOACTIVATE);
      return true;
    } catch (...) {
      Close();
      return false;
    }
  }

  LinkHoverKey key() const { return key_; }

  bool Update(const wchar_t* title,
              const wchar_t* error,
              bool loading,
              RECT* viewport) {
    if (!key_.window || !title || !error || !viewport ||
        !IsWindow(key_.owner) || GetWindow(key_.window, GW_OWNER) != key_.owner)
      return false;
    title_.Text(title);
    error_.Text(error);
    error_.Visibility(*error ? Visibility::Visible : Visibility::Collapsed);
    spinner_.Visibility(loading && !*error ? Visibility::Visible
                                           : Visibility::Collapsed);
    RECT client{};
    if (!GetClientRect(key_.window, &client))
      return false;
    client.top = MulDiv(32, GetDpiForWindow(key_.window), 96);
    *viewport = client;
    return true;
  }

  bool Frame(double opacity, int offset) {
    if (!key_.window || !std::isfinite(opacity) || opacity < 0 || opacity > 1 ||
        GetWindow(key_.window, GW_OWNER) != key_.owner ||
        GetWindowThreadProcessId(key_.window, nullptr) != GetCurrentThreadId())
      return false;
    const int maximum_offset =
        static_cast<int>(std::ceil(5 * GetDpiForWindow(key_.window) / 96.0));
    if (offset < 0 || offset > maximum_offset)
      return false;
    return SetLayeredWindowAttributes(
               key_.window, 0, static_cast<BYTE>(std::lround(255 * opacity)),
               LWA_ALPHA) &&
           SetWindowPos(key_.window, nullptr, bounds_.left,
                        bounds_.top + offset, 0, 0,
                        SWP_NOACTIVATE | SWP_NOSIZE | SWP_NOZORDER);
  }

  void Close() {
    if (bridge_) {
      bridge_.Hide();
      island_.Content(nullptr);
      bridge_ = nullptr;
    }
    if (island_) {
      island_.Close();
      island_ = nullptr;
    }
    if (const auto window = std::exchange(key_.window, nullptr))
      DestroyWindow(window);
    key_ = {};
  }

 private:
  static LRESULT CALLBACK Procedure(HWND window,
                                    UINT message,
                                    WPARAM wparam,
                                    LPARAM lparam) {
    if (message == WM_MOUSEACTIVATE)
      return MA_NOACTIVATE;
    if (message == WM_NCHITTEST)
      return HTTRANSPARENT;
    // The passive preview has no accessible document or focusable controls.
    if (message == WM_GETOBJECT)
      return 0;
    return DefWindowProcW(window, message, wparam, lparam);
  }

  LinkHoverKey key_;
  RECT bounds_{};
  SidebarStyle style_;
  Grid root_;
  TextBlock title_, error_;
  ProgressRing spinner_;
  Microsoft::UI::Xaml::Hosting::DesktopWindowXamlSource island_{nullptr};
  Microsoft::UI::Content::DesktopChildSiteBridge bridge_{nullptr};
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_LINK_HOVER_PREVIEW_H_
