#ifndef AVEN_WINDOWS_SETTINGS_CONTENT_BLOCKING_BRIDGE_H_
#define AVEN_WINDOWS_SETTINGS_CONTENT_BLOCKING_BRIDGE_H_

#include "ui_bridge.h"
namespace aven {
enum class ContentBlockingAction {
  kAds,
  kTrackers,
  kAddSite,
  kSetSite,
  kRemoveSite
};
struct ContentBlockingSettingsCallbacks {
  // One synchronous state, then copied rows. No sink is retained.
  bool (*read)(void*,
               HWND,
               void*,
               void (*state)(void*, bool, bool, bool),
               void (*row)(void*, const char*, bool, bool));
  bool (*change)(void*,
                 HWND,
                 ContentBlockingAction,
                 const char*,
                 bool,
                 bool,
                 void*,
                 void (*error)(void*, const wchar_t*));
  bool operator==(const ContentBlockingSettingsCallbacks&) const = default;
};
struct ContentBlockingSettingsApi {
  uint32_t version, size;
  bool (*bind)(HWND owner, void* context, ContentBlockingSettingsCallbacks);
  bool (*admit)(HWND owner, void* context, HWND settings, bool write);
};
using GetContentBlockingSettingsApi = const ContentBlockingSettingsApi* (*)();
inline constexpr char kGetContentBlockingSettingsSymbol[] =
    "AvenGetContentBlockingSettingsApi1";
}  // namespace aven
#endif
