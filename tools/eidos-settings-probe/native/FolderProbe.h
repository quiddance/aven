#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
// Synthetic Mac (1) or Windows (2) folder preview. Transfer the root once.
EidosUi* aven_folder_probe_create(uint32_t platform);
#ifdef __cplusplus
}
#endif
