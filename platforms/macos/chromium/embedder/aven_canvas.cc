#include "aven_embedder/lorica_canvas.mojom.h"
#include "base/command_line.h"

namespace lorica::canvas {
bool CanvasEnabled() {
  return base::CommandLine::ForCurrentProcess()->HasSwitch("aven-reduce-webgl");
}
}  // namespace lorica::canvas

#include "aven_embedder/lorica_blink.inc"
