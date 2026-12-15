#ifndef AVEN_SETTINGS_SHORTCUT_ICON_CORE_BRIDGE_H_
#define AVEN_SETTINGS_SHORTCUT_ICON_CORE_BRIDGE_H_
#include <stdint.h>
extern "C" {
char* aven_core_workspace_integrations(void* workspace, const char* request);
char* aven_core_workspace_get_application_icon(void* workspace);
int32_t aven_core_workspace_set_application_icon(void* workspace,
                                                 const char* expected,
                                                 const char* choice,
                                                 char** error);
char* aven_core_workspace_shortcut_catalog(void* workspace,
                                           void* child,
                                           const char* query);
int32_t aven_core_workspace_set_shortcut(void* workspace,
                                         const char* expected_token,
                                         int32_t action,
                                         const char* command,
                                         const char* key,
                                         uint64_t modifiers,
                                         char** error);
typedef void (*AvenCoreShortcutVisitor)(void* context,
                                        const char* command,
                                        const char* key,
                                        uint64_t modifiers);
int32_t aven_core_workspace_visit_shortcuts(void* workspace,
                                            int32_t scope,
                                            void* context,
                                            AvenCoreShortcutVisitor visitor);
char* aven_core_normalize_shortcut(const char* key,
                                   uint64_t modifiers,
                                   uint64_t* normalized_modifiers);
char* aven_core_workspace_shortcut_intent(void* workspace,
                                          void* child,
                                          const char* command,
                                          const char* selected,
                                          int32_t context_flags,
                                          int32_t library);
char* aven_core_private_window_shortcut_intent(void* private_window,
                                               const char* generation,
                                               const char* command,
                                               const char* selected,
                                               int32_t context_flags,
                                               int32_t library);
}
#endif
