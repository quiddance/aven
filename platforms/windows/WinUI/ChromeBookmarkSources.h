#ifndef AVEN_WINDOWS_WINUI_CHROME_BOOKMARK_SOURCES_H_
#define AVEN_WINDOWS_WINUI_CHROME_BOOKMARK_SOURCES_H_

#include "BookmarkSources.h"
#include <atomic>

namespace aven::winui {

// The draft owns parsed data. Reopen only the accepted files before saving.
// A source change requires a new review, never a silent replacement.
struct ReviewedChromeFile {
  std::wstring path;
  BY_HANDLE_FILE_INFORMATION info{};

  bool Current() const {
    BY_HANDLE_FILE_INFORMATION now{};
    auto file = OpenLocalImport(path, now);
    return file && now.dwVolumeSerialNumber == info.dwVolumeSerialNumber &&
           now.nFileIndexHigh == info.nFileIndexHigh &&
           now.nFileIndexLow == info.nFileIndexLow &&
           now.nFileSizeHigh == info.nFileSizeHigh &&
           now.nFileSizeLow == info.nFileSizeLow &&
           CompareFileTime(&now.ftLastWriteTime, &info.ftLastWriteTime) == 0;
  }
};

// Discovery examines names only. An unavailable entry is still evidence,
// so an offline, linked or inaccessible sibling gets a visible explanation.
inline bool ImportFilePresent(const std::wstring& path) {
  if (GetFileAttributesW(path.c_str()) != INVALID_FILE_ATTRIBUTES)
    return true;
  const auto error = GetLastError();
  return error != ERROR_FILE_NOT_FOUND && error != ERROR_PATH_NOT_FOUND;
}

struct ChromeFileInput {
  ReviewedChromeFile file;
  std::vector<uint8_t> bytes;
  int32_t count = 0;
  bool oversized = false;

  void Read(const std::wstring& path) {
    file.path = path;
    bytes = ReadLocalImport(path, 16 * 1024 * 1024, oversized, &file.info);
    count = bytes.empty() ? -1 : static_cast<int32_t>(bytes.size());
  }
};

// Keep the existing Settings and setup callback layouts. As with Dia pin
// review, resolve the optional reader only from the loaded desktop Core.
inline BookmarkRead ReadChromeBookmarks(
    const std::wstring& directory,
    int32_t stores,
    BookmarkImportCallbacks callbacks,
    std::vector<ReviewedChromeFile>& reviewed,
    const std::shared_ptr<std::atomic_bool>& cancelled,
    bool generic_local) {
  const auto core = GetModuleHandleW(L"AvenCoreDesktopBridge.dll");
  using Reader = decltype(&aven_core_chrome_bookmarks);
  const auto parse = core ? reinterpret_cast<Reader>(GetProcAddress(
                                core, "aven_core_chrome_bookmarks"))
                          : nullptr;
  if (!callbacks.close || ((!parse || generic_local) && !callbacks.parse))
    return {{},
            L"This build cannot combine Chrome bookmarks. Import a "
            L"bookmark HTML export instead.",
            true};
  ChromeFileInput local, account;
  if (stores & AVEN_CHROME_LOCAL)
    local.Read(directory + L"\\Bookmarks");
  if (cancelled->load())
    return {};
  int32_t readable = 0;
  void* handle = nullptr;
  if (generic_local || !parse) {
    // A manually selected local-only folder may belong to another Chromium
    // browser. Preserve its existing parser and support older desktop Core.
    if (local.count > 0)
      handle = callbacks.parse(AVEN_BOOKMARK_CHROMIUM, local.bytes.data(),
                               local.count);
    if (handle)
      readable = AVEN_CHROME_LOCAL;
  } else {
    if (stores & AVEN_CHROME_ACCOUNT)
      account.Read(directory + L"\\AccountBookmarks");
    if (cancelled->load())
      return {};
    handle = parse(local.count > 0 ? local.bytes.data() : nullptr, local.count,
                   account.count > 0 ? account.bytes.data() : nullptr,
                   account.count, &readable);
  }
  BookmarkRead result;
  if (handle)
    result.draft.reset(handle, callbacks.close);
  const auto describe = [&](int32_t bit, const ChromeFileInput& input,
                            const wchar_t* label) {
    if (!(stores & bit))
      return;
    if (!result.message.empty())
      result.message += L" · ";
    result.message += label;
    if (readable & bit)
      reviewed.push_back(input.file);
    else if (input.oversized)
      result.message += L" exceed 16 MiB";
    else
      result.message += L" unavailable";
  };
  describe(AVEN_CHROME_LOCAL, local, L"Local bookmarks");
  describe(AVEN_CHROME_ACCOUNT, account, L"Account bookmarks");
  result.omissions = readable != stores;
  if (result.omissions)
    result.message += L". Try a bookmark HTML export using Bookmark file.";
  return result;
}

}  // namespace aven::winui
#endif
