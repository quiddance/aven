#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
// Synthetic Startup controls only. No workspace access.
EidosUi* aven_startup_probe_create(EidosBytes window, EidosBytes session);
#ifdef __cplusplus
}
#endif
