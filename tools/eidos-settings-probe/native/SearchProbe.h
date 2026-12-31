#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
// Preflight both regular arrow.left and magnifyingglass in the packaged font.
EidosUi* aven_search_probe_create(EidosBytes window, EidosBytes session);
// Closed-list frames 2 and 5 only, followed by an empty clear.
EidosUi* aven_closed_search_probe_create(EidosBytes window, EidosBytes session);
#ifdef __cplusplus
}
#endif
