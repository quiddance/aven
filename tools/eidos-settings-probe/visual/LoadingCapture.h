#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
// Transparent 320 x 180 AppKit pane. dark: 0 light, 1 dark.
// index: 0 at 20%, 1 at 85%. Badge surface is packed sRGB 0xRRGGBBAA.
EidosUi* aven_loading_capture_create(uint32_t dark,
                                     uint32_t index,
                                     uint32_t background_rgba);
#ifdef __cplusplus
}
#endif
