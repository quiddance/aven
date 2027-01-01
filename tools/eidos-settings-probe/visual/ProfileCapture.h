#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
// Closed synthetic header only. Platform 1 = AppKit, 2 = WinUI.
// Send one ASCII selection byte ('0' or '1') per snapshot.
EidosUi* aven_profile_capture_create(uint32_t platform,
                                     uint32_t width,
                                     uint32_t height);
#ifdef __cplusplus
}
#endif
