#ifndef AVEN_WINDOWS_PROTOTYPE_DOWNLOAD_FILE_H_
#define AVEN_WINDOWS_PROTOTYPE_DOWNLOAD_FILE_H_

#include <windows.h>

#include <array>
#include <bit>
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
                                                 bool directory,
                                                 bool allow_network = false) {
  InspectedDownloadPath result;
  path.make_preferred();
  auto root = path.root_path();
  auto relative = path.relative_path();
  const auto& drive = root.native();
  const bool network = allow_network && path.is_absolute() &&
                       drive.starts_with(L"\\\\") && drive.size() > 3 &&
                       drive[2] != L'?' && drive[2] != L'.';
  if (network) {
    if (relative.empty()) {
      result.state = DownloadFileState::kUnsafe;
      return result;
    }
    root /= *relative.begin();
    relative = path.lexically_relative(root);
  } else if (!path.is_absolute() || drive.size() != 3 || drive[1] != L':' ||
             GetDriveTypeW(drive.c_str()) != DRIVE_FIXED) {
    result.state = DownloadFileState::kUnsafe;
    return result;
  }
  const auto checked_components =
      network ? std::filesystem::path(path.native().substr(2)) : relative;
  for (const auto& component : checked_components) {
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
    const auto native = network ? L"\\\\?\\UNC\\" + partial.native().substr(2)
                                : L"\\\\?\\" + partial.native();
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
  const std::wstring_view extended = network ? L"\\\\?\\UNC\\" : L"\\\\?\\";
  if (!canonical.starts_with(extended)) {
    result.state = DownloadFileState::kUnsafe;
    return result;
  }
  canonical = (network ? L"\\\\" : L"") + canonical.substr(extended.size());
  if (CompareStringOrdinal(canonical.c_str(), -1, path.c_str(), -1, TRUE) !=
      CSTR_EQUAL) {
    result.state = DownloadFileState::kUnsafe;
    return result;
  }
  result.canonical_path = canonical;
  if (directory) {
    result.state = DownloadFileState::kPresent;
    return result;
  }

  FILE_ID_INFO id{};
  FILE_BASIC_INFO basic{};
  FILE_STANDARD_INFO standard{};
  if (!GetFileInformationByHandleEx(file, FileBasicInfo, &basic,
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
  std::string identity;
  if (GetFileInformationByHandleEx(file, FileIdInfo, &id, sizeof(id))) {
    identity = "windows:" + std::to_string(id.VolumeSerialNumber) + ":" +
               std::to_string(basic.CreationTime.QuadPart) + ":";
    constexpr std::string_view hex = "0123456789abcdef";
    for (const auto digit : id.FileId.Identifier) {
      identity += hex[digit >> 4];
      identity += hex[digit & 0xF];
    }
  } else {
    const auto error = GetLastError();
    BY_HANDLE_FILE_INFORMATION legacy{};
    // Some network providers expose only the original 64-bit file ID API.
    if (!network ||
        (error != ERROR_INVALID_PARAMETER && error != ERROR_NOT_SUPPORTED &&
         error != ERROR_INVALID_FUNCTION) ||
        !GetFileInformationByHandle(file, &legacy) ||
        (!legacy.nFileIndexHigh && !legacy.nFileIndexLow) ||
        !basic.CreationTime.QuadPart)
      return result;
    identity = "windows-remote:" + std::to_string(legacy.dwVolumeSerialNumber) +
               ":" + std::to_string(basic.CreationTime.QuadPart) + ":" +
               std::to_string(legacy.nFileIndexHigh) + ":" +
               std::to_string(legacy.nFileIndexLow);
  }
  if (network) {
    const auto authority = root.u8string();
    identity += ":" + std::string(authority.begin(), authority.end());
  }
  result.state = DownloadFileState::kPresent;
  result.identity = std::move(identity);
  return result;
}

// File IDs only locate candidates. Never expose the handle returned by
// OpenFileById to a consumer or follow a move outside this directory.
inline InspectedDownloadPath FindRenamedDownload(
    const std::filesystem::path& previous,
    std::string_view identity) {
  // Missing means we ruled out a supported rename. An inconclusive lookup
  // (including a sharing violation) must leave the stored row retryable.
  const auto missing = [] {
    InspectedDownloadPath result;
    result.state = DownloadFileState::kMissing;
    return result;
  };
  if (!identity.starts_with("windows:") || previous.extension().empty())
    return missing();
  auto parent = InspectDownloadPath(previous.parent_path(), true);
  if (parent.state == DownloadFileState::kMissing)
    return missing();
  if (parent.state != DownloadFileState::kPresent)
    return {};
  const auto directory = parent.handles.back().get();
  FILE_ID_INFO volume{};
  if (!GetFileInformationByHandleEx(directory, FileIdInfo, &volume,
                                    sizeof(volume)) ||
      !identity.starts_with(
          "windows:" + std::to_string(volume.VolumeSerialNumber) + ":"))
    return {};
  const auto hex_id = identity.substr(identity.rfind(':') + 1);
  std::array<BYTE, sizeof(FILE_ID_128)> bytes{};
  constexpr std::string_view hex = "0123456789abcdef";
  if (hex_id.size() != bytes.size() * 2)
    return {};
  for (size_t index = 0; index < bytes.size(); ++index) {
    const auto high = hex.find(hex_id[2 * index]);
    const auto low = hex.find(hex_id[2 * index + 1]);
    if (high == hex.npos || low == hex.npos)
      return {};
    bytes[index] = static_cast<BYTE>((high << 4) | low);
  }

  FILE_ID_DESCRIPTOR descriptor{};
  descriptor.dwSize = sizeof(descriptor);
  descriptor.Type = ExtendedFileIdType;
  descriptor.ExtendedFileId = std::bit_cast<FILE_ID_128>(bytes);
  const auto locate = [&] {
    return OpenFileById(directory, &descriptor, FILE_READ_ATTRIBUTES,
                        FILE_SHARE_READ, nullptr, FILE_FLAG_OPEN_REPARSE_POINT);
  };
  auto raw = locate();
  if (raw == INVALID_HANDLE_VALUE) {
    auto error = GetLastError();
    // Only fall back for unsupported ID formats. Never turn a refusal
    // into a definitive miss by trying a different ID.
    const auto words = std::bit_cast<std::array<LONGLONG, 2>>(bytes);
    if ((error == ERROR_INVALID_PARAMETER || error == ERROR_NOT_SUPPORTED ||
         error == ERROR_INVALID_FUNCTION) &&
        words[1] == 0 && words[0] != 0) {
      descriptor.Type = FileIdType;
      descriptor.FileId.QuadPart = words[0];
      raw = locate();
      if (raw == INVALID_HANDLE_VALUE)
        error = GetLastError();
    }
    if (raw == INVALID_HANDLE_VALUE)
      return error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND
                 ? missing()
                 : InspectedDownloadPath{};
  }
  const DownloadFileHandle held(raw);
  std::wstring candidate(32768, L'\0');
  const auto length = GetFinalPathNameByHandleW(
      raw, candidate.data(), static_cast<DWORD>(candidate.size()),
      VOLUME_NAME_DOS);
  if (!length || length >= candidate.size() ||
      !candidate.starts_with(L"\\\\?\\"))
    return {};
  const std::filesystem::path path(candidate.substr(4, length - 4));
  if (path.parent_path() != parent.canonical_path ||
      path.extension() != previous.extension())
    return missing();
  // A file reappearing after the initial miss needs a fresh observation.
  if (path == previous)
    return {};
  auto checked = InspectDownloadPath(path, false);
  if (checked.state != DownloadFileState::kPresent ||
      checked.canonical_path != path)
    return {};
  if (checked.identity != identity)
    return missing();
  return checked;
}

}  // namespace aven::windows

#endif  // AVEN_WINDOWS_PROTOTYPE_DOWNLOAD_FILE_H_
