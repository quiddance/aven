#ifndef AVEN_WINDOWS_SETTINGS_GENERAL_BRIDGE_H_
#define AVEN_WINDOWS_SETTINGS_GENERAL_BRIDGE_H_

#include "ui_bridge.h"
#include "application_quit_bridge.h"
#include "settings_site_styles_bridge.h"

namespace aven {

struct GeneralSettingsDisplay {
  bool restore_session;
  bool can_restore_session;
  bool can_open_default_apps;
  bool warn_before_quitting;
  bool can_warn_before_quitting;
  const wchar_t* status;
  bool automatic_updates;
  bool can_automatic_updates;
  bool can_check_updates;
  bool update_ready;
  bool can_restart_update;
  const wchar_t* update_status;
};
using GeneralSettingsSnapshot = void (*)(void* sink,
                                         const GeneralSettingsDisplay&);

struct GeneralSettingsCallbacks {
  // Background reads belong to the exact existing Settings HWND/context.
  // True calls one copying sink synchronously; false calls none.
  bool (*read)(void*, HWND settings, void* sink, GeneralSettingsSnapshot);
  // User actions recheck owner, thread, foreground and Settings lifetime.
  // Preference writes reread their effective saved value before returning.
  bool (*set_restore_session)(void*,
                              HWND settings,
                              bool,
                              void* sink,
                              void (*error)(void*, const wchar_t*));
  bool (*set_warn_before_quitting)(void*,
                                   HWND settings,
                                   bool,
                                   void* sink,
                                   void (*error)(void*, const wchar_t*));
  bool (*set_automatic_updates)(void*,
                                HWND,
                                bool,
                                void*,
                                void (*error)(void*, const wchar_t*));
  bool (*check_updates)(void*,
                        HWND,
                        void*,
                        void (*error)(void*, const wchar_t*));
  bool (*restart_update)(void*,
                         HWND,
                         void*,
                         void (*error)(void*, const wchar_t*));
  // Opens the Windows-owned choice surface; never claims default assignment.
  bool (*open_default_apps)(void*,
                            HWND settings,
                            void* sink,
                            void (*error)(void*, const wchar_t*));
  SiteStyleSettingsCallbacks styles{};
};

// Additive capability: all preceding Settings tables/values stay unchanged.
struct PinnedSettingsGeneralApi {
  uint32_t version;
  uint32_t size;
  bool (*open)(HWND owner,
               void* context,
               SettingsValues,
               uint32_t supported_controls,
               bool (*apply)(void*, Setting, bool),
               void (*closed)(void*),
               SearchProviderSettingsCallbacks,
               NativeSearchSettingsCallbacks,
               NativeDownloadSettingsCallbacks,
               GeneralSettingsCallbacks);
  bool (*refresh)(HWND owner, void* context);
  bool (*close)(HWND owner, void* context);
  // True owns one eventual completion; false calls none. Cancellation never
  // approves closing. The native owner remains responsible for page unload.
  bool (*confirm_quit)(HWND owner,
                       void* context,
                       bool restore_session,
                       bool can_close_tab,
                       void* result_context,
                       void (*resolved)(void*, QuitAction, bool ask_again));
  bool (*edit_current)(HWND owner, void* context);
};
using GetPinnedSettingsGeneralApi = const PinnedSettingsGeneralApi* (*)();
inline constexpr char kGetPinnedSettingsGeneralApiSymbol[] =
    "AvenGetPinnedSettingsGeneralApi1";
inline constexpr uint32_t kPinnedSettingsGeneralVersion = 2;

}  // namespace aven

#endif  // AVEN_WINDOWS_SETTINGS_GENERAL_BRIDGE_H_
