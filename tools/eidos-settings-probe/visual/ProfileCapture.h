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
// One fresh grid per capture. Send ASCII '0' (Circle) or '1' (Person) once.
// Width 412 or 360. AppKit (1) height 230, WinUI (2) height 190.
// AppKit must register and preflight all 84 Aven preset templates before
// attaching the root and keep them registered until disposal.
EidosUi* aven_preset_capture_create(uint32_t platform,
                                    uint32_t width,
                                    uint32_t height);
#ifdef __cplusplus
}
#endif
