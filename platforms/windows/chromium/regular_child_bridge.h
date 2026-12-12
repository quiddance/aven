#ifndef AVEN_WINDOWS_CHROMIUM_REGULAR_CHILD_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_REGULAR_CHILD_BRIDGE_H_

#include "space_picker_bridge.h"
#include "ui_bridge.h"

namespace aven {

struct RegularChildApi {
  void (*bind)(void* context, void (*open)(void*));
  RegularWindowHandle (*open)(HWND parent,
                              UiCallbacks callbacks,
                              bool right,
                              bool sidebar_visible);
  HWND (*hwnd)(RegularWindowHandle);
  bool (*update)(RegularWindowHandle,
                 const TabDisplay*,
                 size_t,
                 const wchar_t* address,
                 bool back,
                 bool forward,
                 bool loading,
                 bool has_page);
  void (*command)(RegularWindowHandle, bool open, const wchar_t* address);
  void (*status)(RegularWindowHandle, const wchar_t*);
  void (*sidebar)(RegularWindowHandle);
  void (*prompt)(RegularWindowHandle,
                 bool reload,
                 void* context,
                 void (*resolved)(void*, bool));
  void (*cancel_prompt)(RegularWindowHandle);
  bool (*request_close)(RegularWindowHandle);
  bool (*retire)(RegularWindowHandle);
  void (*activate)(RegularWindowHandle);
  void (*main_status)(const wchar_t*);
};

using GetRegularChildApi = const RegularChildApi* (*)();
inline constexpr char kGetRegularChildApiSymbol[] = "AvenGetRegularChildApi1";

struct RegularChildIslandApi {
  RegularWindowHandle (*open)(HWND parent,
                              UiCallbacks callbacks,
                              bool right,
                              bool sidebar_visible);
  // A null page restores the entire site. Any page must be a visible, direct
  // child of the identified window on its UI thread.
  bool (*present_page)(RegularWindowHandle, HWND page);
};

using GetRegularChildIslandApi = const RegularChildIslandApi* (*)();
inline constexpr char kGetRegularChildIslandApiSymbol[] =
    "AvenGetRegularChildIslandApi1";

// Opens a child Island for the exact foreground pinned primary. The returned
// handle uses the existing regular-child operations and retirement contract.
using OpenPinnedRegularChild = RegularWindowHandle (*)(HWND parent,
                                                       void* parent_context,
                                                       UiCallbacks callbacks,
                                                       bool right,
                                                       bool sidebar_visible);
inline constexpr char kOpenPinnedRegularChildSymbol[] =
    "AvenOpenPinnedRegularChild1";

struct PinnedRegularChildControlsApi {
  // Checks the primary's current eligibility to open or reuse its child.
  bool (*can_open)(HWND owner, void* context);
  bool (*refresh)(RegularWindowHandle child, void* context);
};

using GetPinnedRegularChildControlsApi =
    const PinnedRegularChildControlsApi* (*)();
inline constexpr char kGetPinnedRegularChildControlsApiSymbol[] =
    "AvenGetPinnedRegularChildControls1";

struct PinnedRegularChildAppearanceApi {
  // Applies an optional saved backdrop before showing the child.
  RegularWindowHandle (*open)(HWND parent,
                              void* parent_context,
                              UiCallbacks callbacks,
                              bool right,
                              bool sidebar_visible,
                              const SpaceStyleDisplay* style);
  // Updates the exact child's backdrop without altering focus or editor state.
  bool (*set)(RegularWindowHandle child,
              void* context,
              const SpaceStyleDisplay& style);
};

using GetPinnedRegularChildAppearanceApi =
    const PinnedRegularChildAppearanceApi* (*)();
inline constexpr char kGetPinnedRegularChildAppearanceApiSymbol[] =
    "AvenGetPinnedRegularChildAppearance1";

struct PinnedRegularChildFooterApi {
  // Rows are borrowed for this call. The callback context is the current
  // child's UiCallbacks context and stays live until that child retires.
  bool (*update)(RegularWindowHandle child,
                 void* context,
                 const SidebarRowDisplay* rows,
                 size_t count,
                 SelectSpaceFromPicker select);
  void (*focus_empty)(RegularWindowHandle child, void* context);
};

using GetPinnedRegularChildFooterApi = const PinnedRegularChildFooterApi* (*)();
inline constexpr char kGetPinnedRegularChildFooterApiSymbol[] =
    "AvenGetPinnedRegularChildFooter1";

// Optional successor. The original footer and UiCallbacks layouts stay frozen.
// Enable only after the exact child has a live download_action callback. Rows
// are borrowed synchronously; no function may activate a different owner.
struct PinnedRegularChildFooter2Api {
  bool (*enable)(RegularWindowHandle child, void* context);
  bool (*downloads)(RegularWindowHandle child,
                    void* context,
                    const DownloadDisplay* rows,
                    size_t count,
                    size_t active,
                    double progress);
  void (*close_downloads)(RegularWindowHandle child, void* context);
};

using GetPinnedRegularChildFooter2Api =
    const PinnedRegularChildFooter2Api* (*)();
inline constexpr char kGetPinnedRegularChildFooter2ApiSymbol[] =
    "AvenGetPinnedRegularChildFooter2";

using CanShowTabInWindow = bool (*)(void*, const char*);
using BindShowTabInWindow = void (*)(void*, CanShowTabInWindow);
inline constexpr char kBindShowTabInWindowSymbol[] = "AvenBindShowTabInWindow";

}  // namespace aven

#endif
