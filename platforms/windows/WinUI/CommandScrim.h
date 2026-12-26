#ifndef AVEN_WINDOWS_WINUI_COMMAND_SCRIM_H_
#define AVEN_WINDOWS_WINUI_COMMAND_SCRIM_H_

#include <windows.h>

#include <algorithm>
#include <optional>
#include <utility>

#include <winrt/Microsoft.UI.Interop.h>
#include <winrt/Microsoft.UI.Windowing.h>

#include "SidebarStyle.h"

namespace aven::winui {

inline constexpr int kCaptionHeight = 32;

// Keep the nonactivating dimmer smaller than the owner caption and under the
// WinUI panel. A window-sized XAML popup can obscure Chromium after resizing.
class CommandScrim {
 public:
  // Two-phase clients start dismissal on press and receive completion after
  // capture is released, or cancellation if the gesture loses ownership.
  // Other clients keep the original single callback on release.
  CommandScrim(HWND owner,
               void* context,
               void (*dismiss)(void*),
               double opacity = appearance::kCommandBarScrimOpacity,
               void (*finish_input)(void*, bool released) = nullptr)
      : owner_(owner),
        context_(context),
        dismiss_(dismiss),
        opacity_(opacity),
        finish_input_(finish_input) {}
  ~CommandScrim() { Destroy(); }

  bool Open(bool dim = true, double opacity = 1) {
    if (window_) {
      RetireLostMousePress();
      if (!close_pending_)
        return true;
      if (mouse_press_ != MousePress::kIdle || pointer_)
        return false;
      Destroy();
    }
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
    const BYTE alpha = dim ? DimAlpha(opacity) : kHitTestableAlpha;
    if (!SetLayeredWindowAttributes(window_, 0, alpha, LWA_ALPHA) ||
        !Place(true)) {
      Close();
      return false;
    }
    return true;
  }

  void SetOpacity(double opacity) const {
    if (visible())
      SetLayeredWindowAttributes(window_, 0, DimAlpha(opacity), LWA_ALPHA);
  }

  // A fading layered dimmer may stay painted after its popup has gone.
  // Never turn a captured outside press into a click on the page.
  bool SetPassive(bool passive) {
    if (!visible() || input_pending())
      return false;
    const auto style = GetWindowLongPtrW(window_, GWL_EXSTYLE);
    if (!(style & WS_EX_LAYERED))
      return false;
    const auto next =
        passive ? style | WS_EX_TRANSPARENT : style & ~WS_EX_TRANSPARENT;
    return style == next || SetWindowLongPtrW(window_, GWL_EXSTYLE, next) != 0;
  }

  void Close() { Destroy(); }

  void CloseAfterInput() {
    RetireLostMousePress();
    // Keep the target alive until the release from its press is consumed.
    if (input_pending()) {
      // Keep only the minimum hit-testable alpha. A reopened popup paints
      // its own dimmer while this window waits for the matching release.
      SetOpacity(0);
      close_pending_ = true;
      WatchLostCapture();
      return;
    }
    Destroy();
  }

  bool input_pending() const {
    return window_ && (mouse_press_ != MousePress::kIdle || pointer_);
  }

  // A release-only HWND must not suppress a caller's active fallback surface.
  bool visible() const { return window_ != nullptr && !close_pending_; }

  void SetTopInset(int pixels) { top_inset_ = pixels; }

  void SetClientBounds(RECT bounds) { client_bounds_ = bounds; }

