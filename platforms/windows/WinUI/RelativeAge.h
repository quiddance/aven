#ifndef AVEN_WINDOWS_WINUI_RELATIVE_AGE_H_
#define AVEN_WINDOWS_WINUI_RELATIVE_AGE_H_

#include <chrono>
#include <cmath>
#include <cstdint>
#include <string>

namespace aven::winui {

inline std::wstring RelativeAge(double timestamp) {
  if (!(timestamp >= 0 && timestamp <= 253402300799.0))
    return {};
  const double now = std::chrono::duration<double>(
                         std::chrono::system_clock::now().time_since_epoch())
                         .count();
  const double delta = now - timestamp;
  const double seconds = std::abs(delta);
  if (seconds < 60)
    return L"Just now";
  const auto amount =
      static_cast<uint64_t>(seconds < 3600       ? seconds / 60
                            : seconds < 86400    ? seconds / 3600
                            : seconds < 2592000  ? seconds / 86400
                            : seconds < 31536000 ? seconds / 2592000
                                                 : seconds / 31536000);
  const wchar_t* unit = seconds < 3600       ? L"minute"
                        : seconds < 86400    ? L"hour"
                        : seconds < 2592000  ? L"day"
                        : seconds < 31536000 ? L"month"
                                             : L"year";
  auto value =
      std::to_wstring(amount) + L" " + unit + (amount == 1 ? L"" : L"s");
  return delta >= 0 ? value + L" ago" : L"In " + value;
}

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_RELATIVE_AGE_H_
