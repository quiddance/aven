#ifndef AVEN_WINDOWS_CHROMIUM_PINNED_SIDEBAR_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_PINNED_SIDEBAR_BRIDGE_H_

#include "ui_bridge.h"

namespace aven {

enum class PinnedSidebarAction { kSelect, kClose, kTogglePins, kToggleFolder };
struct PinnedSidebarTarget {
#if defined(AVEN_DESKTOP)
  RAW_PTR_EXCLUSION
#endif
  const char* id;
  uint64_t ticket;
};
using PinnedSidebarDispatch = void (*)(void*, PinnedSidebarAction, uint64_t);

// Rows and targets are borrowed for this call. A missing or zero ticket makes
// a row unavailable. A zero-row update
// retires the presentation and drops the retained callback and context.
using UpdatePinnedSidebar = bool (*)(HWND,
                                     const SidebarRowDisplay*,
                                     size_t count,
                                     const PinnedSidebarTarget*,
                                     size_t target_count,
                                     void* context,
                                     PinnedSidebarDispatch);
inline constexpr char kUpdatePinnedSidebarSymbol[] = "AvenUpdatePinnedSidebar1";

enum class PinnedSidebarPreference { kVisible, kRight };
using SavePinnedSidebarPreference = bool (*)(void*,
                                             HWND,
                                             PinnedSidebarPreference,
                                             bool);

// A null save callback unbinds the current owner without changing its layout.
using ConfigurePinnedSidebarPreferences = bool (*)(HWND,
                                                   void*,
                                                   bool visible,
                                                   bool right,
                                                   SavePinnedSidebarPreference);
inline constexpr char kConfigurePinnedSidebarPreferencesSymbol[] =
    "AvenConfigurePinnedSidebarPreferences1";

using CancelPinnedSidebarReveal = bool (*)(HWND, void* context);
inline constexpr char kCancelPinnedSidebarRevealSymbol[] =
    "AvenCancelPinnedSidebarReveal1";

}  // namespace aven

#endif
