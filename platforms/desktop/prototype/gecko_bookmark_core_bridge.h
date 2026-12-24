#ifndef AVEN_DESKTOP_GECKO_BOOKMARK_CORE_BRIDGE_H_
#define AVEN_DESKTOP_GECKO_BOOKMARK_CORE_BRIDGE_H_

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Borrowed UTF-8 strings. A null URL identifies a folder. The caller must
// stop if append returns anything other than 1 and propagate that status.
typedef int32_t (*AvenGeckoBookmarkAdd)(void*,
                                        int64_t id,
                                        int64_t parent,
                                        const char* guid,
                                        const char* title,
                                        const char* url);
typedef int32_t (*AvenGeckoBookmarkRead)(void* source,
                                         const char* sql,
                                         void* rows,
                                         AvenGeckoBookmarkAdd append);

// Synchronous detached parse. Success (1) returns an owned bookmark handle
// released by aven_core_bookmark_close. An unreadable/empty source (-1),
// oversized source (-2), or canceled read (-3) returns null.
void* aven_core_gecko_bookmark_import(void* source,
                                      AvenGeckoBookmarkRead read,
                                      int32_t* status);

#ifdef __cplusplus
}
#endif
#endif
