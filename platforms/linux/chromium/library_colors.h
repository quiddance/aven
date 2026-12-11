#ifndef AVEN_LINUX_LIBRARY_COLORS_H_
#define AVEN_LINUX_LIBRARY_COLORS_H_

#include "chrome/browser/ui/color/chrome_color_id.h"
#include "ui/color/color_id.h"

namespace aven {

enum LibraryColorId : ui::ColorId {
  kColorLibrarySurface = kChromeColorsEnd + 1,
  kColorLibraryCard,
  kColorLibraryText,
  kColorLibrarySecondary,
  kColorLibraryButton,
  kColorLibraryControl,
  kColorLibrarySelection,
  kColorLibraryField,
  kColorLibraryTile,
  kColorLibraryClipboard,
  kColorLibraryHover,
  kColorLibraryFocus,
  kColorLibraryTextSelection,
  kColorLibrarySelectedText,
};

}  // namespace aven

#endif  // AVEN_LINUX_LIBRARY_COLORS_H_
