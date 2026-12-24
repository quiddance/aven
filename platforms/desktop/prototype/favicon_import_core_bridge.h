#ifndef AVEN_DESKTOP_FAVICON_IMPORT_CORE_BRIDGE_H_
#define AVEN_DESKTOP_FAVICON_IMPORT_CORE_BRIDGE_H_

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Synchronous borrowed buffers for a single selected profile. A null key
// requests the Gecko page index (positive id, UTF-8 URL), otherwise bind
// the key as text and return individual raster candidates (id zero).
typedef void (*AvenFaviconRow)(void*, int64_t, const uint8_t*, int32_t);
typedef int32_t (*AvenFaviconQuery)(void*,
                                    const char* sql,
                                    const char* key,
                                    void* rows,
                                    AvenFaviconRow append);
typedef int32_t (*AvenFaviconPNG)(void*,
                                  const uint8_t* raw,
                                  int32_t size,
                                  uint8_t* png,
                                  int32_t capacity);
typedef int32_t (*AvenFaviconReceive)(void*,
                                      const char*,
                                      const uint8_t*,
                                      int32_t);

// Returns 1 on success. Stage the output until the source has been rechecked.
// Query and receive return 1 on success. PNG returns the encoded size or zero.
int32_t aven_core_read_browser_favicons(int32_t gecko,
                                        const char* const* urls,
                                        int32_t count,
                                        void* context,
                                        AvenFaviconQuery query,
                                        AvenFaviconPNG normalize,
                                        AvenFaviconReceive receive);

#ifdef __cplusplus
}
#endif
#endif
