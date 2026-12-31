#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
// Fixed synthetic session. Send ASCII 1, 2, 3, then an empty snapshot.
EidosUi* aven_archive_probe_create(EidosBytes session, uint32_t platform);
#ifdef __cplusplus
}
#endif
