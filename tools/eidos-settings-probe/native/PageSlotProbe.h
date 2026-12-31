#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
// Synthetic page-slot host only. Platform 1 selects Mac, 2 selects Windows.
EidosUi* aven_page_slot_probe_create(EidosBytes window, uint8_t platform);
EidosUi* aven_command_overlay_probe_create(EidosBytes window, uint8_t platform);
EidosUi* aven_command_editor_probe_create(EidosBytes window, uint8_t platform);
#ifdef __cplusplus
}
#endif
