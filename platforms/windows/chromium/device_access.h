#ifndef AVEN_WINDOWS_CHROMIUM_DEVICE_ACCESS_H_
#define AVEN_WINDOWS_CHROMIUM_DEVICE_ACCESS_H_

#include "content/public/browser/web_contents_delegate.h"

namespace aven {

// Only interactive pages enroll. Hover snapshots, background service pages
// and screen/tab capture deliberately keep the default refusal.
void ConfigureAuxiliaryTrust(content::WebContents* page);

class DeviceAccessDelegate : public content::WebContentsDelegate {
 public:
  static void Request(content::WebContents* page,
                      const content::MediaStreamRequest& request,
                      content::MediaResponseCallback callback);
  static bool Check(content::RenderFrameHost* frame,
                    const url::Origin& origin,
                    blink::mojom::MediaStreamType type);

  void RequestMediaAccessPermission(
      content::WebContents* page,
      const content::MediaStreamRequest& request,
      content::MediaResponseCallback callback) override;
  bool CheckMediaAccessPermission(content::RenderFrameHost* frame,
                                  const url::Origin& origin,
                                  blink::mojom::MediaStreamType type) override;
};

}  // namespace aven
#endif
