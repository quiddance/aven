#ifndef AVEN_WINDOWS_CHROMIUM_WEBSITE_FULLSCREEN_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_WEBSITE_FULLSCREEN_BRIDGE_H_

#include "application_quit_bridge.h"

namespace aven {

enum class WebsiteFullscreenEvent : uint8_t { kCheck, kEnter, kUpdate, kExit };

// The origin is borrowed for the synchronous call. The exit action must
// echo the exact window identity and session serial supplied on entry.
struct WebsiteFullscreenDisplay {
  WebsiteFullscreenEvent event;
  uint64_t serial;
  const wchar_t* origin;
  void (*exit)(ShortcutRouteKey, uint64_t);
};

using PublishWebsiteFullscreen = bool (*)(ShortcutRouteKey,
                                          const WebsiteFullscreenDisplay&);
inline constexpr char kWebsiteFullscreenSymbol[] = "AvenWebsiteFullscreen1";

}  // namespace aven
#endif
