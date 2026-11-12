#ifndef AVEN_EMBEDDER_AVEN_TRANSPARENCY_RENDERER_H_
#define AVEN_EMBEDDER_AVEN_TRANSPARENCY_RENDERER_H_

namespace content {
class RenderFrame;
}

void AvenInstallTransparencyObserver(content::RenderFrame* frame);
void AvenRunTransparencyAtDocumentStart(content::RenderFrame* frame);

#endif
