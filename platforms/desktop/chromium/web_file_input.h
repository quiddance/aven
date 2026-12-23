#ifndef AVEN_DESKTOP_CHROMIUM_WEB_FILE_INPUT_H_
#define AVEN_DESKTOP_CHROMIUM_WEB_FILE_INPUT_H_

#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "third_party/blink/public/mojom/choosers/file_chooser.mojom.h"

namespace aven {

// Keep the requesting frame (including an iframe). Folder uploads require
// separate confirmation and save dialogs have their own policy.
inline bool CanChooseWebFiles(content::WebContents* page,
                              content::RenderFrameHost* frame,
                              blink::mojom::FileChooserParams::Mode mode) {
  using Mode = blink::mojom::FileChooserParams::Mode;
  return (mode == Mode::kOpen || mode == Mode::kOpenMultiple) && page &&
         frame && frame->IsActive() &&
         content::WebContents::FromRenderFrameHost(frame) == page;
}

}  // namespace aven

#endif  // AVEN_DESKTOP_CHROMIUM_WEB_FILE_INPUT_H_
