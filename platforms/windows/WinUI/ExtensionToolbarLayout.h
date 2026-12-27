#ifndef AVEN_WINDOWS_WINUI_EXTENSION_TOOLBAR_LAYOUT_H_
#define AVEN_WINDOWS_WINUI_EXTENSION_TOOLBAR_LAYOUT_H_

#include <cstddef>

namespace aven::winui {

struct ExtensionToolbarLayout {
  // Keep a full launcher slot even while it is transparent. A partial pin
  // stays in the flyout rather than becoming a clipped hit target.
  static constexpr std::size_t PinCapacity(double width, double slot) {
    std::size_t count = 0;
    while (count < 3 && slot > 0 && width >= (count + 2) * slot)
      ++count;
    return count;
  }

  static constexpr bool ShowLauncher(bool has_visible_pin,
                                     bool hovered,
                                     bool focused,
                                     bool owns_popup) {
    return !has_visible_pin || hovered || focused || owns_popup;
  }
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_EXTENSION_TOOLBAR_LAYOUT_H_
