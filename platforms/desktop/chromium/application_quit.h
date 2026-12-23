#ifndef AVEN_DESKTOP_APPLICATION_QUIT_H_
#define AVEN_DESKTOP_APPLICATION_QUIT_H_

#include <compare>
#include <optional>
#include <string>
#include <vector>

#include "aven_desktop/prepared_close.h"
#include "base/functional/callback.h"

namespace aven {

// Only an explicit opt-out suppresses the warning. This matches the Core
// preference default when the native adapter cannot read the saved value.
inline bool ShouldWarnBeforeQuitting(std::optional<bool> enabled) {
  return enabled.value_or(true);
}

struct ApplicationQuitOwnerKey {
  uintptr_t identity = 0;
  uint64_t generation = 0;
  uint32_t kind = 0;
  auto operator<=>(const ApplicationQuitOwnerKey&) const = default;
};

// Plain records consumed only by the one DesktopParts request. Each callback
// stays with its existing regular/private/auxiliary page owner.
struct ApplicationQuitParticipant {
  ApplicationQuitOwnerKey key;
  // A preview can share its parent's native callback context.
  std::optional<ApplicationQuitOwnerKey> parent;
  uint32_t order = 0;
  base::RepeatingCallback<bool(PreparedCloseKey,
                               base::OnceCallback<void(bool)>)>
      prepare;
  base::RepeatingCallback<bool(PreparedCloseKey)> validate;
  base::RepeatingCallback<bool(PreparedCloseKey)> cancel;
  base::RepeatingCallback<bool(PreparedCloseKey,
                               base::OnceCallback<void(bool)>)>
      commit;
};

using ApplicationQuitConsent = base::OnceCallback<void(
    PreparedCloseKey,
    base::OnceCallback<void(bool, std::optional<bool>)>)>;

}  // namespace aven

#endif  // AVEN_DESKTOP_APPLICATION_QUIT_H_
