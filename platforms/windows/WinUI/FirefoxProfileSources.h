#ifndef AVEN_WINDOWS_WINUI_FIREFOX_PROFILE_SOURCES_H_
#define AVEN_WINDOWS_WINUI_FIREFOX_PROFILE_SOURCES_H_

#include "BrowserProfileSources.h"

namespace aven::winui {

// Keep the selected snapshot fixed through review. Never fall back to another
// file, or consult registrations or adjacent browser profiles.
inline std::wstring FirefoxSnapshotPath(const std::wstring& directory,
                                        bool recovery) {
  return directory + (recovery ? L"\\sessionstore-backups\\recovery.jsonlz4"
                               : L"\\sessionstore.jsonlz4");
}

inline BrowserSources FindFirefoxProfiles(
    const std::wstring& root,
    bool recovery,
    BookmarkImportCallbacks callbacks,
    const std::shared_ptr<std::atomic_bool>& cancelled) {
  BrowserSources result;
  if (cancelled->load() || !callbacks.candidate ||
      root.find(L'\0') != std::wstring::npos || !LocalBookmarkPath(root, true))
    return result;
  const auto name = root.substr(root.find_last_of(L'\\') + 1);
  if (!callbacks.candidate(winrt::to_string(name).c_str(), 0))
    return result;
  const auto add = [&](const std::wstring& directory,
                       const std::wstring& label) {
    const auto path = FirefoxSnapshotPath(directory, recovery);
    if (!cancelled->load() && LocalBookmarkPath(path))
      result.rows.push_back(
          {L"Firefox — " + label, path, AVEN_BROWSER_FIREFOX, directory});
  };
  add(root, name);
  if (cancelled->load())
    return {};
  if (!result.rows.empty())
    return result;

  auto base = root;
  if (!_wcsicmp(name.c_str(), L"Firefox"))
    base += L"\\Profiles";
  else if (_wcsicmp(name.c_str(), L"Profiles"))
    return result;
  if (!LocalBookmarkPath(base, true) || cancelled->load())
    return result;

  WIN32_FIND_DATAW item{};
  HANDLE listing = FindFirstFileW((base + L"\\*").c_str(), &item);
  if (listing == INVALID_HANDLE_VALUE) {
    if (GetLastError() != ERROR_FILE_NOT_FOUND)
      result.error =
          L"Could not list Firefox profiles. Choose a readable profile.";
    return result;
  }
  struct CloseListing {
    HANDLE handle;
    ~CloseListing() { FindClose(handle); }
  } close{listing};
  size_t visited = 0;
  do {
    if (cancelled->load())
      return {};
    if (++visited > 4096)
      return {{}, L"Too many entries. Choose a single Firefox profile."};
    if (!(item.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) ||
        (item.dwFileAttributes &
         (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_OFFLINE)))
      continue;
    const std::wstring entry(item.cFileName);
    if (callbacks.candidate(winrt::to_string(entry).c_str(), 0))
      add(base + L"\\" + entry, entry);
    if (result.rows.size() > 256)
      return {{}, L"Too many Firefox profiles. Choose a single profile."};
  } while (FindNextFileW(listing, &item));
  if (cancelled->load())
    return {};
  if (GetLastError() != ERROR_NO_MORE_FILES)
    result.error =
        L"Only some Firefox profiles could be listed. Choose a single profile "
        L"to retry.";
  std::sort(result.rows.begin(), result.rows.end(),
            [](const auto& a, const auto& b) { return a.name < b.name; });
  return result;
}

inline BookmarkRead ReadFirefoxProfiles(
    BrowserExtras& extras,
    const std::vector<BrowserProfileSource>& sources,
    BookmarkImportCallbacks callbacks,
    const std::shared_ptr<std::atomic_bool>& cancelled) {
  if (cancelled->load())
    return {};
  if (!callbacks.add || !callbacks.release)
    return {{}, L"Firefox import is unavailable in this build."};
  std::shared_ptr<void> draft;
  for (const auto& row : sources) {
    if (cancelled->load())
      return {};
    const auto warn = [&](const std::wstring& message) {
      extras.warnings.push_back(row.name + L" — " + message);
    };
    if (row.format != AVEN_BROWSER_FIREFOX ||
        row.directory.find(L'\0') != std::wstring::npos ||
        (row.path != FirefoxSnapshotPath(row.directory, false) &&
         row.path != FirefoxSnapshotPath(row.directory, true))) {
      warn(L"Choose a Firefox profile folder.");
      continue;
    }
    bool oversized = false;
    auto bytes = ReadLocalImport(row.path, 16 * 1024 * 1024, oversized);
    if (cancelled->load())
      return {};
    if (bytes.empty()) {
      warn(oversized ? L"Tab file exceeds 16 MiB."
                     : L"Could not read the selected tab file. Choose a "
                       L"readable local copy.");
      continue;
    }
    std::vector<uint8_t> containers;
    const auto metadata = row.directory + L"\\containers.json";
    if (LocalBookmarkPath(row.directory, true) && ImportFilePresent(metadata)) {
      containers = ReadLocalImport(metadata, 1024 * 1024, oversized);
      if (containers.empty())
        warn(oversized ? L"Container labels exceed 1 MiB."
                       : L"Container labels unavailable.");
    }
    if (cancelled->load())
      return {};
    void* plan = draft.get();
    const auto status =
        callbacks.add(&plan, row.format, winrt::to_string(row.name).c_str(),
                      bytes.data(), static_cast<int32_t>(bytes.size()), nullptr,
                      0, containers.empty() ? nullptr : containers.data(),
                      static_cast<int32_t>(containers.size()), nullptr);
    if (status == AVEN_BROWSER_ADDED && plan) {
      if (!draft)
        draft.reset(plan, callbacks.release);
    } else {
      warn(status == AVEN_BROWSER_LIMIT
               ? L"Tab data exceeds the import limit."
               : L"No readable regular tabs. Check the selected Firefox file.");
    }
  }
  if (cancelled->load())
    return {};
  if (draft)
    return {std::move(draft), {}};
  std::wstring message = L"No regular Firefox tabs to import.";
  for (const auto& warning : extras.warnings)
    message += L"\n" + warning;
  return {{}, message};
}

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_FIREFOX_PROFILE_SOURCES_H_
