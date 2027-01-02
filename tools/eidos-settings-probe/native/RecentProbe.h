#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
// Synthetic Recent Tabs rows only. No workspace access.
EidosUi* aven_recent_probe_create(EidosBytes window, EidosBytes session);
#ifdef __cplusplus
}
#endif
