#ifndef AVEN_WINDOWS_SETTINGS_GLANCE_LAUNCHER_BRIDGE_H_
#define AVEN_WINDOWS_SETTINGS_GLANCE_LAUNCHER_BRIDGE_H_
#include "ui_bridge.h"
namespace aven {
// Optional launcher only; it does not claim global or external-link support.
struct GlanceLauncherCallbacks {
  bool (*read)(void*, HWND settings, bool* available);
  bool (*open)(void*,
               HWND settings,
               void*,
               void (*error)(void*, const wchar_t*));
  bool complete() const { return read && open; }
  bool operator==(const GlanceLauncherCallbacks&) const = default;
};
struct GlanceLauncherSettingsApi {
  uint32_t version, size;
  bool (*bind)(HWND owner, void* context, GlanceLauncherCallbacks);
  bool (*admit)(HWND owner, void* context, HWND settings, bool editing);
  bool (*refresh)(HWND owner, void* context);
  bool (*hide)(HWND owner, void* context, HWND settings);
};
using GetGlanceLauncherSettingsApi = const GlanceLauncherSettingsApi* (*)();
inline constexpr char kGetGlanceLauncherSettingsSymbol[] =
    "AvenGetGlanceLauncherSettingsApi1";
// Optional extension for launchers that support global registration without
// requiring the rest of the Links editor. Snapshot strings are borrowed only
// for the duration of the synchronous visit.
using GlanceShortcutSnapshot = void (*)(void*,
                                        bool enabled,
                                        bool available,
                                        const wchar_t* shortcut,
                                        const wchar_t* status);
struct GlanceShortcutCallbacks {
  bool (*read)(void*, HWND, void*, GlanceShortcutSnapshot);
  bool (*change)(void*,
                 HWND,
                 bool expected,
                 bool value,
                 void*,
                 void (*report)(void*, const wchar_t*));
  bool complete() const { return read && change; }
  bool operator==(const GlanceShortcutCallbacks&) const = default;
};
using BindGlanceShortcut = bool (*)(HWND, void*, GlanceShortcutCallbacks);
inline constexpr char kBindGlanceShortcutSymbol[] =
    "AvenBindGlanceShortcutSettings1";
}  // namespace aven
#endif
