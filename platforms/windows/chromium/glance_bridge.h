#ifndef AVEN_WINDOWS_CHROMIUM_GLANCE_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_GLANCE_BRIDGE_H_

#include "ui_bridge.h"

#if defined(AVEN_DESKTOP)
#include "base/memory/raw_ptr_exclusion.h"
#define AVEN_GLANCE_BORROWED RAW_PTR_EXCLUSION
#else
#define AVEN_GLANCE_BORROWED
#endif

namespace aven {

// Shared native/WinUI admission only checks competing owned popup state.
// Callers retain their exact key, foreground, access and own-dialog checks.
inline bool PinnedGlancePopupsClear(HWND owner) {
  DWORD process = 0;
  const DWORD thread = GetWindowThreadProcessId(owner, &process);
  if (!owner || !IsWindow(owner) || GetAncestor(owner, GA_ROOT) != owner ||
      thread != GetCurrentThreadId() || process != GetCurrentProcessId())
    return false;
  GUITHREADINFO info{sizeof(info)};
  if (!GetGUIThreadInfo(thread, &info) || info.hwndCapture ||
      info.hwndMenuOwner || info.hwndMoveSize ||
      (info.flags & (GUI_INMENUMODE | GUI_POPUPMENUMODE | GUI_SYSTEMMENUMODE |
                     GUI_INMOVESIZE)))
    return false;
  return EnumThreadWindows(
             thread,
             [](HWND popup, LPARAM context) -> BOOL {
               const HWND owner = reinterpret_cast<HWND>(context);
               return popup == owner || !IsWindowVisible(popup) ||
                      !IsWindowEnabled(popup) ||
                      GetAncestor(popup, GA_ROOTOWNER) != owner;
             },
             reinterpret_cast<LPARAM>(owner)) != FALSE;
}

struct GlanceKey {
  HWND window = nullptr;
  uint64_t generation = 0;
  explicit operator bool() const { return window != nullptr; }
  bool operator==(const GlanceKey&) const = default;
};

struct GlanceCallbacks {
  AVEN_GLANCE_BORROWED void* context;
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

#undef AVEN_GLANCE_BORROWED

#endif
