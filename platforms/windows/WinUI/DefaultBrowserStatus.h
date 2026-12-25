#ifndef AVEN_WINDOWS_WINUI_DEFAULT_BROWSER_STATUS_H_
#define AVEN_WINDOWS_WINUI_DEFAULT_BROWSER_STATUS_H_

#include <windows.h>
#include <shlwapi.h>

#include <optional>

#pragma comment(lib, "shlwapi.lib")

namespace aven::winui {

// Ask for the effective handler. AvenURL can also belong to a different
// installation, and opening Default Apps says nothing about the user's choice.
inline const wchar_t* DefaultBrowserStatus(bool* active = nullptr) {
  if (active)
    *active = false;
  constexpr auto unavailable =
      L"Could not check the default browser in Windows.";
  wchar_t executable[MAX_PATH];
  const auto length = GetModuleFileNameW(nullptr, executable, MAX_PATH);
  if (!length || length >= MAX_PATH)
    return unavailable;
  const auto handles = [&](const wchar_t* protocol) -> std::optional<bool> {
    wchar_t path[MAX_PATH];
    DWORD size = MAX_PATH;
    const auto result =
        AssocQueryStringW(ASSOCF_IS_PROTOCOL, ASSOCSTR_EXECUTABLE, protocol,
                          L"open", path, &size);
    if (result == HRESULT_FROM_WIN32(ERROR_NO_ASSOCIATION))
      return false;
    if (result != S_OK || !size || !path[0])
      return std::nullopt;
    return CompareStringOrdinal(path, -1, executable, -1, TRUE) == CSTR_EQUAL;
  };
  const auto http = handles(L"http");
  const auto https = handles(L"https");
  if (!http || !https)
    return unavailable;
  if (active)
    *active = *http && *https;
  if (*http && *https)
    return L"Aven is your default browser for HTTP and HTTPS links.";
  if (*http)
    return L"Aven opens HTTP links. Choose Aven for HTTPS in Windows Settings.";
  if (*https)
    return L"Aven opens HTTPS links. Choose Aven for HTTP in Windows Settings.";
  return L"Choose Aven for HTTP and HTTPS links in Windows Settings.";
}

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_DEFAULT_BROWSER_STATUS_H_
