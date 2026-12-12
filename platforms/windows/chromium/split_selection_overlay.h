#ifndef AVEN_WINDOWS_CHROMIUM_SPLIT_SELECTION_OVERLAY_H_
#define AVEN_WINDOWS_CHROMIUM_SPLIT_SELECTION_OVERLAY_H_

#include <algorithm>

#include "aven_desktop/appearance.h"
#include "cc/paint/paint_flags.h"
#include "ui/color/color_id.h"
#include "ui/color/color_provider.h"
#include "ui/compositor/layer.h"
#include "ui/gfx/canvas.h"
#include "ui/gfx/geometry/rect_f.h"
#include "ui/views/accessibility/view_accessibility.h"
#include "ui/views/view.h"
#include "ui/base/metadata/metadata_header_macros.h"
#include "ui/native_theme/native_theme.h"

namespace aven {

// Selection paints above the live page; it never participates in layout.
class SplitSelectionOverlay final : public views::View {
  METADATA_HEADER(SplitSelectionOverlay, views::View)

 public:
  SplitSelectionOverlay();

  void SetSpaceAccent(std::optional<bool> dark,
                      std::optional<desktop::appearance::RGB> tint,
                      std::optional<double> hue,
                      double saturation);

 private:
  void OnThemeChanged() override;
  void OnPaint(gfx::Canvas* canvas) override;
  bool space_accent_ = false;
  std::optional<bool> dark_;
  std::optional<desktop::appearance::RGB> tint_;
  std::optional<double> hue_;
  double saturation_ = 0;
};

}  // namespace aven
#endif
