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

struct ImportBrowser {
  const wchar_t* name;
  const wchar_t* directory;
};
inline constexpr ImportBrowser kImportBrowsers[] = {
    {L"Microsoft Edge", L"Microsoft\\Edge\\User Data"},
    {L"Google Chrome", L"Google\\Chrome\\User Data"},
    {L"Brave", L"BraveSoftware\\Brave-Browser\\User Data"},
    {L"Vivaldi", L"Vivaldi\\User Data"},
};

inline bool LocalBookmarkPath(const std::wstring& path) {
  if (path.size() < 4 || path[1] != L':' || path[2] != L'\\' ||
      path.find(L':', 2) != std::wstring::npos)
    return false;
  const auto drive = GetDriveTypeW(path.substr(0, 3).c_str());
  if (drive != DRIVE_FIXED && drive != DRIVE_REMOVABLE)
    return false;
  for (size_t offset = 3;;) {
    const auto end = path.find(L'\\', offset);
    const auto attributes = GetFileAttributesW(path.substr(0, end).c_str());
    if (attributes == INVALID_FILE_ATTRIBUTES ||
        (attributes & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_OFFLINE)))
      return false;
    if (end == std::wstring::npos)
      return !(attributes & FILE_ATTRIBUTE_DIRECTORY);
    offset = end + 1;
  }
}

// Enumerate only the browser the user selected. Opening the chooser does
// not read any profile contents. No browsing data is copied on disk.
inline std::vector<BookmarkSource> BrowserBookmarkFiles(
    const ImportBrowser& browser) {
  std::vector<BookmarkSource> choices;
  std::array<wchar_t, MAX_PATH> local{};
  const auto length = GetEnvironmentVariableW(L"LOCALAPPDATA", local.data(),
                                              static_cast<DWORD>(local.size()));
  if (!length || length >= local.size())
    return {};
  const std::wstring base =
      std::wstring(local.data()) + L"\\" + browser.directory + L"\\";
  WIN32_FIND_DATAW file{};
  HANDLE listing = FindFirstFileW((base + L"*").c_str(), &file);
  if (listing == INVALID_HANDLE_VALUE)
    return {};
  do {
    const std::wstring name(file.cFileName);
    if (!(file.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) ||
        (file.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) ||
        (name != L"Default" &&
         !(name.starts_with(L"Profile ") && name.size() > 8 &&
           name.find_first_not_of(L"0123456789", 8) == std::wstring::npos)))
      continue;
    const auto path = base + name + L"\\Bookmarks";
    if (LocalBookmarkPath(path))
      choices.push_back({name, path, AVEN_BOOKMARK_CHROMIUM});
  } while (FindNextFileW(listing, &file));
  FindClose(listing);
  return choices;
}

inline HRESULT PickBookmarkFile(HWND owner, BookmarkSource& out) {
  winrt::com_ptr<IFileOpenDialog> dialog;
  HRESULT result =
      CoCreateInstance(__uuidof(FileOpenDialog), nullptr, CLSCTX_INPROC_SERVER,
                       __uuidof(IFileOpenDialog), dialog.put_void());
  if (FAILED(result))
    return result;
  const COMDLG_FILTERSPEC filters[] = {
      {L"Bookmark files", L"*.html;*.htm;*.md;*.markdown;*.json"},
      {L"All files", L"*.*"}};
  dialog->SetTitle(L"Choose a bookmark export");
  dialog->SetFileTypes(2, filters);
  result = dialog->SetOptions(FOS_FORCEFILESYSTEM | FOS_FILEMUSTEXIST |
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
  std::wstring selected(path);
  CoTaskMemFree(path);
  const auto name = selected.substr(selected.find_last_of(L'\\') + 1);
  const auto dot = name.find_last_of(L'.');
  const auto ext = dot == std::wstring::npos ? L"" : name.c_str() + dot;
  auto format = AVEN_BOOKMARK_HTML;
  if (!_wcsicmp(ext, L".md") || !_wcsicmp(ext, L".markdown"))
    format = AVEN_BOOKMARK_MARKDOWN;
  else if (!_wcsicmp(ext, L".json") || !_wcsicmp(name.c_str(), L"Bookmarks"))
    format = AVEN_BOOKMARK_CHROMIUM;
  else if (_wcsicmp(ext, L".html") && _wcsicmp(ext, L".htm"))
    return E_INVALIDARG;
  out = {name, selected, format};
  return S_OK;
}

struct BookmarkRead {
  std::shared_ptr<void> draft;
  std::wstring error;
};

inline BookmarkRead ReadBookmarks(const BookmarkSource& source,
                                  BookmarkImportCallbacks callbacks) {
  constexpr int32_t maximum = 16 * 1024 * 1024;
  constexpr auto unreadable =
      L"Choose a readable local file. If the browser is writing bookmarks, "
      L"close it and try again.";
  if (!LocalBookmarkPath(source.path))
    return {{}, unreadable};
  winrt::handle file(CreateFileW(
      source.path.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_DELETE,
      nullptr, OPEN_EXISTING,
      FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_SEQUENTIAL_SCAN, nullptr));
  BY_HANDLE_FILE_INFORMATION info{};
  if (!file || GetFileType(file.get()) != FILE_TYPE_DISK ||
      !GetFileInformationByHandle(file.get(), &info) ||
      (info.dwFileAttributes &
       (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DIRECTORY)))
    return {{}, unreadable};
  if (info.nFileSizeHigh || info.nFileSizeLow > maximum)
    return {{}, L"Choose a bookmark file of 16 MB or less."};
  std::vector<uint8_t> bytes(info.nFileSizeLow);
  DWORD read = 0;
  if (!ReadFile(file.get(), bytes.data(), info.nFileSizeLow, &read, nullptr) ||
      read != info.nFileSizeLow)
    return {{}, unreadable};
  auto* value =
      callbacks.parse(source.format, bytes.data(), static_cast<int32_t>(read));
  if (!value)
    return {{},
            L"No readable bookmarks found. Check the format or try a smaller "
            L"export."};
  return {std::shared_ptr<void>(value, callbacks.close), {}};
}

}  // namespace aven::winui
#endif
