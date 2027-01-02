#ifndef AVEN_EMBEDDER_AVEN_SIGNALS_H_
#define AVEN_EMBEDDER_AVEN_SIGNALS_H_

#include "base/command_line.h"

namespace lorica::canvas {
inline bool CanvasEnabled() {
  return base::CommandLine::ForCurrentProcess()->HasSwitch("aven-reduce-webgl");
}
}  // namespace lorica::canvas

#include "aven_embedder/lorica_signals.h"
#endif
