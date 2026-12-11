#ifndef AVEN_WINDOWS_CHROMIUM_SIDEBAR_FAVICON_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_SIDEBAR_FAVICON_BRIDGE_H_

#include "private_window_bridge.h"

// This fixed DLL payload borrows image bytes only for its synchronous call.
#if defined(AVEN_DESKTOP)
#include "base/memory/raw_ptr_exclusion.h"
#define AVEN_SIDEBAR_FAVICON_BORROWED RAW_PTR_EXCLUSION
#else
#define AVEN_SIDEBAR_FAVICON_BORROWED
#endif

namespace aven {

// Optional, copied sidebar image payload. Existing text-icon fields and ABI
// tables remain unchanged. A pinned row uses UUID+current ticket; the flat
// fallback uses only its existing opaque tab token. Images never name
// URLs/files.
struct SidebarFaviconDisplay {
  AVEN_SIDEBAR_FAVICON_BORROWED const char* id;
  uintptr_t tab_token;
  uint64_t ticket;
  AVEN_SIDEBAR_FAVICON_BORROWED const wchar_t* custom_icon;
  AVEN_SIDEBAR_FAVICON_BORROWED const uint8_t* live;
  size_t live_size;
  AVEN_SIDEBAR_FAVICON_BORROWED const uint8_t* saved;
  size_t saved_size;
};
inline constexpr uint32_t kSidebarFaviconsVersion = 1;
struct SidebarFaviconsApi {
  uint32_t version;
  size_t size;
  bool (*update)(HWND, void* context, const SidebarFaviconDisplay*, size_t);
  // Exact current OTR generation, live memory only: saved bytes are forbidden.
  bool (*private_update)(PrivateWindowKey,
                         const SidebarFaviconDisplay*,
                         size_t);
};
using GetSidebarFaviconsApi = const SidebarFaviconsApi* (*)();
inline constexpr char kGetSidebarFaviconsApiSymbol[] =
    "AvenGetPinnedSidebarFaviconsApi1";

}  // namespace aven

#undef AVEN_SIDEBAR_FAVICON_BORROWED

#endif  // AVEN_WINDOWS_CHROMIUM_SIDEBAR_FAVICON_BRIDGE_H_
