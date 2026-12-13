#ifndef AVEN_WINDOWS_WINUI_GLANCE_ARCHIVE_CHOICES_H_
#define AVEN_WINDOWS_WINUI_GLANCE_ARCHIVE_CHOICES_H_

#include <cstddef>
#include <cstdint>
#include <iterator>

namespace aven::winui {
struct GlanceArchiveChoice {
  int32_t hours;
  const wchar_t* label;
};
inline constexpr GlanceArchiveChoice kGlanceArchiveChoices[] = {
    {0, L"Never"},     {1, L"1 hour"},   {6, L"6 hours"},  {12, L"12 hours"},
    {24, L"24 hours"}, {168, L"7 days"}, {720, L"30 days"}};
inline constexpr int32_t GlanceArchiveIndex(int32_t hours) {
  for (std::size_t i = 0; i < std::size(kGlanceArchiveChoices); ++i) {
    if (kGlanceArchiveChoices[i].hours == hours)
      return static_cast<int32_t>(i);
  }
  return -1;
}
}  // namespace aven::winui
#endif
