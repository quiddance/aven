#ifndef AVEN_WINDOWS_CHROMIUM_PAGE_ACTIONS_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_PAGE_ACTIONS_BRIDGE_H_

#include <windows.h>

namespace aven {

enum class PageAction {
  kOpen,
  kDismiss,
  kZoomOut,
  kResetZoom,
  kZoomIn,
  kDevTools,
};

struct PageActionDisplay {
  const wchar_t* origin;
  const wchar_t* security;
  int zoom_percent;
  bool insecure;
  bool can_zoom_out;
  bool can_zoom_in;
};

using PageActionCallback = void (*)(void*, PageAction);

struct PageActionsApi {
  void (*bind)(void*, PageActionCallback);
  void (*update)(const PageActionDisplay*);
  bool (*open)();
  bool (*is_open)();
  void (*close)();
};

using GetPageActionsApi = const PageActionsApi* (*)();
inline constexpr char kGetPageActionsApiSymbol[] = "AvenGetPageActionsApi1";

using SetPageActionDevTools = void (*)(bool available);
inline constexpr char kSetPageActionDevToolsSymbol[] =
    "AvenSetPageActionDevTools1";

using CanRestorePageFocus = bool (*)(HWND owner);
inline constexpr char kCanRestorePageFocusSymbol[] = "AvenCanRestorePageFocus1";

using CanUsePageHistory = bool (*)(HWND owner);
inline constexpr char kCanUsePageHistorySymbol[] = "AvenCanUsePageHistory1";

}  // namespace aven

#endif
