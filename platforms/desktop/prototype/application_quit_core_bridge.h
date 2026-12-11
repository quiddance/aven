#ifndef AVEN_DESKTOP_APPLICATION_QUIT_CORE_BRIDGE_H_
#define AVEN_DESKTOP_APPLICATION_QUIT_CORE_BRIDGE_H_
#include <stdint.h>
extern "C" {
char* aven_core_workspace_application_quit_stamp(void* workspace, void* child);
char* aven_core_private_window_application_quit_stamp(void* window,
                                                      const char* generation);
char* aven_core_private_preview_application_quit_stamp(void* window,
                                                       const char* generation,
                                                       const char* id,
                                                       const char* page);
// Existing pure auxiliary identity query, also used by quit preparation.
int32_t aven_core_links_auxiliary_revision(void* workspace,
                                           const char* id,
                                           const char* page,
                                           const char* profile,
                                           uint64_t* revision);
int32_t aven_core_workspace_commit_application_quit(void* workspace,
                                                    const char* json,
                                                    char** authorized_stamps,
                                                    char** error);
}
#endif
