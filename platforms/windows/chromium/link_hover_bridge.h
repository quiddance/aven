#ifndef AVEN_WINDOWS_CHROMIUM_LINK_HOVER_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_LINK_HOVER_BRIDGE_H_

#include "private_window_bridge.h"

namespace aven {

struct LinkHoverKey {
  HWND owner = nullptr;
  HWND window = nullptr;
  uint64_t generation = 0;
  bool operator==(const LinkHoverKey&) const = default;
};
struct LinkHoverSettingsCallbacks {
  bool (*read)(void*, HWND settings, int32_t* modifier, bool* shift_click);
  bool (*set_modifier)(void*, HWND settings, int32_t);
  bool (*set_shift_click)(void*, HWND settings, bool);
  bool operator==(const LinkHoverSettingsCallbacks&) const = default;
};
// One optional domain. All borrowed strings and rectangles are synchronous.
struct PinnedLinkHoverApi {
  uint32_t version;
  uint32_t size;
  LinkHoverKey (*open)(HWND owner,
                       void* context,
                       PrivateWindowKey,
                       const RECT* screen_bounds);
  bool (*update)(LinkHoverKey,
                 const wchar_t* title,
                 const wchar_t* error,
                 bool loading,
                 RECT* viewport);
  bool (*frame)(LinkHoverKey, double opacity, int offset);
  bool (*close)(LinkHoverKey);
  bool (*admit_settings)(HWND owner,
                         void* context,
                         HWND settings,
                         bool editing);
  bool (*bind_settings)(HWND owner, void* context, LinkHoverSettingsCallbacks);
  PinnedQuickViewKey (*open_private_quick_view)(PrivateWindowKey,
                                                void*,
                                                PinnedQuickViewCallbacks,
                                                const RECT* source,
                                                const POINT* origin);
  // Borrowed function table in the stable WinUI DLL ABI.
#if defined(AVEN_DESKTOP)
  RAW_PTR_EXCLUSION
#endif
  const PinnedQuickViewApi* private_quick_view;
  // Borrowed function table in the stable WinUI DLL ABI.
#if defined(AVEN_DESKTOP)
  RAW_PTR_EXCLUSION
#endif
  const PinnedQuickViewMotionApi* private_quick_view_motion;
};
using GetPinnedLinkHoverApi = const PinnedLinkHoverApi* (*)();
inline constexpr char kGetPinnedLinkHoverApiSymbol[] =
    "AvenGetPinnedLinkHoverApi1";
inline constexpr uint32_t kPinnedLinkHoverVersion = 1;

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_LINK_HOVER_BRIDGE_H_
