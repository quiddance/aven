#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
// Guest-only New Space. Transfer the root once. Mac = 1, Windows = 2.
EidosUi* aven_space_creation_probe_create(uint32_t platform);
// Mac must register the Aven preset and chevron templates before mounting.
EidosUi* aven_space_creation_icons_probe_create(uint32_t platform);
#ifdef __cplusplus
}
#endif
