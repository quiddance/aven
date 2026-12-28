#ifndef AVEN_WINDOWS_WINUI_BOOKMARK_SOURCES_H_
#define AVEN_WINDOWS_WINUI_BOOKMARK_SOURCES_H_

#include <shobjidl.h>
#include <array>
#include <memory>
#include <string>
#include <vector>
#include <winrt/base.h>

#include "../chromium/settings_profiles_bridge.h"

namespace aven::winui {

struct BookmarkSource {
  std::wstring name;
  std::wstring path;
  AvenBookmarkSource format = AVEN_BOOKMARK_HTML;
};

inline bool LocalBookmarkPath(const std::wstring& path, bool folder = false) {
  if (path.size() < 4 || path[1] != L':' || path[2] != L'\\' ||
      path.find(L':', 2) != std::wstring::npos)
    return false;
  const auto drive = GetDriveTypeW(path.substr(0, 3).c_str());
  if (drive != DRIVE_FIXED && drive != DRIVE_REMOVABLE)
    return false;
  for (size_t offset = 3;;) {
    const auto end = path.find(L'\\', offset);
    const auto component = path.substr(offset, end - offset);
    if (component.empty() || component.back() == L'.' ||
        component.back() == L' ' || component.find(L'/') != std::wstring::npos)
      return false;
    const auto attributes = GetFileAttributesW(path.substr(0, end).c_str());
    if (attributes == INVALID_FILE_ATTRIBUTES ||
        (attributes & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_OFFLINE)))
      return false;
    if (end == std::wstring::npos)
      return static_cast<bool>(attributes & FILE_ATTRIBUTE_DIRECTORY) == folder;
    offset = end + 1;
  }
}

inline HRESULT PickImportPath(HWND owner,
                              std::wstring& selected,
                              bool folder,
                              bool organization,
                              bool dia = false) {
  winrt::com_ptr<IFileOpenDialog> dialog;
  HRESULT result =
      CoCreateInstance(__uuidof(FileOpenDialog), nullptr, CLSCTX_INPROC_SERVER,
                       __uuidof(IFileOpenDialog), dialog.put_void());
  if (FAILED(result))
    return result;
  const COMDLG_FILTERSPEC filters[] = {
      {dia            ? L"Dia Markdown export"
       : organization ? L"Arc or Zen export"
                      : L"Bookmark files",
       dia            ? L"*.md;*.markdown"
       : organization ? L"*.json;*.jsonlz4;*.md;*.markdown"
                      : L"*.html;*.htm;*.md;*.markdown;*.json"},
      {L"All files", L"*.*"}};
  dialog->SetTitle(folder         ? L"Choose a browser data or profile folder"
                   : dia          ? L"Choose a Dia Markdown export"
                   : organization ? L"Choose a browser organization export"
                                  : L"Choose a bookmark export");
  if (!folder)
    dialog->SetFileTypes(2, filters);
  result = dialog->SetOptions(FOS_FORCEFILESYSTEM |
                              (folder ? FOS_PICKFOLDERS : FOS_FILEMUSTEXIST) |
                              FOS_PATHMUSTEXIST | FOS_DONTADDTORECENT |
                              FOS_NOCHANGEDIR | FOS_NODEREFERENCELINKS);
  if (FAILED(result) || FAILED(result = dialog->Show(owner)))
    return result;
  winrt::com_ptr<IShellItem> file;
  if (FAILED(result = dialog->GetResult(file.put())))
    return result;
  wchar_t* path = nullptr;
  if (FAILED(result = file->GetDisplayName(SIGDN_FILESYSPATH, &path)))
    return result;
  selected.assign(path);
  CoTaskMemFree(path);
  return S_OK;
}

inline HRESULT PickBookmarkFile(HWND owner, BookmarkSource& out) {
  std::wstring selected;
  const HRESULT result = PickImportPath(owner, selected, false, false);
  if (FAILED(result))
    return result;
  const auto name = selected.substr(selected.find_last_of(L'\\') + 1);
  const auto dot = name.find_last_of(L'.');
  const auto ext = dot == std::wstring::npos ? L"" : name.c_str() + dot;
  auto format = AVEN_BOOKMARK_HTML;
  if (!_wcsicmp(ext, L".md") || !_wcsicmp(ext, L".markdown"))
    format = AVEN_BOOKMARK_MARKDOWN;
  else if (!_wcsicmp(ext, L".json") || !_wcsicmp(name.c_str(), L"Bookmarks") ||
           !_wcsicmp(name.c_str(), L"AccountBookmarks"))
    format = AVEN_BOOKMARK_CHROMIUM;
  else if (_wcsicmp(ext, L".html") && _wcsicmp(ext, L".htm"))
    return E_INVALIDARG;
  out = {name, selected, format};
  return S_OK;
}

struct BookmarkRead {
  std::shared_ptr<void> draft;
  std::wstring message;
  bool omissions = false;
};

inline winrt::handle OpenLocalImport(const std::wstring& path,
                                     BY_HANDLE_FILE_INFORMATION& info) {
  if (!LocalBookmarkPath(path))
    return {};
  winrt::handle file(CreateFileW(
      path.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_DELETE, nullptr,
      OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_SEQUENTIAL_SCAN,
      nullptr));
  if (!file || GetFileType(file.get()) != FILE_TYPE_DISK ||
      !GetFileInformationByHandle(file.get(), &info) ||
      (info.dwFileAttributes &
       (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DIRECTORY)))
    return {};
  // Validate the open handle too. A directory could have changed between
  // discovery and opening, even if the last component is an ordinary file.
  std::wstring resolved(path.size() + 5, L'\0');
  const auto length = GetFinalPathNameByHandleW(
      file.get(), resolved.data(), static_cast<DWORD>(resolved.size()),
      FILE_NAME_NORMALIZED | VOLUME_NAME_DOS);
  if (length != path.size() + 4 ||
      CompareStringOrdinal(resolved.c_str(), -1, (L"\\\\?\\" + path).c_str(),
                           -1, TRUE) != CSTR_EQUAL)
    return {};
  return file;
}

inline std::vector<uint8_t> ReadLocalImport(
    const std::wstring& path,
    DWORD maximum,
    bool& oversized,
    BY_HANDLE_FILE_INFORMATION* reviewed = nullptr) {
  BY_HANDLE_FILE_INFORMATION info{};
  auto file = OpenLocalImport(path, info);
  if (!file)
    return {};
  if (info.nFileSizeHigh || info.nFileSizeLow > maximum) {
    oversized = true;
    return {};
  }
  std::vector<uint8_t> bytes(info.nFileSizeLow);
  DWORD read = 0;
  if (!ReadFile(file.get(), bytes.data(), info.nFileSizeLow, &read, nullptr) ||
      read != info.nFileSizeLow)
    return {};
  if (reviewed)
    *reviewed = info;
  return bytes;
}

inline BookmarkRead ReadBookmarks(const BookmarkSource& source,
                                  BookmarkImportCallbacks callbacks) {
  bool oversized = false;
  auto bytes = ReadLocalImport(source.path, 16 * 1024 * 1024, oversized);
  if (bytes.empty())
    return {{},
            oversized ? L"Choose a bookmark file of 16 MiB or less."
                      : L"Choose a readable local file. Close the source "
                        L"browser and try again."};
  auto* value = callbacks.parse(source.format, bytes.data(),
                                static_cast<int32_t>(bytes.size()));
  if (!value)
    return {{},
            L"No readable bookmarks found. Check the format or try a smaller "
            L"export."};
  return {std::shared_ptr<void>(value, callbacks.close), {}};
}

}  // namespace aven::winui
#endif
