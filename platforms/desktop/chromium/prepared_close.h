#ifndef AVEN_DESKTOP_PREPARED_CLOSE_H_
#define AVEN_DESKTOP_PREPARED_CLOSE_H_

#include <cstdint>

namespace aven {

// Issuer is an identity value only; no receiver dereferences it. A parent-close
// serial and an application-close serial therefore cannot consume each other.
struct PreparedCloseKey {
  uintptr_t issuer = 0;
  uint64_t serial = 0;
  bool operator==(const PreparedCloseKey&) const = default;
  explicit operator bool() const { return issuer && serial; }
};

}  // namespace aven

#endif  // AVEN_DESKTOP_PREPARED_CLOSE_H_
