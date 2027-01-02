#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
// Synthetic editor only. No browser command execution.
EidosUi* aven_command_probe_create(EidosBytes session, uint32_t platform);
#ifdef __cplusplus
}
#endif
