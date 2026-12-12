#ifndef AVEN_WINDOWS_CHROMIUM_PRIMARY_PLACEMENT_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_PRIMARY_PLACEMENT_BRIDGE_H_

#include "ui_bridge.h"

namespace aven {

struct PrimaryPlacementApi {
  using Moved = void (*)(void* context, HWND owner, RECT frame);

  // The dispatcher copies the optional screen-space frame before enqueueing.
  bool (*open)(UiCallbacks callbacks,
               void* context,
               PrimaryIslandApi::Opened opened,
               const RECT* frame,
               Moved moved);
  bool (*normal_frame)(HWND owner, RECT* frame);
};

using GetPrimaryPlacementApi = const PrimaryPlacementApi* (*)();
inline constexpr char kGetPrimaryPlacementApiSymbol[] =
    "AvenGetPrimaryPlacementApi1";

using OpenPinnedPrimaryWithPlacement = decltype(PrimaryPlacementApi::open);
inline constexpr char kOpenPinnedPrimaryWithPlacementSymbol[] =
    "AvenOpenPinnedPrimaryWithPlacement1";

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_PRIMARY_PLACEMENT_BRIDGE_H_
