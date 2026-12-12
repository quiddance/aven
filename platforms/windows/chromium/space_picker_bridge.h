#ifndef AVEN_DESKTOP_SPACE_PICKER_BRIDGE_H_
#define AVEN_DESKTOP_SPACE_PICKER_BRIDGE_H_

#include "ui_bridge.h"

namespace aven {

using SelectSpaceFromPicker = void (*)(void*, const char*);

// The rows are kSpace projections and are borrowed only for this call. The
// selection callback and context remain live until the WinUI window closes.
using UpdateSpacePicker = void (*)(const SidebarRowDisplay*,
                                   size_t,
                                   void*,
                                   SelectSpaceFromPicker);
inline constexpr char kUpdateSpacePickerSymbol[] = "AvenUpdateSpacePicker";
using FocusEmptyPageControl = void (*)();
inline constexpr char kFocusEmptyPageControlSymbol[] = "AvenFocusEmptyPage";

}  // namespace aven

#endif  // AVEN_DESKTOP_SPACE_PICKER_BRIDGE_H_
