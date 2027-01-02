#pragma once
#include "eidos_ui.h"

#ifdef __cplusplus
extern "C" {
#endif
EidosUi* aven_workspace_probe_create(uint32_t platform);
// Setup pages 1 blocking, 2 default browser, 3 search. Static borrowed bytes.
// Steps 1–3 supply frames and expected events. Step 4 clears with empty bytes.
EidosUi* aven_setup_probe_create(uint32_t platform, uint32_t page);
EidosBytes aven_setup_probe_sample(uint32_t platform,
                                   uint32_t page,
                                   uint32_t step,
                                   uint32_t event);
// Composed setup pages use the same numbering and withdrawal convention.
// Pages 1–3 separate body and navigation with a newline. Ready (5), tour
// (6) and Windows Help replay (7) each use a single frame. Pass it intact.
EidosUi* aven_setup_page_create(uint32_t platform, uint32_t page);
EidosBytes aven_setup_page_sample(uint32_t platform,
                                  uint32_t page,
                                  uint32_t step,
                                  uint32_t event);
EidosUi* aven_footer_probe_create(uint32_t platform);
// Static borrowed bytes. Steps 1–3 expect Downloads, Create and Space Home.
// Step 4 mounts a fresh footer and step 5 clears the window.
EidosBytes aven_footer_probe_sample(uint32_t platform,
                                    uint32_t step,
                                    uint32_t event);
#ifdef __cplusplus
}
#endif
