#ifndef AVEN_WINDOWS_WINUI_COMMAND_SCRIM_H_
#define AVEN_WINDOWS_WINUI_COMMAND_SCRIM_H_

#include <windows.h>

#include <utility>

#include "SidebarStyle.h"

namespace aven::winui {

inline constexpr int kCaptionHeight = 40;

// Keep the nonactivating dimmer smaller than the owner caption and under the
// WinUI panel. A window-sized XAML popup can obscure Chromium after resizing.
class CommandScrim {
 public:
  CommandScrim(HWND owner,
               void* context,
               void (*dismiss)(void*),
               double opacity = appearance::kCommandBarScrimOpacity)
      : owner_(owner),
        context_(context),
        dismiss_(dismiss),
        opacity_(opacity) {}
  ~CommandScrim() { Close(); }

  bool Open(bool dim = true) {
    if (window_)
      return true;
    const auto instance = GetModuleHandleW(nullptr);
    constexpr wchar_t kClass[] = L"AvenCommandScrim";
    WNDCLASSW type{};
    type.hInstance = instance;
    type.lpfnWndProc = Procedure;
    type.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    type.hbrBackground = static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
    type.lpszClassName = kClass;
    if (!RegisterClassW(&type) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS)
      return false;
    window_ = CreateWindowExW(
        WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, kClass, nullptr,
        WS_POPUP, 0, 0, 0, 0, owner_, nullptr, instance, this);
    if (!window_)
      return false;
    // Zero-alpha layered pixels pass mouse input through.
    constexpr BYTE kHitTestableAlpha = 1;
    const BYTE alpha = dim ? Byte(opacity_) : kHitTestableAlpha;
    if (!SetLayeredWindowAttributes(window_, 0, alpha, LWA_ALPHA) ||
        !Place(true)) {
      Close();
      return false;
    }
    return true;
  }

  void Close() {
    if (auto window = std::exchange(window_, nullptr))
      DestroyWindow(window);
    pointer_ = 0;
    mouse_pressed_ = false;
  }

  bool visible() const { return window_ != nullptr; }

  bool Place(bool open = false) const {
    if (!window_)
      return false;
    RECT rect{};
    POINT origin{};
    if (!GetClientRect(owner_, &rect) || !ClientToScreen(owner_, &origin))
      return false;
    const int caption = MulDiv(kCaptionHeight, GetDpiForWindow(owner_), 96);
    return SetWindowPos(window_, nullptr, origin.x, origin.y + caption,
                        rect.right,
                        std::max(0, static_cast<int>(rect.bottom) - caption),
                        SWP_NOACTIVATE | SWP_NOOWNERZORDER |
                            (open ? SWP_SHOWWINDOW : SWP_NOZORDER));
  }

 private:
  static LRESULT CALLBACK Procedure(HWND window,
                                    UINT message,
                                    WPARAM wparam,
                                    LPARAM lparam) {
    if (message == WM_NCCREATE) {
      const auto* create = reinterpret_cast<const CREATESTRUCTW*>(lparam);
      SetWindowLongPtrW(window, GWLP_USERDATA,
                        reinterpret_cast<LONG_PTR>(create->lpCreateParams));
    }
    auto* self = reinterpret_cast<CommandScrim*>(
        GetWindowLongPtrW(window, GWLP_USERDATA));
    if (!self)
      return DefWindowProcW(window, message, wparam, lparam);
    switch (message) {
      case WM_MOUSEACTIVATE:
        return MA_NOACTIVATE;
      case WM_POINTERACTIVATE:
        return PA_NOACTIVATE;
      case WM_LBUTTONDOWN:
        self->mouse_pressed_ = true;
        SetCapture(window);
        return 0;
      case WM_LBUTTONUP: {
        const bool dismiss = std::exchange(self->mouse_pressed_, false);
        if (GetCapture() == window)
          ReleaseCapture();
        if (dismiss)
          self->dismiss_(self->context_);
        return 0;
      }
      case WM_CAPTURECHANGED:
        self->mouse_pressed_ = false;
        return 0;
      case WM_POINTERDOWN:
        if (!self->pointer_)
          self->pointer_ = GET_POINTERID_WPARAM(wparam);
        return 0;
      case WM_POINTERUP:
        if (self->pointer_ == GET_POINTERID_WPARAM(wparam)) {
          self->pointer_ = 0;
          self->dismiss_(self->context_);
        }
        return 0;
      case WM_POINTERCAPTURECHANGED:
        if (self->pointer_ == GET_POINTERID_WPARAM(wparam))
          self->pointer_ = 0;
        return 0;
      case WM_NCDESTROY:
        if (self->window_ == window)
          self->window_ = nullptr;
        SetWindowLongPtrW(window, GWLP_USERDATA, 0);
        break;
    }
    return DefWindowProcW(window, message, wparam, lparam);
  }

  HWND owner_;
  void* context_;
  void (*dismiss_)(void*);
  double opacity_;
  HWND window_ = nullptr;
  UINT32 pointer_ = 0;
  bool mouse_pressed_ = false;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_COMMAND_SCRIM_H_
