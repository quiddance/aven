#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
// Platform 1 = AppKit, 2 = WinUI. Width 300 or 244, height 36.
// One fresh settled row per capture, no snapshot required.
EidosUi* aven_new_tab_capture_create(uint32_t platform, float width);
#ifdef __cplusplus
}
#endif
