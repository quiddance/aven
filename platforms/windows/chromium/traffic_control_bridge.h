#ifndef AVEN_WINDOWS_CHROMIUM_TRAFFIC_CONTROL_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_TRAFFIC_CONTROL_BRIDGE_H_

#if defined(AVEN_DESKTOP)
#include "aven_desktop/traffic_control_core_bridge.h"
#else
#include "../../desktop/prototype/traffic_control_core_bridge.h"
#endif
#include <windows.h>
#include "pinned_regular_window_bridge.h"

namespace aven {

// The native owner scopes open to the Settings source window. The remaining
// callbacks are the shared Core draft entry points; UTF-8 strings are borrowed.
// On the same UI thread, call admit immediately before each visit/edit/save,
// without a message/task boundary. Close and string disposal always clean up.
struct TrafficControlCallbacks {
  void* (*open)(void* context, HWND settings) = nullptr;
  bool (*admit)(void* context, HWND settings, bool editing) = nullptr;
  void (*close)(void* draft) = nullptr;
  int32_t (*visit)(void* draft,
                   void* sink,
                   AvenCoreTrafficStateVisitor state,
                   AvenCoreTrafficSpaceVisitor space,
                   AvenCoreTrafficRuleVisitor rule) = nullptr;
  int32_t (*edit)(void* draft,
                  int32_t action,
                  const char* id,
                  const char* value) = nullptr;
  int32_t (*save)(void* draft, char** error) = nullptr;
  void (*dispose_string)(char*) = nullptr;
  bool operator==(const TrafficControlCallbacks&) const = default;
};

inline constexpr uint32_t kPinnedTrafficControlVersion = 1;
struct PinnedTrafficControlApi {
  uint32_t version;
  uint32_t size;
  bool (*bind)(HWND owner, void* context, TrafficControlCallbacks callbacks);
  bool (*admit)(HWND owner, void* context, HWND settings, bool editing);
  bool (*refresh)(HWND owner, void* context);
  // New OS-activation modes only. Admission is borrowed for this synchronous
  // call and rechecked after creation; no ordinary source HWND is invented.
  RegularWindowHandle (*open_regular)(UiCallbacks,
                                      bool right,
                                      bool visible,
                                      const SpaceStyleDisplay*,
                                      PrimaryPlacementApi::Moved,
                                      void* admission,
                                      bool (*admit)(void*));
  bool (*activate_regular)(RegularWindowHandle, void* context);
  PinnedGlanceKey (*open_glance)(PinnedGlanceCallbacks,
                                 const PinnedGlanceDisplay*,
                                 bool initial_editing,
                                 void* admission,
                                 bool (*admit)(void*),
                                 bool (*can_activate)(void*));
};
using GetPinnedTrafficControlApi = const PinnedTrafficControlApi* (*)();
inline constexpr char kGetPinnedTrafficControlApiSymbol[] =
    "AvenGetPinnedTrafficControlApi1";

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_TRAFFIC_CONTROL_BRIDGE_H_
