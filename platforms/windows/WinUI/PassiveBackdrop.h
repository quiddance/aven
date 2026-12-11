#ifndef AVEN_WINDOWS_WINUI_PASSIVE_BACKDROP_H_
#define AVEN_WINDOWS_WINUI_PASSIVE_BACKDROP_H_

#include <windows.h>
#include <commctrl.h>
#include <winrt/Microsoft.UI.Interop.h>
#include <winrt/Microsoft.UI.Content.h>
#include <winrt/Microsoft.UI.Xaml.Hosting.h>

namespace aven::winui {

// The controls' Island must keep its page aperture for native pointer routing.
// An inert sibling paints beneath that aperture without accepting input.
class PassiveBackdrop {
 public:
  ~PassiveBackdrop() { Close(); }

  void Open(HWND owner, const UIElement& content) {
    if (window_ || !owner || !content)
      throw_hresult(E_INVALIDARG);
    window_ = CreateWindowExW(
        WS_EX_NOREDIRECTIONBITMAP | WS_EX_NOACTIVATE | WS_EX_TRANSPARENT,
        L"STATIC", L"", WS_CHILD, 0, 0, 1, 1, owner, nullptr,
        GetModuleHandleW(nullptr), nullptr);
    if (!window_)
      throw_last_error();
    if (!Configure(window_))
      throw_last_error();
    source_ = Microsoft::UI::Xaml::Hosting::DesktopWindowXamlSource();
    source_.Initialize(Microsoft::UI::GetWindowIdFromWindow(window_));
    site_ = source_.SiteBridge();
    source_.Content(content);
    if (!ConfigureChildren())
      throw_hresult(E_FAIL);
    Resize();
    site_.Show();
    ShowWindow(window_, SW_SHOWNOACTIVATE);
  }

  Microsoft::UI::Xaml::Hosting::DesktopWindowXamlSource Source() const {
    return source_;
  }

  void Resize() {
    if (!window_ || !IsWindow(window_))
      return;
    RECT client{};
    if (!GetClientRect(GetParent(window_), &client))
      throw_last_error();
    if (client.right <= 0 || client.bottom <= 0)
      return;
    RECT current{};
    if (GetClientRect(window_, &current) && EqualRect(&current, &client) &&
        !GetWindow(window_, GW_HWNDNEXT))
      return;
    if (!SetWindowPos(window_, HWND_BOTTOM, 0, 0, client.right, client.bottom,
                      SWP_NOACTIVATE))
      throw_last_error();
    site_.MoveAndResize({0, 0, client.right, client.bottom});
  }

  void Close() noexcept {
    try {
      if (source_)
        source_.Close();
    } catch (const hresult_error& error) {
      OutputDebugStringW(error.message().c_str());
    }
    site_ = nullptr;
    source_ = nullptr;
    if (window_ && IsWindow(window_))
      DestroyWindow(window_);
    window_ = nullptr;
  }

 private:
  bool Configure(HWND child) {
    DWORD process = 0;
    if ((child != window_ && !IsChild(window_, child)) ||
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

  bool ConfigureChildren() {
    struct State {
      PassiveBackdrop* self;
      unsigned count = 0;
      bool ok = true;
    } state{this};
    EnumChildWindows(
        window_,
        [](HWND child, LPARAM context) -> BOOL {
          auto& state = *reinterpret_cast<State*>(context);
          state.ok = ++state.count <= 32 && state.self->Configure(child);
          return state.ok;
        },
        reinterpret_cast<LPARAM>(&state));
    return state.ok;
  }

  static LRESULT CALLBACK InertProcedure(HWND window,
                                         UINT message,
                                         WPARAM wparam,
                                         LPARAM lparam,
                                         UINT_PTR id,
                                         DWORD_PTR data) {
    auto* self = reinterpret_cast<PassiveBackdrop*>(data);
    if (message == WM_NCHITTEST)
      return HTTRANSPARENT;
    if (message == WM_MOUSEACTIVATE)
      return MA_NOACTIVATE;
    if (message == WM_POINTERACTIVATE)
      return PA_NOACTIVATE;
    if (message == WM_PARENTNOTIFY && LOWORD(wparam) == WM_CREATE &&
        self->site_ && !self->ConfigureChildren())
      ShowWindow(self->window_, SW_HIDE);
    if (message == WM_NCDESTROY) {
      RemoveWindowSubclass(window, InertProcedure, id);
      if (window == self->window_)
        self->window_ = nullptr;
    }
    return DefSubclassProc(window, message, wparam, lparam);
  }

  HWND window_ = nullptr;
  Microsoft::UI::Xaml::Hosting::DesktopWindowXamlSource source_{nullptr};
  Microsoft::UI::Content::DesktopChildSiteBridge site_{nullptr};
};

}  // namespace aven::winui

#endif
