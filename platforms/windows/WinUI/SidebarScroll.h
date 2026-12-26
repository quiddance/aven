#ifndef AVEN_WINDOWS_WINUI_SIDEBAR_SCROLL_H_
#define AVEN_WINDOWS_WINUI_SIDEBAR_SCROLL_H_

#include <windows.h>
#include <memory>
#include <string>

#include "../../desktop/prototype/aven_core_bridge.h"

namespace aven::winui {

// The browser owns the loaded bridge for the lifetime of the shell. An older
// bridge leaves the viewer alone, including in standalone component hosts.
class SidebarScroll {
 public:
  bool Connect() {
    if (handle_)
      return true;
    const auto core = GetModuleHandleW(L"AvenCoreDesktopBridge.dll");
    if (!core)
      return false;
    const auto create =
        reinterpret_cast<decltype(&aven_core_sidebar_scroll_create)>(
            GetProcAddress(core, "aven_core_sidebar_scroll_create"));
    const auto destroy =
        reinterpret_cast<decltype(&aven_core_sidebar_scroll_destroy)>(
            GetProcAddress(core, "aven_core_sidebar_scroll_destroy"));
    save_ = reinterpret_cast<decltype(save_)>(
        GetProcAddress(core, "aven_core_sidebar_scroll_save"));
    restore_ = reinterpret_cast<decltype(restore_)>(
        GetProcAddress(core, "aven_core_sidebar_scroll_restore"));
    if (create && destroy && save_ && restore_)
      handle_ = Handle(create(), destroy);
    return !!handle_;
  }

  void Reset() { handle_.reset(); }

  void Save(const std::string& space, double offset) const {
    if (handle_)
      save_(handle_.get(), space.c_str(), offset);
  }

  double Restore(const std::string& space, double maximum) const {
    return handle_ ? restore_(handle_.get(), space.c_str(), maximum) : 0;
  }

 private:
  using Handle =
      std::unique_ptr<void, decltype(&aven_core_sidebar_scroll_destroy)>;
  Handle handle_{nullptr, nullptr};
  decltype(&aven_core_sidebar_scroll_save) save_ = nullptr;
  decltype(&aven_core_sidebar_scroll_restore) restore_ = nullptr;
};

}  // namespace aven::winui
#endif
