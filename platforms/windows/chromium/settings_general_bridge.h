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

template <typename StyleCallbacks>
struct GeneralSettingsCallbacksFor {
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
  StyleCallbacks styles{};

  template <typename T>
  GeneralSettingsCallbacksFor<T> WithStyles(T callbacks) const {
    return {read,
            set_restore_session,
            set_warn_before_quitting,
            set_automatic_updates,
            check_updates,
            restart_update,
            open_default_apps,
            callbacks};
  }
};
using GeneralSettingsCallbacks =
    GeneralSettingsCallbacksFor<SiteStyleSettingsCallbacks>;
using GeneralSettingsCallbacksV2 =
    GeneralSettingsCallbacksFor<SiteStyleSettingsCallbacksV2>;

template <typename General>
using OpenGeneralSettings = bool (*)(HWND,
                                     void*,
                                     SettingsValues,
                                     uint32_t,
                                     bool (*)(void*, Setting, bool),
                                     void (*)(void*),
                                     SearchProviderSettingsCallbacks,
                                     NativeSearchSettingsCallbacks,
                                     NativeDownloadSettingsCallbacks,
                                     General);

using OpenSettingsWithEditor = OpenGeneralSettings<GeneralSettingsCallbacks>;
inline constexpr char kOpenSettingsWithEditorSymbol[] =
    "AvenOpenSettingsWithSiteEditor1";

// Additive capability: all preceding Settings tables/values stay unchanged.
struct PinnedSettingsGeneralApi {
  uint32_t version;
  uint32_t size;
  OpenGeneralSettings<GeneralSettingsCallbacksV2> open;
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

// The V2 table takes callbacks by value. Only the new named entry point
// accepts the larger site editor payload, in either direction of version skew.
inline bool OpenCompatibleGeneralSettings(
    const PinnedSettingsGeneralApi& api,
    OpenSettingsWithEditor with_editor,
    HWND owner,
    void* context,
    SettingsValues values,
    uint32_t supported,
    bool (*apply)(void*, Setting, bool),
    void (*closed)(void*),
    SearchProviderSettingsCallbacks providers,
    NativeSearchSettingsCallbacks search,
    NativeDownloadSettingsCallbacks downloads,
    GeneralSettingsCallbacks callbacks) {
  if (with_editor) {
    return with_editor(owner, context, values, supported, apply, closed,
                       providers, search, downloads, callbacks);
  }
  return api.open(
      owner, context, values, supported, apply, closed, providers, search,
      downloads,
      callbacks.WithStyles<SiteStyleSettingsCallbacksV2>(callbacks.styles));
}

}  // namespace aven

#endif  // AVEN_WINDOWS_SETTINGS_GENERAL_BRIDGE_H_
