#pragma once
#include "MacSearchSession.h"

#ifdef __cplusplus
extern "C" {
#endif
// Synthetic General pane only. Supply four distinct Settings sessions.
// Snapshot: opcode 1 + LE u64 revision + Startup LF Default LF Sidebar LF
// Switcher JSON, opcode 2 + LE u64 revision + heading byte (0, 1, 2, 3), or
// empty to retire.
EidosUi* aven_general_pane_create(EidosBytes window,
                                  EidosBytes startup,
                                  EidosBytes default_browser,
                                  EidosBytes sidebar,
                                  EidosBytes switcher);
// Five distinct sessions. Append LF Web transparency JSON to opcode 1.
// Opcode 2 additionally accepts heading byte 4 for Web transparency.
EidosUi* aven_general_transparency_create(EidosBytes window,
                                          EidosBytes startup,
                                          EidosBytes default_browser,
                                          EidosBytes sidebar,
                                          EidosBytes switcher,
                                          EidosBytes transparency);
// Six distinct sessions. Append LF Updates JSON after Web transparency.
// Opcode 2 additionally accepts heading byte 5 for Updates.
EidosUi* aven_general_updates_create(EidosBytes window,
                                     EidosBytes startup,
                                     EidosBytes default_browser,
                                     EidosBytes sidebar,
                                     EidosBytes switcher,
                                     EidosBytes transparency,
                                     EidosBytes updates);
#ifdef __cplusplus
}
#endif
