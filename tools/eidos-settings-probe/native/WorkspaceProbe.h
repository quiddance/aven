#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
EidosUi* aven_workspace_probe_create(uint32_t platform);
EidosUi* aven_footer_probe_create(uint32_t platform);
// Static borrowed bytes. Steps 1–3 expect Downloads, Create and Space Home.
// Step 4 mounts a fresh footer and step 5 clears the window.
EidosBytes aven_footer_probe_sample(uint32_t platform,
                                    uint32_t step,
                                    uint32_t event);
#ifdef __cplusplus
}
#endif
