#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
// One synthetic opening with canonical Swift UUIDs. Supply a fresh session on reopen.
// Snapshot: increasing positive little-endian uint64 revision followed by v1 search JSON.
// The revision alone retires the opening. Drop the root on any rejection.
EidosUi* aven_mac_search_session_create(EidosBytes window, EidosBytes session);
#ifdef __cplusplus
}
#endif
