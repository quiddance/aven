#ifndef AVEN_WINDOWS_CHROMIUM_REGULAR_CHILD_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_REGULAR_CHILD_BRIDGE_H_

#include "ui_bridge.h"

namespace aven {

struct RegularChildApi {
  void (*bind)(void* context, void (*open)(void*));
  RegularWindowHandle (*open)(HWND parent,
                              UiCallbacks callbacks,
                              bool right,
                              bool sidebar_visible);
  HWND (*hwnd)(RegularWindowHandle);
  bool (*update)(RegularWindowHandle,
                 const TabDisplay*,
                 size_t,
                 const wchar_t* address,
                 bool back,
                 bool forward,
                 bool loading,
                 bool has_page);
  void (*command)(RegularWindowHandle, bool open, const wchar_t* address);
  void (*status)(RegularWindowHandle, const wchar_t*);
  void (*sidebar)(RegularWindowHandle);
  void (*prompt)(RegularWindowHandle,
                 bool reload,
                 void* context,
                 void (*resolved)(void*, bool));
  void (*cancel_prompt)(RegularWindowHandle);
  bool (*request_close)(RegularWindowHandle);
  bool (*retire)(RegularWindowHandle);
  void (*activate)(RegularWindowHandle);
  void (*main_status)(const wchar_t*);
};

using GetRegularChildApi = const RegularChildApi* (*)();
inline constexpr char kGetRegularChildApiSymbol[] = "AvenGetRegularChildApi1";

using CanShowTabInWindow = bool (*)(void*, const char*);
using BindShowTabInWindow = void (*)(void*, CanShowTabInWindow);
inline constexpr char kBindShowTabInWindowSymbol[] = "AvenBindShowTabInWindow";

}  // namespace aven

#endif
