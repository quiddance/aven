#ifndef AVEN_DESKTOP_SITE_STYLE_CORE_BRIDGE_H_
#define AVEN_DESKTOP_SITE_STYLE_CORE_BRIDGE_H_

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// All visitors copy borrowed UTF-8 strings synchronously. Ordinary service,
// draft and policy operations belong to the workspace UI sequence. Open only
// with a null workspace and update_prepare use independent immutable data on a
// worker. Only a surviving UI owner attaches the parsed service to its weak
// workspace before any read/write/policy operation. All handles retire on UI.
typedef void* AvenCoreSiteStylesHandle;
typedef void* AvenCoreSiteStyleDraftHandle;
typedef void* AvenCoreSiteStyleRequestHandle;
typedef void* AvenCorePreparedStylesHandle;
AvenCoreSiteStylesHandle aven_core_site_styles_open(void* workspace,
                                                    const uint8_t* styles,
                                                    size_t style_count,
                                                    const uint8_t* cleanup,
                                                    size_t cleanup_count,
                                                    const uint8_t* cache,
                                                    size_t cache_count);
int32_t aven_core_site_styles_attach(AvenCoreSiteStylesHandle, void* workspace);
void aven_core_site_styles_close(AvenCoreSiteStylesHandle);
typedef void (*AvenCoreSiteStyleStateVisitor)(void*,
                                              int32_t transparent,
                                              int32_t automatic,
                                              int32_t updating,
                                              double checked_at,
                                              int64_t site_count,
                                              const char* error);
typedef void (*AvenCoreSiteStyleRowVisitor)(void*,
                                            const char* host,
                                            int32_t custom,
                                            int32_t enabled);
int32_t aven_core_site_styles_visit(AvenCoreSiteStylesHandle,
                                    const char* query,
                                    void*,
                                    AvenCoreSiteStyleStateVisitor,
                                    AvenCoreSiteStyleRowVisitor);
typedef void (*AvenCoreSiteStyleCSSVisitor)(void*,
                                            const char* css,
                                            int32_t transparent);
// One effective main-document style; private/internal/unsupported pages clear
// CSS and native transparency. No page state, navigation or preference changes.
int32_t aven_core_site_styles_resolve(AvenCoreSiteStylesHandle,
                                      const char* address,
                                      int32_t is_private,
                                      void*,
                                      AvenCoreSiteStyleCSSVisitor);
AvenCoreSiteStyleDraftHandle aven_core_site_style_draft_open(
    AvenCoreSiteStylesHandle,
    const char* host);
void aven_core_site_style_draft_close(AvenCoreSiteStyleDraftHandle);
int32_t aven_core_site_style_draft_edit(AvenCoreSiteStyleDraftHandle,
                                        const char* host,
                                        int32_t enabled,
                                        const char* css);
typedef void (*AvenCoreSiteStyleDraftVisitor)(void*,
                                              const char* host,
                                              int32_t enabled,
                                              const char* css,
                                              int32_t exact_override,
                                              int32_t valid);
int32_t aven_core_site_style_draft_visit(AvenCoreSiteStyleDraftHandle,
                                         void*,
                                         AvenCoreSiteStyleDraftVisitor);
// Choice -1 reads the current effective setting, 0/1 explicitly edits it.
// Returns -1 on failure. The selector and label are borrowed during the visit.
typedef void (*AvenCoreHiddenVisitor)(void*,
                                      const char* selector,
                                      const char* label);
int32_t aven_core_site_appearance(AvenCoreSiteStyleDraftHandle,
                                  int32_t choice,
                                  void*,
                                  AvenCoreHiddenVisitor);
int32_t aven_core_site_element(AvenCoreSiteStyleDraftHandle,
                               const char* selector,
                               int32_t hide);
int32_t aven_core_site_preview_allowed(AvenCoreSiteStylesHandle,
                                       const char* space,
                                       const char* profile);
int32_t aven_core_site_preview(AvenCoreSiteStyleDraftHandle,
                               const char* address,
                               void*,
                               AvenCoreSiteStyleCSSVisitor);
