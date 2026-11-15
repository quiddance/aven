#ifndef AVEN_WINDOWS_CHROMIUM_PINNED_BROWSER_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_PINNED_BROWSER_BRIDGE_H_

#include <windows.h>

namespace aven {

struct UiCallbacks;

// Browser-only, same-thread host. The normal WinUI and CEF tables are
// unchanged.
struct PinnedBrowserUiApi {
  using RunChromium = int (*)(void*);
  using Opened = void (*)(void* context, HWND owner);

  bool (*run)(RunChromium, void* context, int* chromium_result);
  bool (*open_primary)(UiCallbacks, void* context, Opened);
  void (*cancel_primary_open)(void* context);
  bool (*retire_primary)(void* context, HWND owner, bool notify);
};

using GetPinnedBrowserUiApi = const PinnedBrowserUiApi* (*)();
inline constexpr char kGetPinnedBrowserUiApiSymbol[] =
    "AvenGetPinnedBrowserUiApi1";
using PreTranslatePinnedBrowserMessage = bool (*)(void* context,
                                                  HWND owner,
                                                  HWND viewport,
                                                  const MSG* message);
inline constexpr char kPreTranslatePinnedBrowserMessageSymbol[] =
    "AvenPreTranslatePinnedBrowserMessage1";
// Optional directional focus for the exact pinned primary viewport.
struct PinnedTabFocusApi {
  using FocusPage = void (*)(void* context, bool reverse);
  // A null callback unbinds the exact viewport.
  bool (*bind)(void* context, HWND owner, HWND viewport, FocusPage focus_page);
  bool (*enter_island)(void* context, HWND owner, HWND viewport, bool reverse);
};

using GetPinnedTabFocusApi = const PinnedTabFocusApi* (*)();
inline constexpr char kGetPinnedTabFocusApiSymbol[] =
    "AvenGetPinnedTabFocusApi1";
inline constexpr char kPinnedWinUiSwitch[] = "aven-winui-island";

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_PINNED_BROWSER_BRIDGE_H_
