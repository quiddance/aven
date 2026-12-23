#ifndef AVEN_CONTENT_BLOCKING_CORE_BRIDGE_H_
#define AVEN_CONTENT_BLOCKING_CORE_BRIDGE_H_

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Synchronous copied snapshot. Returns 1 and visits state once followed by
// sorted exact-host rows, or returns 0 without visiting. Mutations during a
// visit are refused by the shared workspace transaction.
int32_t aven_core_workspace_visit_content_blocking(
    void* workspace,
    void* context,
    void (*state)(void*, int32_t ads, int32_t trackers),
    void (*row)(void*, const char* host, int32_t ads, int32_t trackers));
// Optional regular HTTP(S) site controls. Strings are borrowed for one
// synchronous visit. Missing capabilities have empty hosts. No private data.
void aven_core_workspace_visit_page_site_controls(
    void* workspace,
    const char* committed_url,
    int32_t is_private,
    void* context,
    void (*visit)(void*,
                  const char* settings,
                  const char* style_host,
                  int32_t transparency,
                  int32_t enabled,
                  const char* blocking_host,
                  int32_t block_ads,
                  int32_t block_trackers,
                  int32_t allow_ads,
                  int32_t allow_trackers));
// Normalizes an HTTP(S) address. Two zero values remove the exact-host rule.
// Returns AvenCoreWorkspaceStatus; errors use aven_core_dispose_string.
int32_t aven_core_workspace_set_content_blocking_exception(void* workspace,
                                                           const char* input,
                                                           int32_t ads,
                                                           int32_t trackers,
                                                           int32_t add_only,
                                                           char** error);

#ifdef __cplusplus
}
#endif
#endif
