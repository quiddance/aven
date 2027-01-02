#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif

// The caller transfers this synthetic UI once on its creating thread.
EidosUi* aven_history_probe_create(void);

#ifdef __cplusplus
}
#endif
