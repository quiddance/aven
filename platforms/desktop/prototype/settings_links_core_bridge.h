#ifndef AVEN_DESKTOP_SETTINGS_LINKS_CORE_BRIDGE_H_
#define AVEN_DESKTOP_SETTINGS_LINKS_CORE_BRIDGE_H_
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// UI sequence only; copied synchronous values. No existing Settings table
// grows.
enum AvenCoreLinksPreference {
  AVEN_LINKS_GLOBAL_GLANCE,
  AVEN_LINKS_MODIFIER_GLANCE,
  AVEN_LINKS_EXTERNAL_GLANCE,
  AVEN_LINKS_PINNED_QUICK_VIEW,
};
typedef void (*AvenCoreLinksSettingsVisitor)(void*,
                                             int32_t global_glance,
                                             int32_t modifier_glance,
                                             int32_t external_glance,
                                             int32_t pinned_quick_view,
                                             int32_t archive_hours);
int32_t aven_core_links_settings_visit(void*,
                                       void*,
                                       AvenCoreLinksSettingsVisitor);
int32_t aven_core_links_settings_set(void*,
                                     int32_t key,
                                     int32_t expected,
                                     int32_t value,
                                     char** error);
int32_t aven_core_links_settings_set_archive(void*,
                                             int32_t expected,
                                             int32_t value,
                                             char** error);
int32_t aven_core_links_assign_website(void*,
                                       const char* host,
                                       const char* expected_profile,
                                       const char* profile,
                                       char** error);
// Internal renderer link policy, independent of Traffic's external routing.
// Both expected_target/page nil reads the current actual target profile. Both
// present begin only while source/policy/target still match. Strings are owned.
struct AvenCoreRegularWindow;
char* aven_core_links_glance_request(void*,
                                     struct AvenCoreRegularWindow*,
                                     const char* source_tab,
                                     const char* source_profile,
                                     const char* url,
                                     uint32_t flags,
                                     const char* expected_target,
                                     const char* page_instance);
// Genuine auxiliary identity; no regular window/tab parameter is accepted.
int32_t aven_core_links_auxiliary_revision(void*,
                                           const char* id,
                                           const char* page,
                                           const char* profile,
                                           uint64_t* revision);
char* aven_core_links_auxiliary_child(void*, const char* id, const char* page);
void* aven_core_links_auxiliary_plan(void*,
                                     const char* id,
                                     const char* page,
                                     const char* profile,
                                     uint64_t revision,
                                     const char* source_url,
                                     const char* url,
                                     uint32_t flags,
                                     int32_t* resolved_mode);
typedef void (*AvenCoreGlanceLinkVisitor)(void*,
                                          int32_t mode,
                                          const char* profile,
                                          const char* source_owner);
int32_t aven_core_links_auxiliary_plan_visit(void*,
                                             void*,
                                             AvenCoreGlanceLinkVisitor);
char* aven_core_links_auxiliary_plan_begin(void*, const char* page);
void aven_core_links_auxiliary_plan_destroy(void*);
// Confirmed cross-profile promotion. Save prepares one owned pending row;
// rollback removes it only while untouched/unopened. No request starts here.
void* aven_core_links_reload_plan(void*,
                                  const char* id,
                                  const char* page,
                                  const char* profile,
                                  const char* space);
typedef void (*AvenCoreGlanceReloadVisitor)(void*,
                                            const char* space,
                                            const char* profile,
                                            const char* title,
                                            const char* url,
                                            const char* pending_tab);
int32_t aven_core_links_reload_visit(void*, void*, AvenCoreGlanceReloadVisitor);
char* aven_core_links_reload_save(void*,
                                  struct AvenCoreRegularWindow*,
                                  char** error);
int32_t aven_core_links_reload_rollback(void*);
int32_t aven_core_links_reload_ready(void*);
void aven_core_links_reload_destroy(void*);
// Regular Glance sessions only. Native admission also requires exact live
// document/profile, no foreground/media/unload/modal/promotion and quiet close.
int32_t aven_core_links_glance_touch(void*,
                                     const char* id,
                                     const char* page,
                                     const char* profile,
                                     double now);
int32_t aven_core_links_glance_can_archive(void*,
                                           const char* id,
                                           const char* page,
                                           const char* profile,
                                           double now);
// Called after the normal close token exists, before ClosePage. A failed atomic
// save leaves the whole Workspace unchanged; the host cancels that token and
// retains its page. Success archives once; normal finish-close owns retirement.
int32_t aven_core_links_glance_archive(void*,
                                       const char* id,
                                       const char* page,
                                       const char* profile,
                                       const char* close_token,
                                       const char* expected_url,
                                       const char* expected_title,
                                       double now,
                                       char** error);
#ifdef __cplusplus
}
#endif
#endif
