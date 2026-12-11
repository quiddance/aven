#ifndef AVEN_DESKTOP_WORKSPACE_CREATE_H_
#define AVEN_DESKTOP_WORKSPACE_CREATE_H_

#include <cstdint>

namespace aven {

enum class PinnedCreateKind : uint32_t {
  kNewTab = 0,
  kFolder = 1,
  kSpace = 2,
  kProfile = 4,
  kProfileIcon = 8,  // Query capability only.
};

}  // namespace aven

#endif
