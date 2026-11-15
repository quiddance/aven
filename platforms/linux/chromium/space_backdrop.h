#ifndef AVEN_DESKTOP_LINUX_SPACE_BACKDROP_H_
#define AVEN_DESKTOP_LINUX_SPACE_BACKDROP_H_

#include <cmath>
#include <optional>

#include "aven_desktop/appearance.h"
#include "cc/paint/paint_flags.h"
#include "cc/paint/paint_shader.h"
#include "third_party/skia/include/core/SkColor.h"
#include "ui/gfx/canvas.h"
#include "ui/gfx/geometry/rect.h"

namespace aven {

inline SkColor4f BackdropColor(desktop::appearance::RGB rgb, double alpha) {
  return {static_cast<float>(rgb.red), static_cast<float>(rgb.green),
          static_cast<float>(rgb.blue), static_cast<float>(alpha)};
}

inline SkColor SpaceSidebarWash(bool dark) {
  const auto alpha =
      std::lround(255 * desktop::appearance::kSidebarBackgroundOpacity);
  return SkColorSetA(dark ? SK_ColorBLACK : SK_ColorWHITE, alpha);
}

inline void PaintSpaceBackdrop(
    gfx::Canvas* canvas,
    const gfx::Rect& bounds,
    SkColor base,
    std::optional<SkColor> tint,
    const std::optional<desktop::appearance::BackdropGradientColors>& gradient,
    desktop::appearance::BackdropAlphas alphas,
    SkAlpha base_alpha = SK_AlphaOPAQUE) {
  if (bounds.IsEmpty())
    return;
  canvas->FillRect(bounds, SkColorSetA(base, base_alpha));
  if (!gradient) {
    if (tint) {
      canvas->FillRect(
          bounds, SkColorSetA(*tint, std::lround(255 * alphas.solid_tint)));
    }
    return;
  }

  using namespace desktop::appearance;
  const float x = bounds.x();
  const float y = bounds.y();
  const float height = bounds.height();
  const SkPoint diagonal[] = {
      {x, y + height * static_cast<float>(kSpaceGradientStartY)},
      {static_cast<float>(bounds.right()),
       y + height * static_cast<float>(kSpaceGradientEndY)}};
  const SkColor4f pair[] = {BackdropColor(gradient->pair[0], alphas.gradient),
                            BackdropColor(gradient->pair[1], alphas.gradient)};
  cc::PaintFlags paint;
  paint.setShader(cc::PaintShader::MakeLinearGradient(diagonal, pair, nullptr,
                                                      2, SkTileMode::kClamp));
  canvas->DrawRect(bounds, paint);

  if (gradient->bottom) {
    const SkPoint vertical[] = {
        {x, static_cast<float>(bounds.bottom())},
        {x, y + height * static_cast<float>(kSpaceGradientBottomFadeEndY)}};
    const SkColor4f fade[] = {BackdropColor(*gradient->bottom, alphas.gradient),
                              BackdropColor(*gradient->bottom, 0)};
    paint.setShader(cc::PaintShader::MakeLinearGradient(vertical, fade, nullptr,
                                                        2, SkTileMode::kClamp));
    canvas->DrawRect(bounds, paint);
  }
}

}  // namespace aven

#endif  // AVEN_DESKTOP_LINUX_SPACE_BACKDROP_H_
