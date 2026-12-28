#ifndef AVEN_WINDOWS_UPDATE_READY_BRIDGE_H_
#define AVEN_WINDOWS_UPDATE_READY_BRIDGE_H_

#include <windows.h>

#include <cstdint>
#include <cstddef>

namespace aven {

// Borrowed during the synchronous call only. Explicit link activations
// return through the originating regular browser presentation.
struct ReleaseBlockDisplay {
  int32_t kind;
  const wchar_t* text;
  const wchar_t* url;
};
using OpenReleaseLink = bool (*)(void*, const wchar_t*);
using SetInstalledRelease = bool (*)(HWND,
                                     void*,
                                     const wchar_t*,
                                     const wchar_t*,
                                     const ReleaseBlockDisplay*,
                                     size_t,
                                     bool first_delivery,
                                     OpenReleaseLink);

enum class UpdateReadyAction { kAutomatic, kRestart };

// A generation identifies one prepared package within this presentation.
// Zero retires it. Only the updater can authorize restart.
struct UpdateReadyDisplay {
  uint64_t offer = 0;
  bool automatic = true;
  bool can_change = false;
  bool restarting = false;
};
using UpdateReadyRequest = bool (*)(void* context,
                                    HWND owner,
                                    uint64_t offer,
                                    UpdateReadyAction action,
                                    bool enabled);
using SetUpdateReady = bool (*)(HWND owner,
                                void* context,
                                const UpdateReadyDisplay& display,
                                UpdateReadyRequest request);

}  // namespace aven

#endif  // AVEN_WINDOWS_UPDATE_READY_BRIDGE_H_
