#ifndef AVEN_WINDOWS_CHROMIUM_ORDINARY_TAB_REORDER_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_ORDINARY_TAB_REORDER_BRIDGE_H_

#include <stdint.h>

#include <windows.h>

namespace aven {

struct OrdinaryTabReorder {
  const char* space;
  const char* tab;
  const char* profile;
  const char* anchor;
  const char* anchor_profile;
  uint64_t generation;
  bool after;
};

struct OrdinaryTabReorderCallbacks {
  void* context;
  uint64_t (*generation)(void*);
  bool (*move)(void*, const OrdinaryTabReorder&);
};

using BindOrdinaryTabReorder = void (*)(HWND, OrdinaryTabReorderCallbacks);
inline constexpr char kBindOrdinaryTabReorderSymbol[] =
    "AvenBindOrdinaryTabReorder1";

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_ORDINARY_TAB_REORDER_BRIDGE_H_
