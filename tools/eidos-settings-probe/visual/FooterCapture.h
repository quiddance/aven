#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
// 320 by 44. Platform 1 = AppKit, 2 = WinUI. Bit 0 selects Home over
// Work. Bit 1 places the Library or Downloads control on the right.
EidosUi* aven_footer_capture_create(uint32_t platform, uint32_t state);
#if defined(__APPLE__) && defined(__MACH__)
// AppKit template trial only. Resolve straight sRGB 0xRRGGBBAA for the
// current appearance. State bits and dimensions match the capture above.
EidosUi* aven_footer_capture_create_with_tints(uint32_t state,
                                               uint32_t primary,
                                               uint32_t secondary);
#endif
#ifdef __cplusplus
}
#endif
