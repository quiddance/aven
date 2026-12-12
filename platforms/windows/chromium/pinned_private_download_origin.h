#ifndef AVEN_WINDOWS_CHROMIUM_PINNED_PRIVATE_DOWNLOAD_ORIGIN_H_
#define AVEN_WINDOWS_CHROMIUM_PINNED_PRIVATE_DOWNLOAD_ORIGIN_H_

#include "base/functional/callback.h"
#include "ui/gfx/native_ui_types.h"

class GURL;

namespace content {
class BrowserContext;
class WebContents;
}  // namespace content

namespace aven {

// The owner returns the exact currently attached private renderer HWND.
// Save As completion may run while the native chooser is still foreground.
using PinnedPrivateDownloadOrigin =
    base::RepeatingCallback<gfx::AcceleratedWidget(const GURL&,
                                                   bool chooser_result)>;

bool MarkPinnedPrivateDownloads(content::BrowserContext& context);
bool IsPinnedPrivateDownloads(content::BrowserContext* context);
void RegisterPinnedPrivateDownloadOrigin(content::WebContents& page,
                                         PinnedPrivateDownloadOrigin origin);
gfx::AcceleratedWidget PinnedPrivateDownloadOwner(content::WebContents* page,
                                                  const GURL& url,
                                                  bool chooser_result);

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_PINNED_PRIVATE_DOWNLOAD_ORIGIN_H_
