#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
EidosUi* aven_desktop_probe_create(EidosBytes window);
EidosUi* aven_desktop_toolbar_probe_create(EidosBytes window);
#ifdef __cplusplus
}
#endif
