#ifndef AVEN_WINDOWS_CHROMIUM_SPACE_EDITOR_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_SPACE_EDITOR_BRIDGE_H_

#include <windows.h>

namespace aven {

struct SpaceEditorAutosaveApi {
  bool (*enable)(HWND owner);
  bool (*finish)(HWND owner);
};

using GetSpaceEditorAutosave = const SpaceEditorAutosaveApi* (*)();
inline constexpr char kGetSpaceEditorAutosaveSymbol[] =
    "AvenGetSpaceEditorAutosave1";

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_SPACE_EDITOR_BRIDGE_H_
