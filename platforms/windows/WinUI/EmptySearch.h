#ifndef AVEN_WINDOWS_WINUI_EMPTY_SEARCH_H_
#define AVEN_WINDOWS_WINUI_EMPTY_SEARCH_H_

#include <algorithm>
#include <string_view>

#include "../../desktop/prototype/appearance.h"

namespace aven::winui {

// The resting button and the live editor share the same page coordinates.
// Below the readable width, only the editor moves to the normal window panel.
struct EmptySearchLayout {
  static constexpr double kHeight = 52;
  static constexpr double kMargin = 16;

  static EmptySearchLayout Page(double width,
                                double height,
                                double left,
                                double right,
                                double top) {
    const double page = std::max(0.0, width - left - right);
    const double field = std::clamp(page - 2 * kMargin, 0.0, 520.0);
    return {left + (page - field) / 2,
            top + std::max(0.0, (height - top) * 0.43 - kHeight / 2), field};
  }

  double x = 0;
  double y = 0;
  double width = 0;

  bool anchored() const { return width >= 320; }

  const wchar_t* label() const {
    return width >= 240   ? L"Search or enter a URL"
           : width >= 120 ? L"Search"
                          : L"";
  }

  double ResultsHeight(double height, size_t count) const {
    namespace style = desktop::appearance;
    const double top = anchored() ? y : style::CommandBarTopInset(height);
    const double input = anchored() ? kHeight : style::kCommandBarInputHeight;
    return std::max(0.0, std::min(style::CommandBarResultsHeight(height, count),
                                  height - top - input - kMargin - 2));
  }
};

// Match Unicode whitespace independently of the process's C locale.
inline bool EmptySearchBlank(std::wstring_view text) {
  return text.find_first_not_of(
             L" \t\r\n\v\f\u0085\u00a0\u1680\u2000\u2001\u2002\u2003\u2004"
             L"\u2005\u2006\u2007\u2008\u2009\u200a\u2028\u2029\u202f\u205f"
             L"\u3000") == std::wstring_view::npos;
}

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_EMPTY_SEARCH_H_
