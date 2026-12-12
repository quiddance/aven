#ifndef AVEN_LINUX_SHARED_ICONS_H_
#define AVEN_LINUX_SHARED_ICONS_H_

#include "aven_vector_icons.h"
#include "icon_text.h"
#include "ui/base/models/image_model.h"
#include "ui/color/color_id.h"
#include "ui/views/controls/button/label_button.h"
#include "ui/views/accessibility/view_accessibility.h"

namespace aven {

inline void SetSharedButtonIcon(views::LabelButton* button,
                                std::u16string text,
                                std::string_view icon,
                                int size = 16) {
  button->SetText(text);
  button->SetImageModel(views::Button::STATE_NORMAL,
                        ui::ImageModel::FromVectorIcon(
                            icons::Vector(icon), ui::kColorSysOnSurface, size));
  button->SetImageModel(
      views::Button::STATE_DISABLED,
      ui::ImageModel::FromVectorIcon(icons::Vector(icon),
                                     ui::kColorSysStateDisabled, size));
}

inline void SetSharedButtonText(views::LabelButton* button,
                                std::u16string text) {
  const auto control = icons::ForControlText(text);
  if (control.icon.empty()) {
    button->SetText(text);
    button->SetImageModel(views::Button::STATE_NORMAL, std::nullopt);
    button->SetImageModel(views::Button::STATE_DISABLED, std::nullopt);
    return;
  }
  SetSharedButtonIcon(button, u"", control.icon);
  button->GetViewAccessibility().SetName(std::u16string(control.label));
}

}  // namespace aven
#endif
