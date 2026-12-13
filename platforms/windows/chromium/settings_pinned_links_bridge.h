#ifndef AVEN_WINDOWS_SETTINGS_PINNED_LINKS_BRIDGE_H_
#define AVEN_WINDOWS_SETTINGS_PINNED_LINKS_BRIDGE_H_
#include "ui_bridge.h"
namespace aven {
struct PinnedLinksSettingsCallbacks {
  bool (*read)(void*, HWND settings, bool* value);
  bool (*change)(void*, HWND settings, bool expected, bool value);
  bool complete() const { return read && change; }
  bool operator==(const PinnedLinksSettingsCallbacks&) const = default;
};
struct PinnedLinksSettingsApi {
  uint32_t version, size;
  bool (*bind)(HWND owner, void* context, PinnedLinksSettingsCallbacks);
  bool (*admit)(HWND owner, void* context, HWND settings, bool editing);
  bool (*refresh)(HWND owner, void* context);
};
using GetPinnedLinksSettingsApi = const PinnedLinksSettingsApi* (*)();
inline constexpr char kGetPinnedLinksSettingsSymbol[] =
    "AvenGetPinnedLinksSettingsApi1";
// Optional Links preference for clients with the standalone Glance launcher.
using BindGlanceModifier = bool (*)(HWND, void*, PinnedLinksSettingsCallbacks);
inline constexpr char kBindGlanceModifierSymbol[] =
    "AvenBindGlanceModifierSettings1";
struct GlanceArchiveCallbacks {
  bool (*read)(void*, HWND settings, int32_t* hours);
  bool (*change)(void*, HWND settings, int32_t expected, int32_t hours);
  bool complete() const { return read && change; }
  bool operator==(const GlanceArchiveCallbacks&) const = default;
};
using BindGlanceArchive = bool (*)(HWND, void*, GlanceArchiveCallbacks);
inline constexpr char kBindGlanceArchiveSymbol[] =
    "AvenBindGlanceArchiveSettings1";
}  // namespace aven
#endif
