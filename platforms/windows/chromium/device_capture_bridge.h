#ifndef AVEN_WINDOWS_CHROMIUM_DEVICE_CAPTURE_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_DEVICE_CAPTURE_BRIDGE_H_

#include <windows.h>
#include <cstdint>

#if defined(AVEN_DESKTOP)
#include "base/memory/raw_ptr_exclusion.h"
#define AVEN_CAPTURE_BORROWED RAW_PTR_EXCLUSION
#else
#define AVEN_CAPTURE_BORROWED
#endif

namespace aven {

// Borrowed only during a synchronous update. UI actions carry no page pointer.
struct DeviceCaptureDisplay {
  uint64_t ticket;
  AVEN_CAPTURE_BORROWED const wchar_t* title;
  AVEN_CAPTURE_BORROWED const wchar_t* host;
  AVEN_CAPTURE_BORROWED const wchar_t* devices;
  int32_t bits;
};

enum class DeviceCaptureAction { kSelect, kStop };
using DeviceCaptureCallback = void (*)(void*, uint64_t, DeviceCaptureAction);

struct DeviceCaptureApi {
  uint32_t version;
  size_t size;
  bool (*update)(HWND,
                 void*,
                 const DeviceCaptureDisplay*,
                 size_t,
                 DeviceCaptureCallback);
  bool (*prepare_selection)(HWND, void*);
};
using GetDeviceCaptureApi = const DeviceCaptureApi* (*)();
inline constexpr char kGetDeviceCaptureApiSymbol[] =
    "AvenGetPinnedDeviceCaptureApi1";

}  // namespace aven

#undef AVEN_CAPTURE_BORROWED
#endif  // AVEN_WINDOWS_CHROMIUM_DEVICE_CAPTURE_BRIDGE_H_
