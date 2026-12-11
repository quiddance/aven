#ifndef AVEN_LINUX_PROTOTYPE_SPACE_ICON_H_
#define AVEN_LINUX_PROTOTYPE_SPACE_ICON_H_

#include "../space_icon_paths.h"
#include "../../desktop/icons/raster_icon.h"
#include "include/cef_image.h"
#include "include/views/cef_label_button.h"
#include "../../desktop/icons/icon_text.h"

namespace aven::linux_ui {

inline CefRefPtr<CefImage> SharedIconImage(std::string_view symbol,
                                           cef_color_t color,
                                           int size_dip) {
  const auto* path = icons::Find(symbol);
  if (!path)
    path = icons::Find("questionmark");
  auto image = CefImage::CreateImage();
  for (const int scale : {1, 2}) {
    const int size = size_dip * scale;
    const auto pixels =
        icons::Raster(*path, size, CefColorGetR(color), CefColorGetG(color),
                      CefColorGetB(color), CefColorGetA(color));
    if (!pixels.empty())
      image->AddBitmap(scale, size, size, CEF_COLOR_TYPE_RGBA_8888,
                       CEF_ALPHA_TYPE_POSTMULTIPLIED, pixels.data(),
                       pixels.size());
  }
  return image;
}

inline void SetSharedControlIcon(CefRefPtr<CefLabelButton> button,
                                 std::string_view symbol,
                                 cef_color_t color) {
  button->SetImage(CEF_BUTTON_STATE_NORMAL, SharedIconImage(symbol, color, 16));
  button->SetImage(
      CEF_BUTTON_STATE_DISABLED,
      SharedIconImage(symbol,
                      CefColorSetARGB(110, CefColorGetR(color),
                                      CefColorGetG(color), CefColorGetB(color)),
                      16));
}

inline void SetSharedControlText(CefRefPtr<CefLabelButton> button,
                                 const CefString& text,
                                 cef_color_t color) {
  const auto caption = text.ToString16();
  const auto control = icons::ForControlText(caption);
  if (control.icon.empty()) {
    button->SetText(text);
    button->SetImage(CEF_BUTTON_STATE_NORMAL, nullptr);
    button->SetImage(CEF_BUTTON_STATE_DISABLED, nullptr);
    return;
  }
  button->SetText("");
  button->SetAccessibleName(CefString(std::u16string(control.label)));
  SetSharedControlIcon(button, control.icon, color);
}

inline CefRefPtr<CefImage> SpaceIconImage(const SpaceIconPreset& icon,
                                          cef_color_t color,
                                          int size_dip) {
  return SharedIconImage(icon.symbol, color, size_dip);
}

}  // namespace aven::linux_ui
#endif