// Page tint is carried in the normal resolved and preview styles. Hue and
// strength are fractions. Strength zero clears the tint without changing CSS.
int32_t aven_core_site_tint_get(AvenCoreSiteStyleDraftHandle,
                                double* hue,
                                double* strength);
int32_t aven_core_site_tint_set(AvenCoreSiteStyleDraftHandle,
                                double hue,
                                double strength);

// Supply a process-lifetime SHA-256 adapter on the UI sequence. Execution
// requires a separate native check of the active primary document and settings.
typedef void (*AvenCoreSiteScriptHash)(const uint8_t* bytes,
                                       size_t count,
                                       uint8_t* digest);
typedef void (*AvenCoreSiteScriptVisitor)(void*,
                                          const char* origin,
                                          const char* profile_label,
                                          const char* source,
                                          int32_t saved,
                                          int32_t enabled,
                                          int32_t pending_revocation);
int32_t aven_core_site_script_attach(AvenCoreSiteStylesHandle,
                                     AvenCoreSiteScriptHash);
int32_t aven_core_site_script_bind(AvenCoreSiteStyleDraftHandle,
                                   const char* space,
                                   const char* profile,
                                   const char* origin);
int32_t aven_core_site_script_read(AvenCoreSiteStyleDraftHandle,
                                   void*,
                                   AvenCoreSiteScriptVisitor);
// Actions 0 Save Disabled, 1 Enable, 2 Disable, 3 Delete, 4 Run once.
// 0 refused (release error with aven_core_dispose_string), 1 requires
// confirmation of this exact action and source, 2 accepted. Run never saves.
int32_t aven_core_site_script_change(AvenCoreSiteStyleDraftHandle,
                                     int32_t action,
                                     const char* source,
                                     int32_t confirmed,
                                     char** error);
int32_t aven_core_site_script_approved(AvenCoreSiteStylesHandle,
                                       const char* space,
                                       const char* profile,
                                       const char* origin,
                                       void*,
                                       AvenCoreSiteScriptVisitor);

// Save/reset use the existing atomic workspace mutation and preference effects.
// Failure preserves the draft and current saved rules. Release error with the
// existing aven_core_dispose_string function. Reset removes only the exact
// host.
// A null key lists this host's features. Edits affect only this draft.
typedef void (*AvenCoreCleanupVisitor)(void*,
                                       const char* key,
                                       const char* title,
                                       const char* detail,
                                       int32_t enabled);
int32_t aven_core_site_style_cleanup(AvenCoreSiteStyleDraftHandle,
                                     const char* key,
                                     int32_t enabled,
                                     void*,
                                     AvenCoreCleanupVisitor);
int32_t aven_core_site_style_draft_save(AvenCoreSiteStyleDraftHandle,
                                        int32_t reset,
                                        char** error);
typedef void (*AvenCoreSiteStyleRequestVisitor)(void*,
                                                const char* url,
                                                const char* etag);
AvenCoreSiteStyleRequestHandle aven_core_site_styles_update_begin(
    AvenCoreSiteStylesHandle,
    int32_t force,
    void*,
    AvenCoreSiteStyleRequestVisitor);
void aven_core_site_styles_update_cancel(AvenCoreSiteStylesHandle,
                                         AvenCoreSiteStyleRequestHandle,
                                         int32_t failed);
// Close only releases ownership; cancel/commit explicitly finish UI policy.
void aven_core_site_styles_update_close(AvenCoreSiteStyleRequestHandle);
AvenCorePreparedStylesHandle aven_core_site_styles_update_prepare(
    AvenCoreSiteStyleRequestHandle,
    const char* final_url,
    int32_t status,
    const uint8_t* bytes,
    size_t count,
    const char* etag);
// Cache replacement and publication are one UI-sequence commit, matching the
// existing Mac policy. Invalid, cancelled or stale requests never write.
int32_t aven_core_site_styles_update_commit(AvenCoreSiteStylesHandle,
                                            AvenCoreSiteStyleRequestHandle,
                                            AvenCorePreparedStylesHandle,
                                            const char* captured_cache_path);
void aven_core_site_styles_prepared_close(AvenCorePreparedStylesHandle);
int32_t aven_core_site_styles_redirect_allowed(const char* from,
                                               const char* to);

#ifdef __cplusplus
}
#endif

#endif
