#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
// 320 by 44. Platform 1 = AppKit, 2 = WinUI. Bit 0 selects Home over
// Work. Bit 1 places the Library or Downloads control on the right.
EidosUi* aven_footer_capture_create(uint32_t platform, uint32_t state);
#ifdef __cplusplus
}
#endif
