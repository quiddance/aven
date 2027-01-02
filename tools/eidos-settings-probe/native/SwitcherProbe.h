#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
// Synthetic preference controls only. No workspace access.
EidosUi* aven_switcher_probe_create(EidosBytes window, EidosBytes session);
#ifdef __cplusplus
}
#endif
