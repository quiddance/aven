#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
// Single transient opening. See MacSearch.md for the fixed synthetic frame sequence.
EidosUi* aven_mac_search_probe_create(EidosBytes window, EidosBytes session);
#ifdef __cplusplus
}
#endif
