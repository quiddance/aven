#ifndef AVEN_WINDOWS_SETTINGS_DIAGNOSTICS_BRIDGE_H_
#define AVEN_WINDOWS_SETTINGS_DIAGNOSTICS_BRIDGE_H_

#include "ui_bridge.h"

namespace aven {

// A settings caller can only inspect, change consent or clear the log.
// Payloads and delivery destinations are never accepted from the presentation.
enum class DiagnosticsAction : int32_t { kRead, kEnable, kDisable, kClear };
using DiagnosticsControl = bool (*)(void*,
                                    HWND,
                                    DiagnosticsAction,
                                    void*,
                                    void (*)(void*, const char*));
struct DiagnosticsSettingsApi {
  uint32_t size;
  bool (*bind)(HWND, void*, DiagnosticsControl);
  bool (*admit)(HWND, void*, HWND, bool);
};
using GetDiagnosticsSettings = const DiagnosticsSettingsApi* (*)();
inline constexpr char kDiagnosticsSettingsSymbol[] =
    "AvenGetDiagnosticsSettings1";

}  // namespace aven

#endif
