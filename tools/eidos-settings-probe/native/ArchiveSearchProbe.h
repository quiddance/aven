#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
// Synthetic AppKit search. Send initial, match, refresh, empty, empty-again,
// reset and close as ASCII snapshots around the prescribed editor events.
EidosUi* aven_archive_search_probe_create(void);
#ifdef __cplusplus
}
#endif
