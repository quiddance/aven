#ifndef AVEN_WINDOWS_CHROMIUM_SELECTED_CLOSE_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_SELECTED_CLOSE_BRIDGE_H_

#include "ui_bridge.h"

namespace aven {

enum class SelectedCloseResult : int32_t {
  kUnavailable = -1,
  kNone,
  kWindow,
  kCommandBar,
  kLibrary,
  kTab,
};

// Synchronous, exact-owner command. The engine validates Core selection and
// handles tab/window requests; the view dismisses its own local surfaces.
using ClosePinnedSelected = SelectedCloseResult (*)(void* context,
                                                    HWND owner,
                                                    bool command_bar,
                                                    bool library);
using BindPinnedSelectedClose = bool (*)(HWND owner,
                                         void* context,
                                         ClosePinnedSelected close);
inline constexpr char kBindPinnedSelectedCloseSymbol[] =
    "AvenBindPinnedSelectedClose1";

}  // namespace aven

#endif
