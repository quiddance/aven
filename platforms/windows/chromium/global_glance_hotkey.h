#ifndef AVEN_WINDOWS_GLOBAL_GLANCE_HOTKEY_H_
#define AVEN_WINDOWS_GLOBAL_GLANCE_HOTKEY_H_
#include <windows.h>
#include <cstdint>
#include <optional>
#include <utility>
#include "base/functional/callback.h"
namespace aven {
// One private message-only HWND on the existing owning UI sequence. It owns no
// browser/profile/process lifetime and receives no ordinary keyboard input.
class GlobalGlanceHotKey final {
 public:
  struct Chord {
    UINT key = 0, modifiers = 0;
    uint64_t generation = 0;
    bool operator==(const Chord&) const = default;
  };
  GlobalGlanceHotKey(base::RepeatingCallback<void(uint64_t)> pressed,
                     base::RepeatingCallback<void(const wchar_t*)> failed);
  ~GlobalGlanceHotKey();
  bool Sync(std::optional<Chord> desired) {
    if (registered_ && armed_ && desired == chord_)
      return true;
    if (!Unregister(true))
      return false;
    if (!desired)
      return true;
    // An already queued WM_HOTKEY can outlive a recording pause or rebind,
    // even when the same virtual key is registered again.
    if (!desired->key || !EnsureWindow() ||
        !RegisterHotKey(window_, ++registration_id_,
                        desired->modifiers | MOD_NOREPEAT, desired->key)) {
      failed_.Run(
          L"The Glance shortcut is already in use or could not be registered. "
          L"Choose another shortcut or disable the other app's global "
          L"shortcut, then try again.");
      return false;
    }
    chord_ = desired;
    registered_ = true;
    armed_ = true;
    return true;
  }
  bool registered() const { return registered_ && armed_; }
  bool Matches(const std::optional<Chord>& current) const {
    return registered() && chord_ == current;
  }
  bool released() const { return !registered_; }

 private:
  static LRESULT CALLBACK Message(HWND window,
                                  UINT message,
                                  WPARAM wparam,
                                  LPARAM lparam) {
    auto* self = reinterpret_cast<GlobalGlanceHotKey*>(
        GetWindowLongPtrW(window, GWLP_USERDATA));
    if (message == WM_NCCREATE) {
      self = static_cast<GlobalGlanceHotKey*>(
          reinterpret_cast<CREATESTRUCTW*>(lparam)->lpCreateParams);
      SetWindowLongPtrW(window, GWLP_USERDATA,
                        reinterpret_cast<LONG_PTR>(self));
    }
    if (self && message == WM_HOTKEY && wparam == self->registration_id_ &&
        self->registered_ && self->armed_ && self->chord_ &&
        LOWORD(lparam) == self->chord_->modifiers &&
        HIWORD(lparam) == self->chord_->key) {
      const auto generation = self->chord_->generation;
      const auto pressed = self->pressed_;
      pressed.Run(generation);
      return 0;
    }
    if (self && message == WM_NCDESTROY) {
      self->window_ = nullptr;
      self->registered_ = self->armed_ = false;
      self->chord_.reset();
      SetWindowLongPtrW(window, GWLP_USERDATA, 0);
    }
    return DefWindowProcW(window, message, wparam, lparam);
  }
  bool EnsureWindow() {
    // Win32 reserves IDs above 0xbfff. Retire the old message target before
    // issuing the first ID on a new one.
    if (registration_id_ == 0xbfff) {
      if (window_ && !DestroyWindow(window_))
        return false;
      registration_id_ = 0;
    }
    if (window_)
      return true;
    const auto instance = GetModuleHandleW(nullptr);
    WNDCLASSW type{};
    type.lpfnWndProc = Message;
    type.hInstance = instance;
    type.lpszClassName = L"AvenLinksGlobalHotKey1";
    if (!RegisterClassW(&type) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS)
      return false;
    WNDCLASSW existing{};
    if (!GetClassInfoW(instance, type.lpszClassName, &existing) ||
        existing.lpfnWndProc != Message)
      return false;
    window_ = CreateWindowExW(0, type.lpszClassName, L"", 0, 0, 0, 0, 0,
                              HWND_MESSAGE, nullptr, instance, this);
    return window_ != nullptr;
  }
  bool Unregister(bool report) {
    armed_ = false;
    if (registered_ && window_ &&
        !UnregisterHotKey(window_, registration_id_) &&
        GetLastError() != ERROR_HOTKEY_NOT_REGISTERED) {
      if (report)
        failed_.Run(
            L"Windows could not release the Glance shortcut. It is disarmed in "
            L"Aven; Aven will retry releasing it. Close Aven if the shortcut "
            L"remains captured.");
      return false;
    }
    registered_ = false;
    chord_.reset();
    return true;
  }
  HWND window_ = nullptr;
  UINT registration_id_ = 0;
  std::optional<Chord> chord_;
  bool registered_ = false, armed_ = false;
  base::RepeatingCallback<void(uint64_t)> pressed_;
  base::RepeatingCallback<void(const wchar_t*)> failed_;
};
}  // namespace aven
#endif
