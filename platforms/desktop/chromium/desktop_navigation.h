#ifndef AVEN_DESKTOP_DESKTOP_NAVIGATION_H_
#define AVEN_DESKTOP_DESKTOP_NAVIGATION_H_

#include "build/build_config.h"

namespace content {
class BrowserContext;
class NavigationThrottleRegistry;
}  // namespace content

namespace aven {

// ChromeContentBrowserClient must stay independent of native window headers.
void AddDesktopNavigationThrottle(
    content::NavigationThrottleRegistry& registry);
#if BUILDFLAG(IS_WIN)
bool IsPinnedPrivateBrowserContext(content::BrowserContext* context);
#endif

}  // namespace aven

#endif  // AVEN_DESKTOP_DESKTOP_NAVIGATION_H_
