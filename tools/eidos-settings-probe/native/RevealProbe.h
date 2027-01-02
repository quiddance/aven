#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
// Synthetic Settings heading reveal only. No workspace access.
EidosUi* aven_reveal_probe_create(EidosBytes window, EidosBytes session);
#ifdef __cplusplus
}
#endif
