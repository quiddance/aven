#ifndef AVEN_WINDOWS_CHROMIUM_GLANCE_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_GLANCE_BRIDGE_H_

#include "ui_bridge.h"

namespace aven {

struct GlanceKey {
  HWND window = nullptr;
  uint64_t generation = 0;
  explicit operator bool() const { return window != nullptr; }
  bool operator==(const GlanceKey&) const = default;
};

struct GlanceCallbacks {
  void* context;
  void (*action)(void*, GlanceKey, Action);
  bool (*navigate)(void*, GlanceKey, const wchar_t*);
  void (*layout)(void*,
                 GlanceKey,
                 int x,
                 int y,
                 int width,
                 int height,
                 bool visible);
  void (*closed)(void*, GlanceKey, bool return_focus);
  void (*unload_result)(void*, GlanceKey, uint64_t prompt, bool allow);
};

struct GlancePage {
  const wchar_t* address;
  const wchar_t* committed;
  const wchar_t* status;
  bool insecure;
  bool back;
  bool forward;
  bool ready;
};

struct GlanceApi {
  void (*bind)(void*, void (*open)(void*));
  GlanceKey (*open)(HWND owner, const wchar_t* profile, GlanceCallbacks);
  void (*activate)(GlanceKey);
  void (*edit)(GlanceKey);
  void (*close)(GlanceKey);
  void (*update)(GlanceKey, GlancePage);
  void (*unload)(GlanceKey, uint64_t prompt, bool reload);
};

using GetGlanceApi = const GlanceApi* (*)();
inline constexpr char kGetGlanceApiSymbol[] = "AvenGetGlanceApi1";

}  // namespace aven

#endif
