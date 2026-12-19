#ifndef AVEN_WINDOWS_CHROMIUM_EXTENSION_ROUTES_H_
#define AVEN_WINDOWS_CHROMIUM_EXTENSION_ROUTES_H_

#include <string>
#include "base/functional/callback.h"

namespace content {
class BrowserContext;
class WebContents;
struct OpenURLParams;
}  // namespace content
namespace aven {
// UI sequence only. Chromium's ordinary browser keeps its own UI unless
// the Windows host has registered these routes.
struct ExtensionRoutes {
  using Reply = base::OnceCallback<void(bool accepted, bool grant_hosts)>;
  content::WebContents* (*source)(content::WebContents*,
                                  content::BrowserContext*,
                                  const std::string&) = nullptr;
  void (*prompt)(content::WebContents*,
                 content::BrowserContext*,
                 const std::u16string&,
                 const std::u16string&,
                 const std::string&,
                 const std::u16string&,
                 const std::u16string&,
                 bool,
                 Reply) = nullptr;
  void (*installed)(content::BrowserContext*, const std::string&) = nullptr;
};
extern ExtensionRoutes extension_routes;
// Scoped to the exact, Chromium-validated tabs.create call. This authorizes
// creating a tab without manufacturing activation for the destination.
extern const content::OpenURLParams* extension_open;
}  // namespace aven
#endif
