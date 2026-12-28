#ifndef AVEN_WINDOWS_SETTINGS_SITE_STYLES_BRIDGE_H_
#define AVEN_WINDOWS_SETTINGS_SITE_STYLES_BRIDGE_H_

#include <windows.h>
#if defined(AVEN_DESKTOP)
#include "aven_desktop/site_style_core_bridge.h"
#else
#include "../../desktop/prototype/site_style_core_bridge.h"
#endif

namespace aven {
// Action values are the Core site-script command numbers.
enum class SiteScriptAction : int32_t {
  kSaveDisabled = 0,
  kEnable = 1,
  kDisable = 2,
  kDelete = 3,
  kRun = 4
};
enum class SiteScriptResult { kRefused, kNeedsConfirmation, kAccepted };
struct SiteEditorDisplay {
  const wchar_t* origin;
  const wchar_t* profile;
  const wchar_t* source;
  bool saved;
  bool enabled;
  const wchar_t* reason;
  bool can_run;
  double hue;
  double strength;
  bool can_preview;
  bool pending_revocation = false;
};

// Borrowed strings/rows are copied synchronously. All actions re-admit the
// exact Settings owner. Draft release is independent of window lifetime.
struct SiteStyleSettingsCallbacksV2 {
  bool (*read)(void*,
               HWND,
               const char* query,
               void*,
               AvenCoreSiteStyleStateVisitor,
               AvenCoreSiteStyleRowVisitor);
  bool (*set)(void*,
              HWND,
              bool automatic,
              bool value,
              void*,
              void (*error)(void*, const wchar_t*));
  bool (*update)(void*, HWND);
  bool (*can_edit_current)(void*, HWND);
  void* (*open_draft)(void*, HWND, const char* host, bool current_site);
  bool (*read_draft)(void*,
                     HWND,
                     void* draft,
                     void*,
                     AvenCoreSiteStyleDraftVisitor);
  bool (*edit_draft)(void*,
                     HWND,
                     void* draft,
                     const char* host,
                     bool enabled,
                     const char* css,
                     void*,
                     AvenCoreSiteStyleDraftVisitor);
  bool (*save_draft)(void*,
                     HWND,
                     void* draft,
                     bool reset,
                     void*,
                     void (*error)(void*, const wchar_t*));
  void (*close_draft)(void* draft);
  int (*appearance)(void* draft,
                    int choice,
                    void*,
                    AvenCoreHiddenVisitor) = nullptr;
  bool (*restore)(void* draft, const char* selector) = nullptr;
  bool (*preview)(void* draft, bool start) = nullptr;
  bool (*preview_active)(void* draft) = nullptr;
};

// Keep the original by-value callback table intact for older clients.
struct SiteStyleSettingsCallbacks : SiteStyleSettingsCallbacksV2 {
  bool (*editor)(void* draft,
                 void*,
                 void (*)(void*, const SiteEditorDisplay&)) = nullptr;
  bool (*set_tint)(void* draft, double hue, double strength) = nullptr;
  SiteScriptResult (*script)(void* draft,
                             SiteScriptAction action,
                             const wchar_t* source,
                             bool confirmed,
                             void*,
                             void (*error)(void*, const wchar_t*)) = nullptr;
};
}  // namespace aven

#endif
