#ifndef AVEN_WINDOWS_CHROMIUM_PRIVATE_WINDOW_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_PRIVATE_WINDOW_BRIDGE_H_

#include "ui_bridge.h"

namespace aven {

struct PrivateWindowKey {
  HWND window;
  uint64_t generation;
  bool operator==(const PrivateWindowKey&) const = default;
};

struct PrivateWindowCallbacks {
  UiCallbacks browser;
  void (*closed)(void*, PrivateWindowKey, bool return_focus);
  void (*unload_result)(void*, PrivateWindowKey, uint64_t prompt, bool allow);
};

struct PrivateWindowPage {
  const wchar_t* title;
  const wchar_t* address;
  const wchar_t* status;
  bool back;
  bool forward;
  bool insecure;
  bool mounted;
  bool ready;
};

struct PrivateWindowApi {
  void (*bind)(void*, void (*open)(void*));
  PrivateWindowKey (*open)(HWND owner, bool right, PrivateWindowCallbacks);
  void (*activate)(PrivateWindowKey);
  void (*close)(PrivateWindowKey);
  bool (*park_primary)(HWND owner, PrivateWindowKey);
  bool (*restore_primary)(HWND owner, bool activate);
  void (*update)(PrivateWindowKey, PrivateWindowPage);
  void (*sidebar)(PrivateWindowKey, bool visible);
  void (*command_bar)(PrivateWindowKey, const wchar_t* text);
  void (*unload)(PrivateWindowKey, uint64_t prompt, bool reload);
};

using GetPrivateWindowApi = const PrivateWindowApi* (*)();
inline constexpr char kGetPrivateWindowApiSymbol[] = "AvenGetPrivateWindowApi1";

}  // namespace aven

#endif
