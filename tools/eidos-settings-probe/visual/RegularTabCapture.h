#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
// Platform 1 = AppKit, 2 = WinUI. Width 300 or 244, height 37.
// State 0 = inactive, 1 = active, 2 = inactive in tab selection.
EidosUi* aven_regular_tab_capture_create(uint32_t platform,
                                         float width,
                                         uint32_t state);
#ifdef __cplusplus
}
#endif
