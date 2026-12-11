#ifndef AVEN_WINDOWS_CHROMIUM_PINNED_RETURN_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_PINNED_RETURN_BRIDGE_H_

#include <windows.h>

#include <cstddef>
#include <cstdint>

namespace aven {

struct PinnedReturnDisplay {
  const char* tab;
  uint64_t token;
};

using RequestPinnedReturn = void (*)(void*, const char*, uint64_t);
using UpdatePinnedReturn = void (*)(HWND,
                                    const PinnedReturnDisplay*,
                                    size_t,
                                    void*,
                                    RequestPinnedReturn);
inline constexpr char kUpdatePinnedReturnSymbol[] = "AvenUpdatePinnedReturn1";

// Optional read-only, page-independent admission for the same registered owner
// and existing presentation context. Rechecks actual Return UI/popup
// availability, including rename/drag, without requiring an away-row token or
// active page. Native saved Return must remain unavailable when this capability
// is absent.
using CanInvokePinnedReturn = bool (*)(HWND owner, void* context);
inline constexpr char kCanInvokePinnedReturnSymbol[] =
    "AvenCanInvokePinnedReturn1";

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_PINNED_RETURN_BRIDGE_H_
