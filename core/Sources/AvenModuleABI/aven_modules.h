#ifndef AVEN_MODULES_H_
#define AVEN_MODULES_H_

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Static descriptors use borrowed process-lifetime UTF-8. Only the host
// activates modules.
enum {
  AVEN_MODULE_OPEN_SHORTCUTS = 1,
  AVEN_MODULE_ACCOUNT_STATUS = 2,
  AVEN_MODULE_BILLING = 4,
};

typedef struct {
  const char* id;
  uint32_t capabilities;
  size_t dependency_count;
  size_t first_section;
  size_t section_count;
} AvenModuleInfo;

size_t aven_module_count_v1(void);
AvenModuleInfo aven_module_info_v1(size_t index);
const char* aven_module_dependency_v1(size_t index, size_t dependency);
// A null start result disables the module and its dependents for this update.
// Stop each successful handle once on the same thread after closing its
// surfaces.
struct AvenModuleInstance* aven_module_start_v1(size_t index);
// Send only to account-status observers, initially and when status changes.
enum {
  AVEN_ACCOUNT_UNVERIFIED = 1,
  AVEN_ACCOUNT_CONNECTED = 2,
  AVEN_ACCOUNT_NEEDS_SUBSCRIPTION = 3,
  AVEN_ACCOUNT_ENTITLED = 4,
  AVEN_ACCOUNT_CLOSED = 5,
};
void aven_module_account_v1(struct AvenModuleInstance* instance,
                            uint8_t status);
void aven_module_stop_v1(struct AvenModuleInstance* instance);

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
