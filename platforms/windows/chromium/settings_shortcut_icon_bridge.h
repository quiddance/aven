#ifndef AVEN_WINDOWS_SETTINGS_SHORTCUT_ICON_BRIDGE_H_
#define AVEN_WINDOWS_SETTINGS_SHORTCUT_ICON_BRIDGE_H_

#include "ui_bridge.h"
#include "application_quit_bridge.h"

namespace aven {

struct ApplicationIconDisplay {
  const char* selected;
  const wchar_t* status;
};
using ApplicationIconSnapshot = void (*)(void*, const ApplicationIconDisplay&);
using ShortcutCatalogSnapshot = void (*)(void*, const char* json);
using IntegrationQuery = bool (*)(void*, const char*, void*, ShortcutCatalogSnapshot);
struct SettingsShortcutIconCallbacks {
  bool (*read_icon)(void*, HWND settings, void*, ApplicationIconSnapshot);
  bool (*set_icon)(void*,
                   HWND settings,
                   const char* expected,
                   const char* choice,
                   void*,
                   void (*error)(void*, const wchar_t*));
  bool (*read_shortcuts)(void*,
                         HWND,
                         const char* query,
                         void*,
                         ShortcutCatalogSnapshot) = nullptr;
  bool (*set_shortcut)(void*,
                       HWND,
                       const char* token,
                       int32_t action,
                       const char* command,
                       const char* key,
                       uint64_t modifiers,
                       void*,
                       void (*error)(void*, const wchar_t*)) = nullptr;
  bool (*record_shortcut)(void*,
                          HWND,
                          const char* token,
                          const char* command) = nullptr;
  void (*cancel_recording)(void*, HWND) = nullptr;
  bool operator==(const SettingsShortcutIconCallbacks&) const = default;
};
// One complete pre-delivery Settings domain. Old deployed tables are unchanged;
// Native checks this version, size and every entry before taking shortcut
// input.
struct BrowserShortcutLabel {
  const char* command;
  const wchar_t* label;
};
// Ticket zero prepares the current page. A nonzero ticket requests the
// prepared page after the menu closes. The owner is an opaque presentation.
using PageShareMenuCallback = uint64_t (*)(void*, ShortcutRouteKey, uint64_t);

// A query only reports availability. Activation requests confirmation.
using ClearArchiveMenuCallback = bool (*)(ShortcutRouteKey, bool activate);

enum class DeveloperAction : uint8_t {
  kToggle,
  kLocation,
  kCopy,
  kVisible,
  kRegion,
  kConsole,
  kNetwork,
  kInspect,
  kPerformance,
  kSources
};

// Borrowed during binding. Copy the display text, retain only the ticket
// and revalidate the selected document before executing any action.
struct DeveloperBarDisplay {
  const wchar_t* address;
  uint64_t ticket;
  bool enabled;
  bool tools_allowed;
  void (*invoke)(ShortcutRouteKey, uint64_t, DeveloperAction);
};

enum class CaptureAction : uint8_t {
  kCancel,
  kHover,
  kElement,
  kCrop,
  kHue,
  kWallpaper,
  kCopy,
  kSave,
  kLibrary,
  kRetake
};
struct CaptureRect {
  double x, y, width, height;
};
enum class CaptureEvent : uint8_t {
  kSelect,
  kHighlight,
  kPreview,
  kError,
  kClose
};
// Pixels are borrowed for the synchronous display call only. All return
// actions identify the capture, including replies from the element picker.
struct CaptureDisplay {
  CaptureEvent event;
  uint64_t serial;
  CaptureRect rect;
  const uint8_t* pixels;
  int width, height;
  bool region;
  const wchar_t* message;
  void (*act)(ShortcutRouteKey, uint64_t, CaptureAction, CaptureRect);
};

struct PinnedSettingsShortcutIconApi {
  uint32_t version;
  uint32_t size;
  bool (*bind)(HWND owner, void* context, SettingsShortcutIconCallbacks);
  bool (*admit)(HWND owner, void* context, HWND settings, bool write);
  bool (*validate_icon)(const char* choice);
  bool (*apply_icon)(const char* choice);
  bool (*bind_route)(ShortcutRouteKey key,
                     void* owner,
                     PageShareMenuCallback,
                     ClearArchiveMenuCallback,
                     const DeveloperBarDisplay*);
  bool (*can_route)(ShortcutRouteKey key, const char* command);
  bool (*perform_ui)(ShortcutRouteKey key, const char* command);
  bool (*record_state)(HWND owner,
                       void* context,
                       HWND settings,
                       const char* command,
                       bool recording,
                       const wchar_t* error);
  bool (*refresh_shortcuts)(HWND owner, void* context);
  bool (*admit_shortcuts)(HWND owner, void* context, HWND settings, bool write);
  // One pre-delivery application-close extension on the same94 domain.
  // All three entries are required together; no old91/87 table is changed.
  bool (*quit_ui)(ShortcutRouteKey source,
                  const PreparedCloseKey&,
                  int32_t action);
  bool (*quit_draft)(ShortcutRouteKey source,
                     const PreparedCloseKey&,
                     void*,
                     void (*visit)(void*,
                                   const SpaceStyleDisplay*,
                                   const SpaceStyleDisplay*));
  bool (*confirm_application_quit)(ShortcutRouteKey source,
                                   const PreparedCloseKey&,
                                   bool restore_session,
                                   bool can_close_tab,
                                   void*,
                                   void (*resolved)(void*, QuitAction, bool));
  bool (*labels)(ShortcutRouteKey, const BrowserShortcutLabel*, size_t);
  bool (*bind_integrations)(HWND, void*, IntegrationQuery);
  bool (*capture)(ShortcutRouteKey, const CaptureDisplay&);
};
inline constexpr uint32_t kPinnedSettingsShortcutIconVersion = 6;
using GetPinnedSettingsShortcutIconApi =
    const PinnedSettingsShortcutIconApi* (*)();
inline constexpr char kGetPinnedSettingsShortcutIconSymbol[] =
    "AvenGetPinnedSettingsShortcutIconApi1";

}  // namespace aven
#endif
