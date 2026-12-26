#ifndef AVEN_WINDOWS_SETTINGS_SITE_STYLES_BRIDGE_H_
#define AVEN_WINDOWS_SETTINGS_SITE_STYLES_BRIDGE_H_

#include <windows.h>
#if defined(AVEN_DESKTOP)
#include "aven_desktop/site_style_core_bridge.h"
#else
#include "../../desktop/prototype/site_style_core_bridge.h"
#endif

namespace aven {
// Borrowed strings/rows are copied synchronously. All actions re-admit the
// exact Settings owner. Draft release is independent of window lifetime.
struct SiteStyleSettingsCallbacks {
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
}  // namespace aven

#endif
