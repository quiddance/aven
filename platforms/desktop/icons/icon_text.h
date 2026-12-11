#ifndef AVEN_SHARED_ICON_TEXT_H_
#define AVEN_SHARED_ICON_TEXT_H_

#include <array>
#include <string_view>

namespace aven::icons {

struct TextIcon {
  std::u16string_view text;
  std::string_view icon;
  std::u16string_view label;
};

// These are Aven's existing control captions, not user-authored tab titles.
inline TextIcon ForControlText(std::u16string_view text) {
  static constexpr TextIcon controls[] = {
      {u"←", "arrow.left", u"Back"},
      {u"→", "arrow.right", u"Forward"},
      {u"↻", "arrow.clockwise", u"Reload"},
      {u"×", "xmark", u"Close"},
      {u"−", "minus", u"Minimize"},
      {u"□", "rectangle.dashed", u"Maximize"},
      {u"❐", "rectangle.on.rectangle", u"Restore Window"},
      {u"▥", "sidebar.left", u"Toggle Sidebar"},
      {u"↓", "arrow.down.circle", u"Downloads"},
      {u"⋯", "ellipsis", u"More"},
      {u"+", "plus", u"Add"},
      {u"⌃", "chevron.up", u"Previous"},
      {u"⌄", "chevron.down", u"Next"},
      {u"›", "chevron.right", u"Expand"},
      {u"↶", "arrow.uturn.backward", u"Return"},
  };
  for (const auto& control : controls)
    if (control.text == text)
      return control;
  return {text, {}, text};
}

}  // namespace aven::icons
#endif
