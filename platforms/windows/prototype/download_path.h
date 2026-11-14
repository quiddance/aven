#ifndef AVEN_WINDOWS_PROTOTYPE_DOWNLOAD_PATH_H_
#define AVEN_WINDOWS_PROTOTYPE_DOWNLOAD_PATH_H_

#include <windows.h>
#include <objbase.h>
#include <sddl.h>

#include <array>
#include <filesystem>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace aven::windows {

inline std::wstring DownloadFileName(std::wstring_view suggested) {
  std::wstring name;
  for (wchar_t character : suggested.substr(0, 180)) {
    constexpr std::wstring_view kReserved = L"<>:\"/\\|?*";
    name += character < 32 || kReserved.find(character) != kReserved.npos
                ? L'_'
                : character;
  }
  if (!name.empty() && name.back() >= 0xD800 && name.back() <= 0xDBFF)
    name.pop_back();
  while (!name.empty() && (name.back() == L'.' || name.back() == L' '))
    name.pop_back();
  if (name.empty())
    return L"Download";

  auto stem = name.substr(0, name.find(L'.'));
  while (!stem.empty() && stem.back() == L' ')
    stem.pop_back();
  for (auto& character : stem) {
    if (character >= L'a' && character <= L'z')
      character -= L'a' - L'A';
  }
  const auto device_prefix = stem.substr(0, 3);
  constexpr std::wstring_view kDeviceSuffixes = L"123456789\u00b9\u00b2\u00b3";
  if (stem == L"CON" || stem == L"PRN" || stem == L"AUX" || stem == L"NUL" ||
      stem == L"CONIN$" || stem == L"CONOUT$" ||
      (stem.size() == 4 &&
       (device_prefix == L"COM" || device_prefix == L"LPT") &&
       kDeviceSuffixes.find(stem.back()) != kDeviceSuffixes.npos)) {
    name.insert(name.begin(), L'_');
  }
  return name;
}

inline bool IsDirectoryWithoutReparsePoint(const std::filesystem::path& path) {
  const DWORD attributes = GetFileAttributesW(path.c_str());
  return attributes != INVALID_FILE_ATTRIBUTES &&
         (attributes & FILE_ATTRIBUTE_DIRECTORY) &&
         !(attributes & FILE_ATTRIBUTE_REPARSE_POINT);
}

inline bool CreatePrivateDownloadDirectory(const std::filesystem::path& path) {
  HANDLE token = nullptr;
  if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token))
    return false;
  DWORD size = 0;
  GetTokenInformation(token, TokenUser, nullptr, 0, &size);
  std::vector<unsigned char> storage(size);
  const bool read = size && GetTokenInformation(token, TokenUser,
                                                storage.data(), size, &size);
  CloseHandle(token);
  if (!read)
    return false;
  const auto* user = reinterpret_cast<const TOKEN_USER*>(storage.data());
  PWSTR sid = nullptr;
  if (!ConvertSidToStringSidW(user->User.Sid, &sid))
    return false;
  const auto permissions = std::wstring(L"D:P(A;OICI;FA;;;") + sid + L")";
  LocalFree(sid);
  PSECURITY_DESCRIPTOR descriptor = nullptr;
  if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(
          permissions.c_str(), SDDL_REVISION_1, &descriptor, nullptr)) {
    return false;
  }
  SECURITY_ATTRIBUTES attributes{sizeof(SECURITY_ATTRIBUTES), descriptor,
                                 FALSE};
  const bool created = CreateDirectoryW(path.c_str(), &attributes);
  LocalFree(descriptor);
  return created;
}

inline std::optional<std::filesystem::path> NewDownloadPath(
    const std::filesystem::path& profile,
    std::wstring_view suggested) {
  if (!IsDirectoryWithoutReparsePoint(profile))
    return std::nullopt;
  const auto directory = profile / L"Downloads";
  if ((!CreateDirectoryW(directory.c_str(), nullptr) &&
       GetLastError() != ERROR_ALREADY_EXISTS) ||
      !IsDirectoryWithoutReparsePoint(directory)) {
    return std::nullopt;
  }
  GUID id;
  std::array<wchar_t, 39> uuid{};
  if (FAILED(CoCreateGuid(&id)) ||
      !StringFromGUID2(id, uuid.data(), static_cast<int>(uuid.size())))
    return std::nullopt;
  const auto transfer = directory / uuid.data();
  if (!CreatePrivateDownloadDirectory(transfer) ||
      !IsDirectoryWithoutReparsePoint(transfer)) {
    return std::nullopt;
  }
  const auto target = transfer / DownloadFileName(suggested);
  if (GetFileAttributesW(target.c_str()) != INVALID_FILE_ATTRIBUTES ||
      GetLastError() != ERROR_FILE_NOT_FOUND) {
    return std::nullopt;
  }
  return target;
}

}  // namespace aven::windows

#endif  // AVEN_WINDOWS_PROTOTYPE_DOWNLOAD_PATH_H_
