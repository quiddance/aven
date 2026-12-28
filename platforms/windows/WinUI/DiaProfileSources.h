#ifndef AVEN_WINDOWS_WINUI_DIA_PROFILE_SOURCES_H_
#define AVEN_WINDOWS_WINUI_DIA_PROFILE_SOURCES_H_

#include "BookmarkSources.h"

#include <algorithm>
#include <atomic>

namespace aven::winui {

// Drafts are opaque. Only the library that provided the add callback
// can project a draft into the optional review controls.
template <typename Reader>
Reader BrowserImportReader(const BookmarkImportCallbacks& callbacks,
                           const char* symbol) {
  const auto core = GetModuleHandleW(L"AvenCoreDesktopBridge.dll");
  if (!core || !callbacks.add ||
      callbacks.add != reinterpret_cast<decltype(callbacks.add)>(GetProcAddress(
                           core, "aven_core_browser_import_add")))
    return nullptr;
  return reinterpret_cast<Reader>(GetProcAddress(core, symbol));
}

// Optional exports keep setup and settings compatible with older Core DLLs.
struct DiaProfileReader {
  using Sources = decltype(&aven_core_browser_import_dia_sources);
  using Profiles = decltype(&aven_core_browser_import_dia_profiles);

  Sources sources = nullptr;
  Profiles profiles = nullptr;

  explicit DiaProfileReader(const BookmarkImportCallbacks& callbacks)
      : sources(BrowserImportReader<Sources>(
            callbacks,
            "aven_core_browser_import_dia_sources")),
        profiles(BrowserImportReader<Profiles>(
            callbacks,
            "aven_core_browser_import_dia_profiles")) {}

  explicit operator bool() const { return sources && profiles; }
};

// Read only directory names and an optional Local State label cache directly
// under the chosen data root. A selected profile never grants parent access.
inline bool ReadDiaProfiles(void* draft,
                            const std::wstring& root,
                            BookmarkImportCallbacks callbacks,
                            const std::shared_ptr<std::atomic_bool>& cancelled,
                            DiaProfileReader::Sources sources = nullptr) {
  if (!sources)
    sources = DiaProfileReader(callbacks).sources;
  if (!sources || !callbacks.candidate || cancelled->load() ||
      !LocalBookmarkPath(root, true))
    return false;
  for (size_t start = 3;;) {
    const auto end = root.find(L'\\', start);
    if (!callbacks.candidate(
            winrt::to_string(root.substr(start, end - start)).c_str(), 2))
      return false;
    if (end == std::wstring::npos)
      break;
    start = end + 1;
  }
  const auto name = winrt::to_string(root.substr(root.find_last_of(L'\\') + 1));
  if (callbacks.candidate(name.c_str(), 1)) {
    const auto* entry = name.c_str();
    return sources(draft, &entry, 1, nullptr, 0) == 1;
  }
  const auto nested = root + L"\\User Data";
  const auto& base = LocalBookmarkPath(nested, true) ? nested : root;
  WIN32_FIND_DATAW item{};
  const HANDLE listing = FindFirstFileW((base + L"\\*").c_str(), &item);
  if (listing == INVALID_HANDLE_VALUE)
    return false;
  struct CloseListing {
    HANDLE handle;
    ~CloseListing() { FindClose(handle); }
  } close{listing};
  size_t visited = 0;
  std::vector<std::string> names;
  do {
    if (cancelled->load() || ++visited > 4096)
      return false;
    if (!(item.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) ||
        (item.dwFileAttributes &
         (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_OFFLINE)))
      continue;
    const auto entry = winrt::to_string(item.cFileName);
    if (callbacks.candidate(entry.c_str(), 1)) {
      if (names.size() == 256)
        return false;
      names.push_back(entry);
    }
  } while (FindNextFileW(listing, &item));
  if (GetLastError() != ERROR_NO_MORE_FILES || names.empty() ||
      cancelled->load())
    return false;
  std::sort(names.begin(), names.end());
  std::vector<const char*> borrowed;
  for (const auto& entry : names)
    borrowed.push_back(entry.c_str());
  bool oversized = false;
  const auto state =
      ReadLocalImport(base + L"\\Local State", 8 * 1024 * 1024, oversized);
  return !cancelled->load() &&
         sources(draft, borrowed.data(), static_cast<int32_t>(borrowed.size()),
                 state.empty() ? nullptr : state.data(),
                 static_cast<int32_t>(state.size())) == 1;
}

}  // namespace aven::winui
#endif
