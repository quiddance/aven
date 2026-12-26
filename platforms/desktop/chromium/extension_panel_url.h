#ifndef AVEN_DESKTOP_EXTENSION_PANEL_URL_H_
#define AVEN_DESKTOP_EXTENSION_PANEL_URL_H_

#include <optional>
#include <string>

#include "chrome/browser/extensions/api/side_panel/side_panel_service.h"
#include "extensions/common/extension.h"
#include "extensions/common/mojom/api_permission_id.mojom.h"
#include "extensions/common/permissions/permissions_data.h"
#include "url/gurl.h"

namespace aven {
struct PanelResource {
  GURL url;
  std::string path;
  std::optional<int> tab;

  bool operator==(const PanelResource&) const = default;

  // Window requests can neither replace nor dismiss contextual panels.
  bool AllowsRequest(bool open, bool window_only) const {
    if (window_only)
      return !tab;
    return open || tab.has_value();
  }
};

// Honor per-tab opt-outs even when a caller requests the window default.
// A tab-specific panel remains distinct even if it uses the default path.
inline PanelResource ResolvePanel(extensions::SidePanelService* service,
                                  const extensions::Extension& extension,
                                  int tab,
                                  bool window_only) {
  if (!service || tab < 0 || extension.manifest_version() != 3 ||
      !extension.permissions_data()->HasAPIPermission(
          extensions::mojom::APIPermissionID::kSidePanel))
    return {};
  auto options = service->GetOptions(extension, tab);
  if (window_only) {
    if (!options.enabled.value_or(false))
      return {};
    options = service->GetOptions(extension, std::nullopt);
  }
  if (!options.enabled.value_or(false) || !options.path ||
      options.path->empty())
    return {};
  const GURL url = extension.GetResourceURL(*options.path);
  if (!url.is_valid() || !url.SchemeIs("chrome-extension") ||
      url.host() != extension.id() || url.has_username() ||
      url.has_password() || url.has_port())
    return {};
  return {url, *options.path, options.tab_id};
}

inline GURL ActionPanelURL(extensions::SidePanelService* service,
                           const extensions::Extension& extension,
                           int tab) {
  return ResolvePanel(service, extension, tab, false).url;
}

}  // namespace aven
#endif
