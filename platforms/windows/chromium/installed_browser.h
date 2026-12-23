#ifndef AVEN_WINDOWS_CHROMIUM_INSTALLED_BROWSER_H_
#define AVEN_WINDOWS_CHROMIUM_INSTALLED_BROWSER_H_

#include <windows.h>

#include <string>
#include <string_view>

#include "installed_browser_path.h"

namespace aven {

// Also used during chrome_elf startup, before base::CommandLine is initialized.
inline constexpr wchar_t kInstalledAppId[] = L"Quiddance.Aven";
inline constexpr wchar_t kInstalledDataFolder[] = L"Aven";

inline bool IsInstalledAvenExecutable() {
  std::wstring path(32768, L'\0');
  const DWORD length = ::GetModuleFileNameW(nullptr, path.data(),
                                            static_cast<DWORD>(path.size()));
  return length && length < path.size() &&
         IsInstalledAvenPath(std::wstring_view(path).substr(0, length));
}

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_INSTALLED_BROWSER_H_
