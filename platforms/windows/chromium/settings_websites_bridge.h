#ifndef AVEN_WINDOWS_SETTINGS_WEBSITES_BRIDGE_H_
#define AVEN_WINDOWS_SETTINGS_WEBSITES_BRIDGE_H_
#include "ui_bridge.h"
namespace aven {
struct WebsiteSettingsCallbacks {
  bool (*read_websites)(void*, HWND, void*, WebsiteProfileSnapshot);
  bool (*can_assign_website)(void*, HWND, const wchar_t*, const char*);
  bool (*assign_website)(void*,
                         HWND,
                         const wchar_t*,
                         const char* expected,
                         const char* profile,
                         void*,
                         void (*)(void*, const wchar_t*));
  bool complete() const {
    return read_websites && can_assign_website && assign_website;
  }
  bool operator==(const WebsiteSettingsCallbacks&) const = default;
};
struct PinnedWebsiteSettingsApi {
  uint32_t version, size;
  bool (*bind)(HWND, void*, WebsiteSettingsCallbacks);
  bool (*admit)(HWND, void*, HWND settings, bool editing);
  bool (*refresh)(HWND, void*);
};
using GetPinnedWebsiteSettingsApi = const PinnedWebsiteSettingsApi* (*)();
inline constexpr char kGetPinnedWebsiteSettingsSymbol[] =
    "AvenGetPinnedWebsiteSettingsApi1";
}  // namespace aven
#endif
