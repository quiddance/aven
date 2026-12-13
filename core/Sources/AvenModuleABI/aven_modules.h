#ifndef AVEN_MODULES_H_
#define AVEN_MODULES_H_

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

// The catalog is immutable. Both strings are borrowed, process-lifetime UTF-8.
typedef struct {
  const char* id;
  const char* title;
} AvenGeneralInfo;

size_t aven_general_count_v1(void);
AvenGeneralInfo aven_general_info_v1(size_t index);
// Transfer each non-null handle to exactly one Eidos host on the UI thread.
struct EidosUi* aven_general_create_v1(size_t index);

#ifdef __cplusplus
}
#endif
#endif  // AVEN_MODULES_H_
