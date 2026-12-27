#ifndef AVEN_DESKTOP_HISTORY_IMPORT_CORE_BRIDGE_H_
#define AVEN_DESKTOP_HISTORY_IMPORT_CORE_BRIDGE_H_

#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

// Worker-safe. Each successful call returns 1 and synchronously visits borrowed
// UTF-8 strings once. gecko is 0 for Chromium and 1 for Firefox-family stores.
// The query returns URL, title, source timestamp and a one-based newest-first
// rank. Older bridges omit the rank and cannot guarantee a recent prefix.
typedef void (*AvenHistoryQuery)(void*, const char* sql);
typedef void (*AvenHistoryVisit)(void*,
                                 const char* url,
                                 const char* title,
                                 int64_t unix_micros);
int32_t aven_core_history_import_query(int32_t gecko,
                                       void* sink,
                                       AvenHistoryQuery visit);
int32_t aven_core_history_import_visit(int32_t gecko,
                                       const char* url,
                                       const char* title,
                                       int64_t micros,
                                       void* sink,
                                       AvenHistoryVisit visit);

#ifdef __cplusplus
}
#endif
#endif
