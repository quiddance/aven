#ifndef AVEN_WINDOWS_CHROMIUM_PINNED_SIDEBAR_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_PINNED_SIDEBAR_BRIDGE_H_

#include <string>
#include <string_view>

#include "ui_bridge.h"

namespace aven {

enum class PinnedSidebarAction {
  kSelect,
  kClose,
  kTogglePins,
  kToggleFolder,
  kClear,
  kCloseLive
};
enum class PinnedDuplicateTabAction { kAvailable, kDuplicate };
using PinnedDuplicateTab =
    bool (*)(void*, HWND, const char*, uint64_t, PinnedDuplicateTabAction);
// Null callback retires this owner's capability. Existing sidebar ABI is
// intact.
using BindPinnedDuplicateTab = bool (*)(HWND, void*, PinnedDuplicateTab);
inline constexpr char kBindPinnedDuplicateTabSymbol[] =
    "AvenBindPinnedDuplicateTab1";
struct PinnedSidebarTarget {
#if defined(AVEN_DESKTOP)
  RAW_PTR_EXCLUSION
#endif
  const char* id;
  uint64_t ticket;
};
// Optional capability targets accompany the existing row target. Their keys
// cannot be tab UUIDs; older presenters ignore them, older producers omit them.
inline std::string PinnedSidebarPinCloseID(std::string_view id, bool remove) {
  return std::string(remove ? "aven:pin-remove:" : "aven:pin-reset:") +
         std::string(id);
}
// Presentation facts only. Consumers match the suffix UUID and ticket to the
// current row; these keys grant no command or navigation authority.
inline std::string PinnedSidebarPinAwayID(std::string_view id) {
  return "aven:pin-away:" + std::string(id);
}
// Parent UUID then child UUID. Only a matching current child ticket
// identifies a folder relationship. Labels are never parsed for hierarchy.
inline std::string PinnedSidebarParentID(std::string_view parent,
                                         std::string_view id) {
  return "aven:parent:" + std::string(parent) + ":" + std::string(id);
}
inline std::string PinnedSidebarMetadataID(std::string_view id) {
  return "aven:tab-metadata:" + std::string(id);
}
inline std::string PinnedSidebarSharedEssentialID(std::string_view id) {
  return "aven:shared-essential:" + std::string(id);
}
inline std::string PinnedSidebarQuickViewID(std::string_view id) {
  return "aven:quick-view:" + std::string(id);
}
// A local presentation fact only. Split command keys identify a position,
// while a toast follows the underlying tab across layout changes.
inline std::string PinnedSidebarToastID(std::string_view tab) {
  return "aven:toast-tab:" + std::string(tab);
}
// Optional current-Space Clear capability, never a tab UUID or row action.
inline std::string PinnedSidebarClearID(std::string_view space) {
  return "aven:clear-tabs:" + std::string(space);
}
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

using PreparePinnedSidebarPin = uint64_t (*)(void*,
                                             HWND,
                                             const char*,
                                             uint64_t);
using CommitPinnedSidebarPin = bool (*)(void*, HWND, uint64_t);
// Null callbacks unbind the exact owner and retire its menu capability.
using BindPinnedSidebarPin = bool (*)(HWND,
                                      void*,
                                      PreparePinnedSidebarPin,
                                      CommitPinnedSidebarPin);
inline constexpr char kBindPinnedSidebarPinSymbol[] =
    "AvenBindPinnedSidebarPin1";

// Optional same-Space placement. Prepare validates the current row and exact
// destination; commit consumes its short-lived intent after the menu closes.
// kFolder uses the folder string as before.
// Anchored placements after kTabs use that same parameter as a tab or
// folder UUID. Folder edges keep the moving tab at the pin root.
enum class PinnedTabPlacement {
  kPins,
  kEssentials,
  kFolder,
  kTabs,
  kBefore,
  kAfter,
  kFolderFirst,
  // Values 7 to 11 are reserved for split joins.
  kGroupWithPin = 12,
  kBeforeFolder,
  kAfterFolder,
  kIndentPin,
  kOutdentPin
};
// Query visits copied folder identities/names synchronously, never retaining
// its visitor/context. It is independent of sidebar disclosure/presentation.
using VisitPinnedPlacementFolder = void (*)(void*, const char*, const wchar_t*);
using QueryPinnedSidebarPlacementFolders = bool (*)(void*,
                                                    HWND,
                                                    const char*,
                                                    uint64_t,
                                                    void*,
                                                    VisitPinnedPlacementFolder);
using PreparePinnedSidebarPlacement = uint64_t (*)(void*,
                                                   HWND,
                                                   const char*,
                                                   uint64_t,
                                                   PinnedTabPlacement,
                                                   const char* folder);
using CommitPinnedSidebarPlacement = bool (*)(void*, HWND, uint64_t);
using BindPinnedSidebarPlacement = bool (*)(HWND,
                                            void*,
                                            QueryPinnedSidebarPlacementFolders,
                                            PreparePinnedSidebarPlacement,
                                            CommitPinnedSidebarPlacement);
inline constexpr char kBindPinnedSidebarPlacementSymbol[] =
    "AvenBindPinnedSidebarPlacement1";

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
