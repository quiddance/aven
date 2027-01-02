#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
// Synthetic Mac (1) or Windows (2) Essentials grid. Transfer the root once.
EidosUi* aven_essentials_probe_create(uint32_t platform);
#ifdef __cplusplus
}
#endif
