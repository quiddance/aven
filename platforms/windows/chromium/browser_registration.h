#ifndef AVEN_WINDOWS_CHROMIUM_BROWSER_REGISTRATION_H_
#define AVEN_WINDOWS_CHROMIUM_BROWSER_REGISTRATION_H_

#include <string>
#include <vector>

#include "base/files/file_path.h"
#include "base/win/registry.h"
#include "installed_browser.h"

namespace aven {

// Per-user registration is distinct from choosing a default. This is also the
// install/update helper's contract; keep the existing user-data root explicit.
inline bool RegisterAvenBrowser(const base::FilePath& executable,
                                const base::FilePath& user_data) {
  if (kWindowsNightly)
    return false;
  if (!executable.IsAbsolute() || !user_data.IsAbsolute() ||
      executable.value().find(L'"') != std::wstring::npos ||
      user_data.value().find(L'"') != std::wstring::npos ||
      executable.DirName() == user_data ||
      executable.DirName().IsParent(user_data))
    return false;
  const std::wstring command = L"\"" + executable.value() +
                               L"\" --aven-desktop --aven-desktop-swift "
                               L"--aven-winui-island --user-data-dir=\"" +
                               user_data.value() + L"\" -- \"%1\"";
  const std::wstring icon =
      L"\"" + executable.DirName().Append(L"Aven.ico").value() + L"\",0";
  struct Entry {
    const wchar_t* key;
    const wchar_t* name;
    std::wstring value;
  };
  const std::vector<Entry> entries{
      {L"Software\\Classes\\AvenURL", L"", L"Aven web link"},
      {L"Software\\Classes\\AvenURL", L"URL Protocol", L""},
      {L"Software\\Classes\\AvenURL\\Application", L"ApplicationName", L"Aven"},
      {L"Software\\Classes\\AvenURL", L"AppUserModelID",
       IsInstalledAvenPath(executable.value()) ? kInstalledAppId : L""},
      {L"Software\\Classes\\AvenURL\\DefaultIcon", L"", icon},
      {L"Software\\Classes\\AvenURL\\shell\\open\\command", L"", command},
      {L"Software\\Aven\\BrowserCapabilities", L"ApplicationName", L"Aven"},
      {L"Software\\Aven\\BrowserCapabilities", L"ApplicationDescription",
       L"Browse with Aven Spaces and profiles."},
      {L"Software\\Aven\\BrowserCapabilities", L"ApplicationIcon", icon},
      {L"Software\\Aven\\BrowserCapabilities\\URLAssociations", L"http",
       L"AvenURL"},
      {L"Software\\Aven\\BrowserCapabilities\\URLAssociations", L"https",
       L"AvenURL"},
      {L"Software\\RegisteredApplications", L"Aven",
       L"Software\\Aven\\BrowserCapabilities"},
  };
  for (const auto& entry : entries) {
    base::win::RegKey key;
    if (key.Create(HKEY_CURRENT_USER, entry.key, KEY_SET_VALUE) !=
            ERROR_SUCCESS ||
        key.WriteValue(entry.name, entry.value.c_str()) != ERROR_SUCCESS)
      return false;
  }
  return true;
}

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_BROWSER_REGISTRATION_H_
