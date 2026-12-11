#ifndef AVEN_WINDOWS_SITE_STYLE_RENDERER_H_
#define AVEN_WINDOWS_SITE_STYLE_RENDERER_H_

namespace content {
class RenderFrame;
}
namespace aven {
void InstallSiteStyleObserver(content::RenderFrame*);
void ApplySiteStyleAtDocumentStart(content::RenderFrame*);
}  // namespace aven

#endif
