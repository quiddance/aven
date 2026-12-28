#ifndef AVEN_DESKTOP_SITE_TINT_H_
#define AVEN_DESKTOP_SITE_TINT_H_

#include <charconv>
#include <cstdint>
#include <memory>
#include <string_view>

namespace aven {

// SiteTint.directive in AvenCore puts the strength and RGB hue in the
// leading comment. Ignore malformed input and leave author CSS alone.
inline uint32_t TakeSiteTint(std::string_view& css) {
  constexpr std::string_view prefix = "/*aven-tint:";
  constexpr size_t end = prefix.size() + 8;
  if (!css.starts_with(prefix) || css.size() < end + 2 ||
      css.substr(end, 2) != "*/")
    return 0;
  const auto digits = css.substr(prefix.size(), 8);
  const auto* last = std::to_address(digits.end());
  uint32_t value = 0;
  const auto result = std::from_chars(digits.data(), last, value, 16);
  if (result.ec != std::errc{} || result.ptr != last)
    return 0;
  css.remove_prefix(end + 2);
  return value;
}

}  // namespace aven

#endif  // AVEN_DESKTOP_SITE_TINT_H_
