#pragma once
#include "MacSearchSession.h"

#ifdef __cplusplus
extern "C" {
#endif
// Synthetic General pane only. Supply three distinct Settings sessions.
// Snapshot: opcode 1 + LE u64 revision + Startup LF Sidebar LF Switcher JSON,
// opcode 2 + LE u64 revision + heading byte (0, 1, 2), or empty to retire.
EidosUi* aven_general_pane_create(EidosBytes window,
                                  EidosBytes startup,
                                  EidosBytes sidebar,
                                  EidosBytes switcher);
#ifdef __cplusplus
}
#endif
