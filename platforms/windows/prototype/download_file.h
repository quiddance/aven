#ifndef AVEN_WINDOWS_PROTOTYPE_DOWNLOAD_FILE_H_
#define AVEN_WINDOWS_PROTOTYPE_DOWNLOAD_FILE_H_

#include <windows.h>

#include <filesystem>
#include <iterator>
#include <memory>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace aven::windows {

enum class DownloadFileState { kPresent, kMissing, kUnsafe, kUnverified };

struct CloseFileHandle {
  void operator()(void* handle) const { CloseHandle(handle); }
};
using DownloadFileHandle = std::unique_ptr<void, CloseFileHandle>;

struct InspectedDownloadPath {
  DownloadFileState state = DownloadFileState::kUnverified;
  std::vector<DownloadFileHandle> handles;
  std::string identity;
  std::filesystem::path canonical_path;
};

inline InspectedDownloadPath InspectDownloadPath(std::filesystem::path path,
                                                 bool directory) {
  InspectedDownloadPath result;
  path.make_preferred();
  const auto root = path.root_path();
  const auto& drive = root.native();
  if (!path.is_absolute() || drive.size() != 3 || drive[1] != L':' ||
      GetDriveTypeW(drive.c_str()) != DRIVE_FIXED) {
    result.state = DownloadFileState::kUnsafe;
    return result;
  }
  const auto relative = path.relative_path();
  for (const auto& component : relative) {
    const auto& name = component.native();
    if (name.empty() || name.back() == L'.' || name.back() == L' ' ||
        name.find_first_of(L":<>\"/\\|?*") != name.npos) {
      result.state = DownloadFileState::kUnsafe;
      return result;
    }
    for (const wchar_t ch : name) {
      if (ch < 32) {
        result.state = DownloadFileState::kUnsafe;
        return result;
      }
    }
  }

  // Keep every checked ancestor open without delete sharing until the caller
  // has used the observation. Opening the leaf alone can traverse a junction.
  const auto open = [&](const std::filesystem::path& partial, bool folder) {
    const auto native = L"\\\\?\\" + partial.native();
    const auto raw = CreateFileW(
        native.c_str(),
        FILE_READ_ATTRIBUTES | (folder ? FILE_LIST_DIRECTORY : FILE_READ_DATA),
        FILE_SHARE_READ | (folder ? FILE_SHARE_WRITE : 0), nullptr,
        OPEN_EXISTING,
        FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
    if (raw == INVALID_HANDLE_VALUE) {
      const auto error = GetLastError();
      result.state =
          error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND
              ? DownloadFileState::kMissing
              : DownloadFileState::kUnverified;
      return false;
    }
    result.handles.emplace_back(raw);
    FILE_ATTRIBUTE_TAG_INFO attributes{};
    if (!GetFileInformationByHandleEx(raw, FileAttributeTagInfo, &attributes,
                                      sizeof(attributes))) {
      return false;
    }
    if ((attributes.FileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) ||
        ((attributes.FileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) !=
            folder ||
        GetFileType(raw) != FILE_TYPE_DISK) {
      result.state = DownloadFileState::kUnsafe;
      return false;
    }
    return true;
  };
  auto partial = root;
  if (!open(partial, true))
    return result;
  for (auto part = relative.begin(); part != relative.end(); ++part) {
    partial /= *part;
    if (!open(partial, directory || std::next(part) != relative.end()))
      return result;
  }
  if (!directory && relative.empty()) {
    result.state = DownloadFileState::kUnsafe;
    return result;
  }

  const auto file = result.handles.back().get();
  std::wstring canonical(32768, L'\0');
  const auto length = GetFinalPathNameByHandleW(
      file, canonical.data(), static_cast<DWORD>(canonical.size()),
      VOLUME_NAME_DOS);
  if (!length || length >= canonical.size())
    return result;
  canonical.resize(length);
  constexpr std::wstring_view extended = L"\\\\?\\";
  if (!canonical.starts_with(extended) ||
      CompareStringOrdinal(canonical.c_str() + extended.size(), -1,
                           path.c_str(), -1, TRUE) != CSTR_EQUAL) {
    result.state = DownloadFileState::kUnsafe;
    return result;
  }
  result.canonical_path = canonical.substr(extended.size());
  if (directory) {
    result.state = DownloadFileState::kPresent;
    return result;
  }

  FILE_ID_INFO id{};
  FILE_BASIC_INFO basic{};
  FILE_STANDARD_INFO standard{};
  if (!GetFileInformationByHandleEx(file, FileIdInfo, &id, sizeof(id)) ||
      !GetFileInformationByHandleEx(file, FileBasicInfo, &basic,
                                    sizeof(basic)) ||
      !GetFileInformationByHandleEx(file, FileStandardInfo, &standard,
                                    sizeof(standard))) {
    return result;
  }
  if (standard.NumberOfLinks != 1 || standard.DeletePending ||
      standard.Directory) {
    result.state = DownloadFileState::kUnsafe;
    return result;
  }
  auto identity = "windows:" + std::to_string(id.VolumeSerialNumber) + ":" +
                  std::to_string(basic.CreationTime.QuadPart) + ":";
  constexpr std::string_view hex = "0123456789abcdef";
  for (const auto digit : id.FileId.Identifier) {
    identity += hex[digit >> 4];
    identity += hex[digit & 0xF];
  }
  result.state = DownloadFileState::kPresent;
  result.identity = std::move(identity);
  return result;
}

}  // namespace aven::windows

#endif  // AVEN_WINDOWS_PROTOTYPE_DOWNLOAD_FILE_H_