  bool Place(bool open = false) const {
    if (!window_)
      return false;
    RECT rect{};
    POINT origin{};
    if (!GetClientRect(owner_, &rect) || !ClientToScreen(owner_, &origin))
      return false;
    RECT bounds{};
    if (client_bounds_) {
      bounds = *client_bounds_;
      if (bounds.left < 0 || bounds.top < 0 || bounds.right > rect.right ||
          bounds.bottom > rect.bottom || IsRectEmpty(&bounds)) {
        return false;
      }
    } else {
      int caption = top_inset_ > 0
                        ? top_inset_
                        : MulDiv(kCaptionHeight, GetDpiForWindow(owner_), 96);
      if (top_inset_ <= 0) {
        try {
          const auto owner =
              Microsoft::UI::Windowing::AppWindow::GetFromWindowId(
                  Microsoft::UI::GetWindowIdFromWindow(owner_));
          if (owner && owner.TitleBar().ExtendsContentIntoTitleBar())
            caption = std::max(caption, owner.TitleBar().Height());
        } catch (const hresult_error&) {
          // Keep the client-header floor when native title metrics are
          // unavailable.
        }
      }
      bounds = {0, caption, rect.right, rect.bottom};
    }
    return SetWindowPos(window_, nullptr, origin.x + bounds.left,
                        origin.y + bounds.top,
                        std::max(0L, bounds.right - bounds.left),
                        std::max(0L, bounds.bottom - bounds.top),
                        SWP_NOACTIVATE | SWP_NOOWNERZORDER |
                            (open ? SWP_SHOWWINDOW : SWP_NOZORDER));
  }

 private:
  BYTE DimAlpha(double opacity) const {
    return std::max<BYTE>(1, Byte(opacity_ * std::clamp(opacity, 0.0, 1.0)));
  }

  static int MouseButton(UINT message, WPARAM wparam) {
    switch (message) {
      case WM_RBUTTONDOWN:
      case WM_RBUTTONUP:
        return VK_RBUTTON;
      case WM_MBUTTONDOWN:
      case WM_MBUTTONUP:
        return VK_MBUTTON;
      case WM_XBUTTONDOWN:
      case WM_XBUTTONUP:
        return GET_XBUTTON_WPARAM(wparam) == XBUTTON1 ? VK_XBUTTON1
                                                      : VK_XBUTTON2;
      default:
        return VK_LBUTTON;
    }
  }

  void RetireLostMousePress() {
    // Capture loss is not release. A later normal event can retire the press.
    if (mouse_press_ == MousePress::kCaptureLost &&
        !(GetAsyncKeyState(mouse_button_) & 0x8000)) {
      mouse_press_ = MousePress::kIdle;
    }
  }

  // Another HWND can consume the eventual up event. Retire the invisible
  // shield after release even if the next input comes from a touch screen.
  void WatchLostCapture() {
    if (close_pending_ && mouse_press_ == MousePress::kCaptureLost &&
        !SetTimer(window_, 1, 50, nullptr))
      Destroy();
  }

