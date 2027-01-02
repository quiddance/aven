#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
EidosUi* aven_download_probe_create(EidosBytes window, uint32_t platform);
EidosUi* aven_download_reveal_probe_create(EidosBytes window,
                                           uint32_t platform);
EidosUi* aven_download_filter_probe_create(EidosBytes window,
                                           uint32_t platform);
EidosUi* aven_download_empty_probe_create(EidosBytes window, uint32_t platform);
#ifdef __cplusplus
}
#endif
