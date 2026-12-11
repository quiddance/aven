#ifndef AVEN_WINDOWS_CHROMIUM_SPLIT_RESIZE_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_SPLIT_RESIZE_BRIDGE_H_

#include "ui_bridge.h"

namespace aven {

// Values match the portable SplitDivider IDs; no sizing calculation crosses
// this companion. Frames are physical client pixels in the exact owner.
enum class SplitResizeKind : uint32_t {
  kPrimary,
  kSecondary,
  kTop,
  kBottom,
  kLeft,
  kRight,
};
enum class SplitResizeAdjustment : uint32_t {
  kIncrement,
  kDecrement,
  kSetValue,
};
struct SplitResizeDisplay {
  SplitResizeKind kind;
  RECT frame;
  bool horizontal;
  double value, minimum, maximum;
};
struct SplitResizeResult {
  bool accepted = false;
  bool snapped = false;
};
struct SplitResizeCallbacks {
#if defined(AVEN_DESKTOP)
  RAW_PTR_EXCLUSION
#endif
  void* context;
  uint64_t (*begin)(void*,
                    HWND,
                    uint64_t generation,
                    SplitResizeKind,
                    uint64_t serial,
                    POINT screen,
                    HWND capture);
  SplitResizeResult (*move)(void*,
                            HWND,
                            uint64_t ticket,
                            uint64_t serial,
                            POINT screen,
                            HWND capture);
  // The point/capture come from the genuine routed release, authenticated by
  // captured(..., true), after the UI has released its own pointer capture.
  bool (*end)(void*,
              HWND,
              uint64_t ticket,
              uint64_t serial,
              POINT screen,
              HWND capture);
  void (*cancel)(void*, HWND, uint64_t ticket, uint64_t serial);
  bool (*adjust)(void*,
                 HWND,
                 uint64_t generation,
                 SplitResizeKind,
                 SplitResizeAdjustment,
                 double value);
};

// Independent optional companion; existing tables 89 and 96 stay unchanged.
// Calls stay on the owning UI thread. Update copies at most four records.
inline constexpr uint32_t kSplitResizeApiVersion = 1;
struct SplitResizeApi {
  uint32_t version, size;
  bool (*bind)(HWND, void* context, SplitResizeCallbacks);
  bool (*update)(HWND,
                 void* context,
                 uint64_t generation,
                 const SplitResizeDisplay*,
                 size_t count);
  bool (*captured)(HWND,
                   void* context,
                   uint64_t serial,
                   HWND capture,
                   bool released);
  // Cancel only the exact current serial, release capture and retire its
  // controls without restoring focus to a stale document or newer subject.
  bool (*invalidate)(HWND, void* context, uint64_t serial);
};
using GetSplitResizeApi = const SplitResizeApi* (*)();
inline constexpr char kGetSplitResizeApiSymbol[] =
    "AvenGetPinnedSplitResizeApi1";

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_SPLIT_RESIZE_BRIDGE_H_
