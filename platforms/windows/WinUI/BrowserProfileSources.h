#ifndef AVEN_WINDOWS_WINUI_BROWSER_PROFILE_SOURCES_H_
#define AVEN_WINDOWS_WINUI_BROWSER_PROFILE_SOURCES_H_

#include <algorithm>
#include <atomic>

#include "ChromeBookmarkSources.h"
#include "HistorySources.h"
#include "GeckoBookmarkSources.h"
#include "DiaProfileSources.h"
#include "BrowserFaviconSources.h"
#include <set>

namespace aven::winui {

struct BrowserProfileSource {
  std::wstring name;
  std::wstring path;
  AvenBrowserFormat format;
  // Only folders explicitly selected or discovered under the requested browser
  // root allow Zen metadata and clean-backup access. For Dia this is
  // exclusively the optional profile-label folder picked by the user.
  std::wstring directory;
  bool has_history = false, has_bookmarks = false;
  int32_t chrome_stores = 0;
  bool generic_local = false;
};

// Dia can also have a directory, but it supplies profile labels only.
inline bool HistoryProfileFolder(const BrowserProfileSource& row) {
  return !row.directory.empty() &&
         (row.format == AVEN_BROWSER_CHROMIUM ||
          row.format == AVEN_BROWSER_OPERA || row.format == AVEN_BROWSER_ZEN);
}

struct BrowserSources {
  std::vector<BrowserProfileSource> rows;
  std::wstring error;
};

// Discover filenames only. Do not walk up from a selected folder, resolve
// links, consult registration data outside the selection, or open any profile
// stores.
inline BrowserSources FindBrowserProfiles(
    const std::wstring& root,
    const std::wstring& browser,
    AvenBrowserFormat format,
    bool selected,
    BookmarkImportCallbacks callbacks,
    const std::shared_ptr<std::atomic_bool>& cancelled,
    bool chrome = false) {
  BrowserSources result;
  if (cancelled->load() || !LocalBookmarkPath(root, true))
    return result;
  const bool zen = format == AVEN_BROWSER_ZEN;
  if (!zen) {
    // LocalBookmarkPath validated the drive prefix. Check ancestor names
    // without enumerating anything outside the requested folder.
    for (size_t start = 3;;) {
      const auto end = root.find(L'\\', start);
      if (end == std::wstring::npos)
        break;
      const auto component = root.substr(start, end - start);
      if (cancelled->load() ||
          !callbacks.candidate(winrt::to_string(component).c_str(), 2))
        return {};
      start = end + 1;
    }
  }
  const auto add = [&](const std::wstring& folder, const std::wstring& label) {
    if (cancelled->load())
      return;
    const auto path =
        folder + (zen ? L"\\zen-sessions.jsonlz4" : L"\\Bookmarks");
    const bool history =
        LocalBookmarkPath(folder + (zen ? L"\\places.sqlite" : L"\\History"));
    int32_t stores = 0;
    // A manually selected Chromium folder may be Chrome. Never probe
    // other installed browsers for an adjacent Chrome account file.
    if (format == AVEN_BROWSER_CHROMIUM && (selected || chrome) &&
        LocalBookmarkPath(folder, true)) {
      if (ChromeStorePresent(folder + L"\\AccountBookmarks"))
        stores |= AVEN_CHROME_ACCOUNT;
      if (ChromeStorePresent(path))
        stores |= AVEN_CHROME_LOCAL;
    }
    const bool bookmarks = stores || LocalBookmarkPath(path);
    if (history || bookmarks ||
        (zen && !cancelled->load() &&
         LocalBookmarkPath(folder + L"\\zen-sessions-backup\\clean.jsonlz4")))
      result.rows.push_back({browser + L" — " + label, path, format, folder,
                             history, bookmarks, stores,
                             selected && stores == AVEN_CHROME_LOCAL});
  };
  const auto name = root.substr(root.find_last_of(L'\\') + 1);
  if (cancelled->load() ||
      !callbacks.candidate(winrt::to_string(name).c_str(), false))
    return result;
  if (selected || format == AVEN_BROWSER_OPERA) {
    add(root, name);
    if (cancelled->load())
      return {};
    if (!result.rows.empty() && format != AVEN_BROWSER_OPERA)
      return result;
  }
  auto base = root;
  if (zen && LocalBookmarkPath(root + L"\\Profiles", true))
    base += L"\\Profiles";
  else if (zen && _wcsicmp(name.c_str(), L"Profiles"))
    return result;
  if (cancelled->load())
    return {};
  WIN32_FIND_DATAW item{};
  HANDLE listing = FindFirstFileW((base + L"\\*").c_str(), &item);
  if (listing == INVALID_HANDLE_VALUE)
    return result;
  size_t visited = 0;
  do {
    if (cancelled->load() || ++visited > 4096 || result.rows.size() > 256)
      break;
    if (!(item.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) ||
        (item.dwFileAttributes &
         (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_OFFLINE)))
      continue;
    const std::wstring entry(item.cFileName);
    if (callbacks.candidate(winrt::to_string(entry).c_str(), !zen))
      add(base + L"\\" + entry, entry);
  } while (!cancelled->load() && FindNextFileW(listing, &item));
  const bool complete = GetLastError() == ERROR_NO_MORE_FILES;
  FindClose(listing);
  if (cancelled->load())
    return {};
  if (!complete || visited > 4096 || result.rows.size() > 256)
    return {{},
            L"Could not list this folder completely. Choose a single profile."};
  std::sort(result.rows.begin(), result.rows.end(),
            [](const auto& a, const auto& b) { return a.name < b.name; });
  return result;
}

inline BrowserSources AvailableBrowserProfiles(
    BookmarkImportCallbacks callbacks,
    const std::shared_ptr<std::atomic_bool>& cancelled,
    bool bookmarks_only = false) {
  struct Location {
    const wchar_t* name;
    const wchar_t* folder;
    AvenBrowserFormat format;
    bool chrome = false;
  };
  constexpr Location locations[] = {
      {L"Microsoft Edge", L"Microsoft\\Edge\\User Data", AVEN_BROWSER_CHROMIUM},
      {L"Google Chrome", L"Google\\Chrome\\User Data", AVEN_BROWSER_CHROMIUM,
       true},
      {L"Brave", L"BraveSoftware\\Brave-Browser\\User Data",
       AVEN_BROWSER_CHROMIUM},
      {L"Vivaldi", L"Vivaldi\\User Data", AVEN_BROWSER_CHROMIUM},
      {L"Opera", L"Opera Software\\Opera Stable", AVEN_BROWSER_OPERA},
      {L"Zen", L"zen", AVEN_BROWSER_ZEN}};
  BrowserSources result;
  for (const auto& location : locations) {
    if (bookmarks_only && location.format != AVEN_BROWSER_CHROMIUM)
      continue;
    if (cancelled->load())
      return {};
    std::array<wchar_t, MAX_PATH> base{};
    const auto length = GetEnvironmentVariableW(
        location.format == AVEN_BROWSER_CHROMIUM ? L"LOCALAPPDATA" : L"APPDATA",
        base.data(), static_cast<DWORD>(base.size()));
    if (!length || length >= base.size())
      continue;
    auto found = FindBrowserProfiles(
        std::wstring(base.data()) + L"\\" + location.folder, location.name,
        location.format, false, callbacks, cancelled, location.chrome);
    if (cancelled->load())
      return {};
    if (!found.error.empty())
      result.error = found.error;
    if (result.rows.size() + found.rows.size() > 256)
      return {{}, L"Too many profiles. Choose a single browser folder."};
    result.rows.insert(result.rows.end(), found.rows.begin(), found.rows.end());
  }
  return result;
}

struct SourceVisits {
  struct Visit {
    std::string url, title;
    int64_t micros;
  };
  std::wstring source;
  std::string profile;
  std::vector<Visit> rows;
  std::set<std::pair<std::string, int64_t>> seen;
  int32_t duplicates = 0;
  size_t bytes = 0;
  size_t output_capacity = HistoryReview::kTextLimit;
  HistoryReview review;

