#ifndef AVEN_LINUX_SPACE_ICON_PATHS_H_
#define AVEN_LINUX_SPACE_ICON_PATHS_H_

#include <algorithm>
#include <array>
#include <string_view>
#if __has_include("aven_desktop/space_icons.h")
#include "aven_desktop/space_icons.h"
#else
#include "../desktop/icons/space_icons.h"
#endif

namespace aven::linux_ui {

// Saved identifiers remain stable; artwork lives in the shared icon catalog.
using SpaceIconPreset = icons::SpaceIcon;
using icons::kSpaceIcons;

inline const SpaceIconPreset* FindSpaceIcon(std::string_view symbol) {
  const auto icon =
      std::ranges::find(kSpaceIcons, symbol, &SpaceIconPreset::symbol);
  return icon == kSpaceIcons.end() ? nullptr : &*icon;
}

}  // namespace aven::linux_ui

#endif  // AVEN_LINUX_SPACE_ICON_PATHS_H_
