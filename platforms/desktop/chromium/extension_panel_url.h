#ifndef AVEN_DESKTOP_EXTENSION_PANEL_URL_H_
#define AVEN_DESKTOP_EXTENSION_PANEL_URL_H_

#include "chrome/browser/extensions/api/side_panel/side_panel_service.h"
#include "extensions/common/extension.h"
#include "extensions/common/mojom/api_permission_id.mojom.h"
#include "extensions/common/permissions/permissions_data.h"
#include "url/gurl.h"

namespace aven {
// Honor per-tab opt-outs and accept only this extension's packaged resources.
inline GURL ActionPanelURL(extensions::SidePanelService* service,
                           const extensions::Extension& extension,
                           int tab) {
  if (!service || tab < 0 || extension.manifest_version() != 3 ||
      !extension.permissions_data()->HasAPIPermission(
          extensions::mojom::APIPermissionID::kSidePanel))
    return {};
  const auto options = service->GetOptions(extension, tab);
  if (!options.enabled.value_or(false) || !options.path ||
      options.path->empty())
    return {};
  const GURL url = extension.GetResourceURL(*options.path);
  if (!url.is_valid() || !url.SchemeIs("chrome-extension") ||
      url.host() != extension.id() || url.has_username() ||
      url.has_password() || url.has_port())
    return {};
  return url;
}

}  // namespace aven
#endif
