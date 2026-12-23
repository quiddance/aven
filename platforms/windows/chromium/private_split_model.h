#ifndef AVEN_WINDOWS_CHROMIUM_PRIVATE_SPLIT_MODEL_H_
#define AVEN_WINDOWS_CHROMIUM_PRIVATE_SPLIT_MODEL_H_

#include <cstdint>
#include <optional>
#include <string>
#include <vector>

#include "aven_desktop/split_resizing.h"
#include "base/uuid.h"

namespace aven {
struct PinnedPrivateSplit {
  base::Uuid id, anchor;
  SplitLayout layout;
  std::vector<base::Uuid> panes;
  SplitSizing sizing = {};
};
struct PrivateSplitRequest {
  static constexpr int32_t kCloseGroup = 15;
  static constexpr int32_t kDuplicatePane = 16;
  static constexpr int32_t kClosePane = 17;

  int32_t operation = 0;
  base::Uuid selected, target;
  std::string value;
  std::vector<base::Uuid> order;
  uint64_t revision = 0;
  std::optional<SplitSizing> sizing = std::nullopt;
  base::Uuid duplicate = {};
};
}  // namespace aven

#endif
