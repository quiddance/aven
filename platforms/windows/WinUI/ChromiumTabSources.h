#ifndef AVEN_WINDOWS_WINUI_CHROMIUM_TAB_SOURCES_H_
#define AVEN_WINDOWS_WINUI_CHROMIUM_TAB_SOURCES_H_

#include "BrowserProfileSources.h"

namespace aven::winui {

using SnapshotTime = decltype(&aven_core_browser_import_snapshot_time);

// Enumerate only the regular-session filenames under a selected profile.
// Never silently substitute an older file, even if the newest is unreadable.
inline std::wstring ChromiumSnapshot(
    const std::wstring& profile,
    bool previous,
    SnapshotTime timestamp,
    const std::shared_ptr<std::atomic_bool>& cancelled) {
  if (!timestamp || cancelled->load() || !LocalBookmarkPath(profile, true))
    return {};
  const auto encrypted = profile + L"\\Sessions_Encrypted";
  if (GetFileAttributesW(encrypted.c_str()) != INVALID_FILE_ATTRIBUTES ||
      GetLastError() != ERROR_FILE_NOT_FOUND)
    return {};
  const auto directory = profile + L"\\Sessions";
  if (!LocalBookmarkPath(directory, true))
    return {};
  WIN32_FIND_DATAW item{};
  const auto listing =
      FindFirstFileW((directory + L"\\Session_*").c_str(), &item);
  if (listing == INVALID_HANDLE_VALUE)
    return {};
  struct CloseListing {
    HANDLE handle;
    ~CloseListing() { FindClose(handle); }
  } close{listing};
  std::pair<int64_t, std::wstring> latest, prior;
  size_t visited = 0;
  do {
    if (cancelled->load() || ++visited > 4096)
      return {};
    const std::wstring name(item.cFileName);
    const auto time = timestamp(winrt::to_string(name).c_str());
    if (time > latest.first) {
      prior = std::move(latest);
      latest = {time, name};
    } else if (time > prior.first && time < latest.first) {
      prior = {time, name};
    }
  } while (FindNextFileW(listing, &item));
  if (GetLastError() != ERROR_NO_MORE_FILES)
    return {};
  const auto& name = previous ? prior.second : latest.second;
  const auto path = directory + L"\\" + name;
  return !name.empty() && LocalBookmarkPath(path) ? path : std::wstring{};
}

inline BrowserSources FindChromiumTabProfiles(
    const std::wstring& root,
    bool previous,
    BookmarkImportCallbacks callbacks,
    const std::shared_ptr<std::atomic_bool>& cancelled) {
  const auto timestamp = BrowserImportReader<SnapshotTime>(
      callbacks, "aven_core_browser_import_snapshot_time");
  if (!timestamp || !callbacks.candidate || cancelled->load() ||
      !LocalBookmarkPath(root, true))
    return {};
  for (size_t start = 3;;) {
    const auto end = root.find(L'\\', start);
    if (end == std::wstring::npos)
      break;
    if (!callbacks.candidate(
            winrt::to_string(root.substr(start, end - start)).c_str(), 2))
      return {};
    start = end + 1;
  }
  BrowserSources result;
  size_t profiles = 0;
  const auto add = [&](const std::wstring& folder, const std::wstring& name) {
    if (cancelled->load() ||
        !callbacks.candidate(winrt::to_string(name).c_str(), 1) ||
        ++profiles > 256)
      return;
    auto file = ChromiumSnapshot(folder, previous, timestamp, cancelled);
    if (!file.empty())
      result.rows.push_back({L"Saved tabs — " + name, std::move(file),
                             AVEN_BROWSER_CHROMIUM_TABS, folder});
  };
  const auto name = root.substr(root.find_last_of(L'\\') + 1);
  if (_wcsicmp(name.c_str(), L"User Data")) {
    add(root, name);
  } else {
    WIN32_FIND_DATAW item{};
    const auto listing = FindFirstFileW((root + L"\\*").c_str(), &item);
    if (listing == INVALID_HANDLE_VALUE)
      return {{}, L"Could not list profiles. Choose a local profile folder."};
    struct CloseListing {
      HANDLE handle;
      ~CloseListing() { FindClose(handle); }
    } close{listing};
    size_t visited = 0;
    do {
      if (cancelled->load())
        return {};
      if (++visited > 4096 || profiles > 256)
        break;
      if (item.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)
        add(root + L"\\" + item.cFileName, item.cFileName);
    } while (FindNextFileW(listing, &item));
    if (GetLastError() != ERROR_NO_MORE_FILES || visited > 4096 ||
        profiles > 256)
      return {{}, L"Could not list every profile. Choose a single profile."};
  }
  if (cancelled->load())
    return {};
  std::sort(result.rows.begin(), result.rows.end(),
            [](const auto& a, const auto& b) { return a.name < b.name; });
  if (result.rows.empty())
    result.error =
        previous ? L"No previous regular snapshot found. Choose User Data, "
                   L"Default or Profile N. Encrypted sessions are unsupported."
                 : L"No saved regular tabs found. Choose User Data, Default or "
                   L"Profile N. Encrypted sessions are unsupported.";
  else if (profiles != result.rows.size())
    result.error =
        L"Some profiles have no readable snapshot for this choice. Encrypted "
        L"sessions are unsupported.";
  return result;
}

inline BookmarkRead ReadChromiumTabs(
    BrowserExtras& extras,
    const std::vector<BrowserProfileSource>& rows,
    bool previous,
    BookmarkImportCallbacks callbacks,
    const std::shared_ptr<std::atomic_bool>& cancelled) {
  std::shared_ptr<void> draft;
  const auto timestamp = BrowserImportReader<SnapshotTime>(
      callbacks, "aven_core_browser_import_snapshot_time");
  size_t budget = 64 * 1024 * 1024;
  for (const auto& row : rows) {
    if (cancelled->load() || !timestamp || !callbacks.profiles() ||
        row.format != AVEN_BROWSER_CHROMIUM_TABS)
      return {};
    const auto warn = [&](const wchar_t* message) {
      extras.warnings.push_back(row.name + L" — " + message);
    };
    if (row.path.empty() ||
        row.path !=
            ChromiumSnapshot(row.directory, previous, timestamp, cancelled)) {
      warn(L"Choose the profile again.");
      continue;
    }
    BY_HANDLE_FILE_INFORMATION info{};
    auto file = OpenLocalImport(row.path, info);
    if (!file || info.nNumberOfLinks != 1 || !info.nFileSizeLow) {
      warn(L"Snapshot unavailable. Close the browser and retry.");
      continue;
    }
    if (info.nFileSizeHigh || info.nFileSizeLow > 16 * 1024 * 1024 ||
        info.nFileSizeLow > budget) {
      warn(
          L"Snapshot or selection too large. Limit 16 MiB per profile and 64 "
          L"MiB in total.");
      continue;
    }
    budget -= info.nFileSizeLow;
    std::vector<uint8_t> bytes(info.nFileSizeLow);
    DWORD read = 0;
    if (!ReadFile(file.get(), bytes.data(), info.nFileSizeLow, &read,
                  nullptr) ||
        read != info.nFileSizeLow) {
      warn(L"Could not read this snapshot.");
      continue;
    }
    if (cancelled->load())
      return {};
    void* plan = draft.get();
    const auto status = callbacks.add(
        &plan, row.format, winrt::to_string(row.name).c_str(), bytes.data(),
        static_cast<int32_t>(bytes.size()), nullptr, 0, nullptr, 0, nullptr);
    if (status == AVEN_BROWSER_ADDED && !draft)
      draft.reset(plan, callbacks.release);
    if (status != AVEN_BROWSER_ADDED)
      warn(status == AVEN_BROWSER_LIMIT
               ? L"Too many tabs or Spaces. Select fewer profiles."
               : L"No eligible regular tabs or snapshot damaged or "
                 L"unsupported.");
  }
  if (cancelled->load())
    return {};
  if (!draft)
    return {{},
            extras.warnings.empty() ? L"No eligible regular tabs."
                                    : extras.warnings.front()};
  return {std::move(draft), {}};
}

}  // namespace aven::winui
#endif
