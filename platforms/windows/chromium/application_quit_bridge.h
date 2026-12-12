#ifndef AVEN_WINDOWS_APPLICATION_QUIT_BRIDGE_H_
#define AVEN_WINDOWS_APPLICATION_QUIT_BRIDGE_H_

#include "ui_bridge.h"

namespace aven {

struct PreparedCloseKey;
enum class QuitAction : int32_t { kCancel, kQuit, kCloseCurrentTab };
enum class ApplicationQuitUiAction : int32_t { kBusy, kRestore, kActivate };

struct ShortcutRouteKey {
  HWND window = nullptr;
  HWND parent = nullptr;
#if defined(AVEN_DESKTOP)
  RAW_PTR_EXCLUSION
#endif
  void* context = nullptr;
  uint64_t generation = 0;
  int32_t scope = 0;
  bool operator==(const ShortcutRouteKey&) const = default;
};

// Quit delivery must not depend on the unrelated Settings/shortcut capability.
struct ApplicationQuitUiApi {
  uint32_t version;
  uint32_t size;
  bool (*bind)(ShortcutRouteKey, bool (*request)(ShortcutRouteKey));
  bool (*quit_ui)(ShortcutRouteKey, const PreparedCloseKey&, int32_t action);
  bool (*quit_draft)(ShortcutRouteKey,
                     const PreparedCloseKey&,
                     void*,
                     void (*visit)(void*,
                                   const SpaceStyleDisplay*,
                                   const SpaceStyleDisplay*));
  // True owns one eventual completion; false calls none.
  bool (*confirm_application_quit)(ShortcutRouteKey,
                                   const PreparedCloseKey&,
                                   bool restore_session,
                                   bool can_close_tab,
                                   void*,
                                   void (*resolved)(void*, QuitAction, bool));
};
inline constexpr uint32_t kApplicationQuitUiVersion = 1;
using GetApplicationQuitUiApi = const ApplicationQuitUiApi* (*)();
inline constexpr char kGetApplicationQuitUiSymbol[] =
    "AvenGetApplicationQuitUiApi1";

}  // namespace aven

#endif  // AVEN_WINDOWS_APPLICATION_QUIT_BRIDGE_H_
