#ifndef AVEN_WINDOWS_CHROMIUM_ORDINARY_TAB_REORDER_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_ORDINARY_TAB_REORDER_BRIDGE_H_

#include <stdint.h>

#include <windows.h>

#if defined(AVEN_DESKTOP)
#include "base/memory/raw_ptr_exclusion.h"
#endif

namespace aven {

struct OrdinaryTabReorder {
  // These strings are borrowed across the fixed WinUI DLL ABI.
#if defined(AVEN_DESKTOP)
  RAW_PTR_EXCLUSION
#endif
  const char* space;
#if defined(AVEN_DESKTOP)
  RAW_PTR_EXCLUSION
#endif
  const char* tab;
#if defined(AVEN_DESKTOP)
  RAW_PTR_EXCLUSION
#endif
  const char* profile;
#if defined(AVEN_DESKTOP)
  RAW_PTR_EXCLUSION
#endif
  const char* anchor;
#if defined(AVEN_DESKTOP)
  RAW_PTR_EXCLUSION
#endif
  const char* anchor_profile;
  uint64_t generation;
  bool after;
};

struct OrdinaryTabReorderCallbacks {
#if defined(AVEN_DESKTOP)
  RAW_PTR_EXCLUSION
#endif
  void* context;
  uint64_t (*generation)(void*);
  bool (*move)(void*, const OrdinaryTabReorder&);
};

using BindOrdinaryTabReorder = void (*)(HWND, OrdinaryTabReorderCallbacks);
inline constexpr char kBindOrdinaryTabReorderSymbol[] =
    "AvenBindOrdinaryTabReorder1";

using BindPinnedOrdinaryTabReorder = bool (*)(HWND,
                                              OrdinaryTabReorderCallbacks);
inline constexpr char kBindPinnedOrdinaryTabReorderSymbol[] =
    "AvenBindPinnedOrdinaryTabReorder1";

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_ORDINARY_TAB_REORDER_BRIDGE_H_
