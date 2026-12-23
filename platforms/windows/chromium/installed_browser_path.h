#ifndef AVEN_WINDOWS_CHROMIUM_INSTALLED_BROWSER_PATH_H_
#define AVEN_WINDOWS_CHROMIUM_INSTALLED_BROWSER_PATH_H_

#include <string_view>

namespace aven {

// Used before Chromium base initializes and in units that disallow windows.h.
inline bool IsInstalledAvenPath(std::wstring_view path) {
  constexpr std::wstring_view expected = L"aven.exe";
  const auto name = path.substr(path.find_last_of(L"\\/") + 1);
  if (name.size() != expected.size())
    return false;
  for (size_t i = 0; i < expected.size(); ++i) {
    wchar_t c = name[i];
    if (c >= L'A' && c <= L'Z')
      c += L'a' - L'A';
    if (c != expected[i])
      return false;
  }
  return true;
}

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_INSTALLED_BROWSER_PATH_H_
