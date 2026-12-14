#ifndef AVEN_WINDOWS_CHROMIUM_DEBUGGING_SETTINGS_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_DEBUGGING_SETTINGS_BRIDGE_H_

#include <stdint.h>
#include <windows.h>

namespace aven {

// Shared only between the native Windows owner and its WinUI presentation.
// No endpoint, permission or client identity is persisted by the editor.
enum class DebuggingAction { kRead, kEnable, kDisable, kCopy };
struct DebuggingState {
  bool allowed = false;
  bool enabled = false;
  bool private_open = false;
  bool connected = false;
  wchar_t endpoint[96] = {};
};

using DebuggingControl = bool (*)(void*,
                                  HWND,
                                  DebuggingAction,
                                  DebuggingState*);
struct DebuggingRequest {
  uint64_t token;
  bool (*pending)(uint64_t);
  void (*answer)(uint64_t, bool);
};
struct DebuggingSettingsApi {
  uint32_t size;
  bool (*bind)(HWND, void*, DebuggingControl);
  bool (*admit)(HWND, void*, HWND, bool);
  bool (*prompt)(HWND, void*, DebuggingRequest);
};

using GetDebuggingSettingsApi = const DebuggingSettingsApi* (*)();
inline constexpr char kDebuggingSettingsSymbol[] = "AvenGetDebuggingSettings1";

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_DEBUGGING_SETTINGS_BRIDGE_H_
