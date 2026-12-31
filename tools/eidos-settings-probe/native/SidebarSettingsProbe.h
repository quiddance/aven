#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
// Synthetic sidebar and address settings only. No workspace access.
EidosUi* aven_sidebar_settings_probe_create(EidosBytes window,
                                            EidosBytes session);
#ifdef __cplusplus
}
#endif