  static void Collect(void* sink,
                      const char* url,
                      const char* title,
                      int64_t time) {
    auto& batch = *static_cast<SourceVisits*>(sink);
    if (!batch.seen.emplace(url, time).second) {
      ++batch.duplicates;
      return;
    }
    const auto size = std::strlen(url) + std::strlen(title);
    if (size > batch.output_capacity - batch.bytes) {
      batch.review.limited = true;
      return;
    }
    batch.rows.push_back({url, title, time});
    batch.bytes += size;
  }

  static void Emit(void* handle, void* sink, AvenHistoryVisit add) {
    for (const auto& row : static_cast<SourceVisits*>(handle)->rows)
      add(sink, row.url.c_str(), row.title.c_str(), row.micros);
  }
};

struct BrowserExtras {
  std::vector<ReviewedChromeFile> chrome_files;
  std::wstring bookmark_summary;
  int32_t skipped_bookmarks = 0;
  std::vector<SourceVisits> history;
  int32_t visits = 0, skipped = 0, duplicates = 0, icons = 0;
  int32_t examined = 0;
  size_t decoded_bytes = 0;
  size_t history_bytes = 0;

  bool ReadHistory(const std::wstring& database,
                   bool zen,
                   decltype(&aven_core_history_import_query) query,
                   decltype(&aven_core_history_import_visit) validate,
                   SourceVisits& source,
                   const std::shared_ptr<std::atomic_bool>& cancelled) {
    auto& review = source.review;
    review.remaining -= examined;
    review.capacity -= decoded_bytes;
    source.output_capacity -= history_bytes;
    if (!review.remaining || !review.capacity || !source.output_capacity) {
      review.limited = true;
      return true;
    }
    const auto invalid =
        ReadHistoryDatabase(database, zen, query, validate, review, &source,
                            SourceVisits::Collect, cancelled);
    if (invalid < 0)
      return false;
    // Charge review work even if no usable visits survive or the profile
    // cannot be added. Normalized rows have a separate storage allowance.
    examined += review.examined;
    decoded_bytes += review.decoded;
    skipped += invalid;
    duplicates += source.duplicates;
    return true;
  }