  void Destroy() {
    close_pending_ = false;
    pointer_ = 0;
    mouse_press_ = MousePress::kIdle;
    if (auto window = std::exchange(window_, nullptr))
      DestroyWindow(window);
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
    auto* self = reinterpret_cast<CommandScrim*>(
        GetWindowLongPtrW(window, GWLP_USERDATA));
    if (!self)
      return DefWindowProcW(window, message, wparam, lparam);
    switch (message) {
      case WM_MOUSEACTIVATE:
        return MA_NOACTIVATE;
      case WM_POINTERACTIVATE:
        return PA_NOACTIVATE;
      case WM_TIMER:
        if (wparam != 1)
          break;
        [[fallthrough]];
      case WM_MOUSEMOVE:
        self->RetireLostMousePress();
        if (self->close_pending_ && self->mouse_press_ == MousePress::kIdle &&
            !self->pointer_) {
          self->Destroy();
          return 0;
        }
        break;
      case WM_LBUTTONDOWN:
      case WM_RBUTTONDOWN:
      case WM_MBUTTONDOWN:
      case WM_XBUTTONDOWN: {
        if (!self->finish_input_ && message != WM_LBUTTONDOWN)
          break;
        self->RetireLostMousePress();
        if (self->mouse_press_ != MousePress::kIdle || self->pointer_ ||
            self->close_pending_)
          return 0;
        self->mouse_button_ = MouseButton(message, wparam);
        self->mouse_press_ = MousePress::kPressed;
        SetCapture(window);
        // Retire the popover now. CloseAfterInput keeps this transparent
        // target around until the matching button has come back up.
        if (GetWindowLongPtrW(window, GWLP_USERDATA) !=
            reinterpret_cast<LONG_PTR>(self))
          return 0;
        if (self->close_pending_ || self->mouse_press_ != MousePress::kPressed)
          return 0;
        if (GetCapture() != window) {
          self->mouse_press_ = MousePress::kCaptureLost;
          if (self->finish_input_)
            self->finish_input_(self->context_, false);
        } else if (self->finish_input_) {
          self->dismiss_(self->context_);
        }
        return 0;
      }
      case WM_LBUTTONUP:
      case WM_RBUTTONUP:
      case WM_MBUTTONUP:
      case WM_XBUTTONUP: {
        if (!self->finish_input_ && message != WM_LBUTTONUP)
          break;
        if (self->mouse_button_ != MouseButton(message, wparam))
          return 0;
        const bool pressed =
            std::exchange(self->mouse_press_, MousePress::kIdle) ==
            MousePress::kPressed;
        if (GetCapture() == window)
          ReleaseCapture();
        if (GetWindowLongPtrW(window, GWLP_USERDATA) !=
            reinterpret_cast<LONG_PTR>(self))
          return 0;
        if (self->close_pending_) {
          if (!self->pointer_)
            self->Destroy();
        } else if (pressed) {
          if (self->finish_input_)
            self->finish_input_(self->context_, true);
          else
            self->dismiss_(self->context_);
        }
        return 0;
      }
      case WM_CAPTURECHANGED:
        if (self->mouse_press_ == MousePress::kPressed) {
          self->mouse_press_ = MousePress::kCaptureLost;
          if (self->finish_input_ && !self->close_pending_) {
            self->finish_input_(self->context_, false);
            return 0;
          }
        }
        self->RetireLostMousePress();
        if (self->close_pending_ && self->mouse_press_ == MousePress::kIdle &&
            !self->pointer_) {
          self->Destroy();
        } else {
          self->WatchLostCapture();
        }
        return 0;
      case WM_POINTERDOWN:
        if (!self->pointer_ && !self->close_pending_ &&
            self->mouse_press_ == MousePress::kIdle) {
          self->pointer_ = GET_POINTERID_WPARAM(wparam);
          if (self->finish_input_)
            self->dismiss_(self->context_);
        }
        return 0;
      case WM_POINTERUP:
        if (self->pointer_ == GET_POINTERID_WPARAM(wparam)) {
          self->pointer_ = 0;
          if (self->close_pending_) {
            self->RetireLostMousePress();
            if (self->mouse_press_ == MousePress::kIdle)
              self->Destroy();
          } else if (self->finish_input_) {
            self->finish_input_(self->context_, true);
          } else {
            self->dismiss_(self->context_);
          }
        }
        return 0;
      case WM_POINTERCAPTURECHANGED:
        if (self->pointer_ && self->pointer_ == GET_POINTERID_WPARAM(wparam)) {
          self->pointer_ = 0;
          if (self->finish_input_ && !self->close_pending_) {
            self->finish_input_(self->context_, false);
            return 0;
          }
        }
        if (self->close_pending_ && self->mouse_press_ == MousePress::kIdle &&
            !self->pointer_) {
          self->Destroy();
        }
        return 0;
      case WM_NCDESTROY:
        if (self->window_ == window)
          self->window_ = nullptr;
        SetWindowLongPtrW(window, GWLP_USERDATA, 0);
        break;
    }
    return DefWindowProcW(window, message, wparam, lparam);
  }

  int top_inset_ = 0;
  std::optional<RECT> client_bounds_;
  HWND owner_;
  void* context_;
  void (*dismiss_)(void*);
  double opacity_;
  HWND window_ = nullptr;
  UINT32 pointer_ = 0;
  enum class MousePress { kIdle, kPressed, kCaptureLost };
  MousePress mouse_press_ = MousePress::kIdle;
  void (*finish_input_)(void*, bool released) = nullptr;
  int mouse_button_ = VK_LBUTTON;
  bool close_pending_ = false;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_COMMAND_SCRIM_H_