  void KeepHistory(SourceVisits&& source) {
    visits += static_cast<int32_t>(source.rows.size());
    history_bytes += source.bytes;
    history.push_back(std::move(source));
  }
};

inline BookmarkRead ReadBrowserProfiles(
    BrowserExtras& extras,
    bool history,
    const std::vector<BrowserProfileSource>& sources,
    BookmarkImportCallbacks callbacks,
    const std::shared_ptr<std::atomic_bool>& cancelled) {
  std::shared_ptr<void> draft;
  std::wstring failures, limits;
  for (const auto& row : sources) {
    if (cancelled->load())
      return {};
    bool oversized = false;
    std::vector<uint8_t> prefs, containers;
    const bool zen = row.format == AVEN_BROWSER_ZEN && !row.directory.empty();
    if (zen) {
      prefs = ReadLocalImport(row.directory + L"\\prefs.js", 4 * 1024 * 1024,
                              oversized);
      if (cancelled->load())
        return {};
      containers = ReadLocalImport(row.directory + L"\\containers.json",
                                   1024 * 1024, oversized);
      if (oversized) {
        failures += L"\n" + row.name + L" — metadata too large";
        continue;
      }
    }
    const auto database =
        row.directory + (zen ? L"\\places.sqlite" : L"\\History");
    std::shared_ptr<void> gecko;
    if (zen && !cancelled->load() && LocalBookmarkPath(database)) {
      int32_t result = 0;
      if (auto* bookmarks =
              ReadGeckoBookmarks(database, callbacks.gecko, cancelled, result))
        gecko.reset(bookmarks, callbacks.close);
      else if (result != 0)
        failures += L"\n" + row.name + L" — Zen bookmarks unavailable";
    }
    SourceVisits visits;
    if (history && !row.has_history && HistoryProfileFolder(row))
      failures += L"\n" + row.name + L" — no local history database found";
    if (history && row.has_history && !cancelled->load()) {
      visits.source = row.name;
      const bool read =
          extras.ReadHistory(database, zen, callbacks.query, callbacks.validate,
                             visits, cancelled);
      if (cancelled->load())
        return {};
      const auto& review = visits.review;
      if (!read) {
        failures += L"\n" + row.name + L" — history unavailable or too large";
        visits = {};
      } else if (review.limited) {
        limits += L"\n" + row.name +
                  (review.examined
                       ? L" — reviewed the newest " +
                             std::to_wstring(review.examined) +
                             (review.examined == 1 ? L" matching visit."
                                                   : L" matching visits.") +
                             L" Some visits left out."
                       : L" — history left out.");
      }
      visits.seen.clear();
    }
    const auto add = [&](const std::wstring& path) -> int32_t {
      if (cancelled->load())
        return AVEN_BROWSER_INVALID;
      auto bytes = ReadLocalImport(path, 16 * 1024 * 1024, oversized);
      if (oversized)
        return AVEN_BROWSER_LIMIT;
      if (bytes.empty())
        return AVEN_BROWSER_UNREADABLE_SESSION;
      if (cancelled->load())
        return AVEN_BROWSER_INVALID;
      void* plan = draft.get();
      const auto size = [](const auto& data) {
        return static_cast<int32_t>(data.size());
      };
      const auto status =
          callbacks.add(&plan, row.format, winrt::to_string(row.name).c_str(),
                        bytes.data(), size(bytes), prefs.data(), size(prefs),
                        containers.data(), size(containers), gecko.get());
      if (status == AVEN_BROWSER_ADDED && !draft)
        draft.reset(plan, callbacks.release);
      return status;
    };
    int32_t status = AVEN_BROWSER_INVALID;
    if (row.chrome_stores) {
      std::vector<ReviewedChromeFile> reviewed;
      auto bookmarks =
          ReadChromeBookmarks(row.directory, row.chrome_stores, callbacks,
                              reviewed, cancelled, row.generic_local);
      if (cancelled->load())
        return {};
      extras.bookmark_summary += L"\n" + row.name + L" — " + bookmarks.message;
      if (bookmarks.draft || !visits.rows.empty()) {
        void* plan = draft.get();
        // These formats accept a detached bookmark plan with optional
        // visits, just like the independently parsed Places database.
        status = callbacks.add(&plan,
                               visits.rows.empty()
                                   ? AVEN_BROWSER_DATABASE
                                   : AVEN_BROWSER_DATABASE_WITH_VISITS,
                               winrt::to_string(row.name).c_str(), nullptr, 0,
                               nullptr, 0, nullptr, 0, bookmarks.draft.get());
        if (status == AVEN_BROWSER_ADDED && !draft)
          draft.reset(plan, callbacks.release);
      }
      if (status == AVEN_BROWSER_ADDED) {
        extras.chrome_files.insert(extras.chrome_files.end(), reviewed.begin(),
                                   reviewed.end());
      } else if (status < AVEN_BROWSER_NO_PINS) {
        if (status == AVEN_BROWSER_LIMIT)
          failures += L"\n" + row.name + L" — selection too large";
        else if (bookmarks.draft)
          failures += L"\n" + row.name + L" — no importable pins";
        continue;
      }
    } else {
      status = add(row.path);
    }
    const bool no_pins = status >= AVEN_BROWSER_NO_PINS;
    if (no_pins) {
      extras.bookmark_summary +=
          row.chrome_stores ? L" · " : L"\n" + row.name + L" — ";
      const int32_t skipped = status - AVEN_BROWSER_NO_PINS;
      extras.skipped_bookmarks += skipped;
      extras.bookmark_summary +=
          L"0 pins · " + std::to_wstring(skipped) + L" skipped";
      if (visits.rows.empty())
        continue;
    }
    if (zen && status == AVEN_BROWSER_UNREADABLE_SESSION && !cancelled->load())
      status = add(row.directory + L"\\zen-sessions-backup\\clean.jsonlz4");
    if ((no_pins || status == AVEN_BROWSER_UNREADABLE_SESSION ||
         status == AVEN_BROWSER_INVALID) &&
        (gecko || !visits.rows.empty()) && !cancelled->load()) {
      void* plan = draft.get();
      const auto label = zen ? row.name + L" · Default" : row.name;
      status =
          callbacks.add(&plan,
                        visits.rows.empty() ? AVEN_BROWSER_DATABASE
                                            : AVEN_BROWSER_DATABASE_WITH_VISITS,
                        winrt::to_string(label).c_str(), nullptr, 0, nullptr, 0,
                        nullptr, 0, gecko.get());
      if (status == AVEN_BROWSER_ADDED && !draft)
        draft.reset(plan, callbacks.release);
      if (row.has_bookmarks && !no_pins)
        failures += L"\n" + row.name +
                    (zen ? L" — saved session unavailable"
                         : L" — no readable bookmarks");
    }
    if (status != AVEN_BROWSER_ADDED) {
      failures += L"\n" + row.name +
                  (status == AVEN_BROWSER_LIMIT
                       ? L" — file or selection too large"
                       : L" — unavailable, empty or unsupported");
      continue;
    }
    if (row.directory.empty() || cancelled->load())
      continue;
    if (row.format == AVEN_BROWSER_DIA) {
      if (!ReadDiaProfiles(draft.get(), row.directory, callbacks, cancelled))
        return {
            {},
            L"Choose one local Dia profile, a data folder with up to "
            L"256 profiles, or remove the folder to import only the export."};
      continue;
    }
    struct Targets {
      std::string profile;
      std::vector<std::string> urls;
    } targets;
    if (!callbacks.source ||
        !callbacks.source(draft.get(), &targets,
                          [](void* sink, const char* profile, const char* url) {
                            auto& out = *static_cast<Targets*>(sink);
                            if (profile)
                              out.profile = profile;
                            if (url)
                              out.urls.emplace_back(url);
                          })) {
      failures += L"\n" + row.name + L" — additional data unavailable";
      continue;
    }
    if (!targets.urls.empty() &&
        LocalBookmarkPath(row.directory +
                          (zen ? L"\\favicons.sqlite" : L"\\Favicons"))) {
      if (!callbacks.icon ||
          !ReadBrowserFavicons(
              row.directory, zen, cancelled, targets.urls,
              [&](const std::string& url, const uint8_t* png, size_t length) {
                if (length > 65536 ||
                    !callbacks.icon(draft.get(), url.c_str(), png,
                                    static_cast<int32_t>(length)))
                  return false;
                ++extras.icons;
                return true;
              },
              callbacks.favicons))
        failures += L"\n" + row.name + L" — some site icons unavailable";
    }
    if (!visits.rows.empty()) {
      if (targets.profile.empty()) {
        failures += L"\n" + row.name + L" — no history destination";
      } else {
        visits.profile = targets.profile;
        extras.KeepHistory(std::move(visits));
      }
    }
  }
  if (!failures.empty())
    failures = L"Excluded" + failures +
               L"\nClose the source browser, choose a smaller export or retry "
               L"these profiles separately.";
  if (!limits.empty()) {
    if (!failures.empty())
      failures += L"\n\n";
    failures += L"History limit reached (100,000 visits or 64 MiB)" + limits;
    if (sources.size() > 1)
      failures += L"\nReview fewer profiles at a time to give each more room.";
  }
  if (!draft && !extras.bookmark_summary.empty())
    failures = L"No new profiles to import." + extras.bookmark_summary +
               (failures.empty() ? L"" : L"\n" + failures);
  return {std::move(draft), std::move(failures)};
}

}  // namespace aven::winui
#endif
