#ifndef AVEN_WINDOWS_WINUI_BROWSER_PROFILE_SOURCES_H_
#define AVEN_WINDOWS_WINUI_BROWSER_PROFILE_SOURCES_H_

#include <algorithm>
#include <atomic>
#include <optional>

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

inline bool SupportsExtensionListings(const BrowserProfileSource& row) {
  return !row.directory.empty() && (row.format == AVEN_BROWSER_CHROMIUM ||
                                    row.format == AVEN_BROWSER_OPERA);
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
    if (cancelled->load() || !LocalBookmarkPath(folder, true))
      return;
    const auto path =
        folder + (zen ? L"\\zen-sessions.jsonlz4" : L"\\Bookmarks");
    const bool history =
        ImportFilePresent(folder + (zen ? L"\\places.sqlite" : L"\\History"));
    int32_t stores = 0;
    // A manually selected Chromium folder may be Chrome. Never probe
    // other installed browsers for an adjacent Chrome account file.
    if (format == AVEN_BROWSER_CHROMIUM && (selected || chrome)) {
      if (ImportFilePresent(folder + L"\\AccountBookmarks"))
        stores |= AVEN_CHROME_ACCOUNT;
      if (ImportFilePresent(path))
        stores |= AVEN_CHROME_LOCAL;
    }
    const bool bookmarks = stores || ImportFilePresent(path);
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
  if (listing == INVALID_HANDLE_VALUE) {
    if (GetLastError() != ERROR_FILE_NOT_FOUND)
      result.error = L"Could not list this folder. Choose a readable profile.";
    return result;
  }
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
  if (visited > 4096 || result.rows.size() > 256)
    return {{},
            L"Could not list this folder completely. Choose a single profile."};
  if (!complete)
    result.error =
        L"Only some profiles could be listed. Choose a single profile to "
        L"retry.";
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
    if (!found.error.empty()) {
      if (!result.error.empty())
        result.error += L"\n";
      result.error += std::wstring(location.name) + L" — " + found.error;
    }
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
  int32_t duplicates = 0, filtered = 0;
  size_t report = 0;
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

inline std::wstring ImportNumber(int32_t n, const wchar_t* noun) {
  return std::to_wstring(n) + L" " + noun + (n == 1 ? L"" : L"s");
}

// Per-source presentation data. Keep the report separate from row values
// and paths, including when a write fails after the workspace commits.
struct ImportProfileReport {
  std::wstring name;
  int32_t pins = -1, repeated = 0, unsupported = 0;
  int32_t eligible = -1, filtered = 0, duplicates = 0;
  int32_t saved = -1, skipped = 0;
  bool attached = false;
  bool declined = false;
  int32_t icons = 0;

  std::wstring Summary(bool commit) const {
    std::wstring text;
    if (pins >= 0) {
      text += L"\nBookmarks — ";
      if (commit)
        text += std::to_wstring(pins) + L" imported of ";
      text += ImportNumber(pins, L"eligible pin") + L", " +
              ImportNumber(repeated, L"duplicate") + L", " +
              std::to_wstring(unsupported) + L" unsupported";
    }
    if (icons)
      text += L"\nSite icons — " + std::to_wstring(icons);
    if (declined)
      text += L"\nHistory — Skipped by choice";
    if (eligible >= 0) {
      text += L"\nHistory — ";
      if (!attached && eligible)
        text += L"Excluded, ";
      else if (commit && attached)
        text += saved < 0 ? L"Save unconfirmed, "
                          : std::to_wstring(saved) + L" confirmed saved of ";
      text += ImportNumber(eligible, L"eligible visit") + L", " +
              ImportNumber(duplicates, L"duplicate") + L", " +
              std::to_wstring(filtered) + L" filtered before import";
      if (skipped)
        text += L", " + std::to_wstring(skipped) + L" skipped at save";
    }
    return text.empty() ? text : name + text;
  }
};

// Both optional symbols must belong to the same Core that owns the draft.
struct ExtensionListingReader {
  decltype(&aven_core_browser_import_extension_listings) read = nullptr;
  decltype(&aven_core_browser_import_extension_choices) choose = nullptr;

  explicit ExtensionListingReader(const BookmarkImportCallbacks& callbacks)
      : read(BrowserImportReader<decltype(read)>(
            callbacks,
            "aven_core_browser_import_extension_listings")),
        choose(BrowserImportReader<decltype(choose)>(
            callbacks,
            "aven_core_browser_import_extension_choices")) {}
  explicit operator bool() const { return read && choose; }
};

struct ExtensionListings {
  struct Row {
    std::wstring source;
    int32_t index;
    std::string id, name;
    int32_t enabled;
    bool eligible;
    bool operator==(const Row&) const = default;
  };
  std::vector<Row> rows;
  size_t remaining = 64 * 1024 * 1024;

  bool Read(void* draft,
            const BrowserProfileSource& source,
            ExtensionListingReader reader,
            const std::shared_ptr<std::atomic_bool>& cancelled) {
    if (!reader || !SupportsExtensionListings(source) || cancelled->load() ||
        !LocalBookmarkPath(source.directory, true))
      return false;
    std::vector<uint8_t> ordinary, overrides;
    const auto read = [&](const wchar_t* file, std::vector<uint8_t>& bytes) {
      const auto path = source.directory + file;
      if (cancelled->load())
        return false;
      if (!ImportFilePresent(path))
        return true;
      bool oversized = false;
      bytes = ReadLocalImport(
          path,
          static_cast<uint32_t>(std::min<size_t>(16 * 1024 * 1024, remaining)),
          oversized);
      if (bytes.empty())
        return false;
      remaining -= bytes.size();
      return true;
    };
    if (!read(L"\\Preferences", ordinary) ||
        !read(L"\\Secure Preferences", overrides) || cancelled->load())
      return false;
    if (ordinary.empty() && overrides.empty())
      return true;
    struct Sink {
      const std::wstring& source;
      std::vector<Row>& rows;
    } sink{source.name, rows};
    return reader.read(draft, ordinary.empty() ? nullptr : ordinary.data(),
                       static_cast<int32_t>(ordinary.size()),
                       overrides.empty() ? nullptr : overrides.data(),
                       static_cast<int32_t>(overrides.size()), &sink,
                       [](void* context, int32_t index, const char* id,
                          const char* name, int32_t enabled, int32_t eligible) {
                         auto& target = *static_cast<Sink*>(context);
                         target.rows.push_back({target.source, index, id, name,
                                                enabled, eligible != 0});
                       }) == 1;
  }
};

struct BrowserExtras {
  bool review_listings = false;
  ExtensionListings listings;
  std::vector<ImportProfileReport> reports;
  std::vector<std::wstring> warnings;
  int32_t skipped_at_save = 0;
  std::vector<ReviewedChromeFile> chrome_files;
  std::wstring bookmark_summary;
  int32_t skipped_bookmarks = 0;
  std::optional<int32_t> unsupported_bookmarks;
  std::vector<SourceVisits> history;
  int32_t visits = 0, skipped = 0, duplicates = 0, icons = 0;
  int32_t examined = 0;
  size_t decoded_bytes = 0;
  size_t history_bytes = 0;

  void RecordSave(const SourceVisits& source,
                  const ImportHistoryStatus& status) {
    auto& report = reports.at(source.report);
    if (!status.done || status.failed)
      warnings.push_back(source.source +
                         L" — History could not be fully verified. Check "
                         L"History before retrying.");
    if (status.done)
      report.saved = status.saved;
    report.duplicates += status.duplicates;
    report.skipped = status.skipped;
    duplicates += status.duplicates;
    skipped_at_save += status.skipped;
  }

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
    source.filtered = invalid;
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
  using Summary = decltype(&aven_core_browser_import_bookmark_summary);
  const auto core = GetModuleHandleW(L"AvenCoreDesktopBridge.dll");
  // Never pass a draft from another provider to this optional reader.
  const auto summary =
      core && callbacks.add ==
                  reinterpret_cast<decltype(callbacks.add)>(
                      GetProcAddress(core, "aven_core_browser_import_add"))
          ? reinterpret_cast<Summary>(GetProcAddress(
                core, "aven_core_browser_import_bookmark_summary"))
          : nullptr;
  for (const auto& row : sources) {
    if (cancelled->load())
      return {};
    auto& report = extras.reports.emplace_back();
    report.name = row.name;
    const auto warn = [&](const std::wstring& message) {
      extras.warnings.push_back(row.name + L" — " + message);
    };
    bool oversized = false;
    std::vector<uint8_t> prefs, containers;
    const bool zen = row.format == AVEN_BROWSER_ZEN && !row.directory.empty();
    const bool backup =
        zen &&
        LocalBookmarkPath(row.directory + L"\\zen-sessions-backup", true) &&
        ImportFilePresent(row.directory +
                          L"\\zen-sessions-backup\\clean.jsonlz4");
    if (zen && (row.has_bookmarks || backup)) {
      prefs = ReadLocalImport(row.directory + L"\\prefs.js", 4 * 1024 * 1024,
                              oversized);
      if (cancelled->load())
        return {};
      containers = ReadLocalImport(row.directory + L"\\containers.json",
                                   1024 * 1024, oversized);
      if (oversized)
        warn(L"Zen session metadata is too large. Choose a smaller export.");
    }
    const bool metadata_too_large = oversized;
    const auto database =
        row.directory + (zen ? L"\\places.sqlite" : L"\\History");
    std::shared_ptr<void> gecko;
    if (zen && !cancelled->load() && row.has_history) {
      int32_t result = 0;
      if (auto* bookmarks =
              ReadGeckoBookmarks(database, callbacks.gecko, cancelled, result))
        gecko.reset(bookmarks, callbacks.close);
      else if (result != 0)
        warn(
            L"Zen bookmarks unavailable. Close Zen or choose a bookmark "
            L"export.");
    }
    SourceVisits visits;
    if (history && !row.has_history && HistoryProfileFolder(row))
      warn(
          L"No local history database found. Choose the original profile "
          L"folder.");
    if (history && row.has_history && !cancelled->load()) {
      visits.source = row.name;
      const bool read =
          extras.ReadHistory(database, zen, callbacks.query, callbacks.validate,
                             visits, cancelled);
      if (cancelled->load())
        return {};
      const auto& review = visits.review;
      if (!read) {
        warn(
            L"History unavailable. Choose a closed local database of up to 512 "
            L"MiB.");
        visits = {};
      } else {
        if (!review.limited || review.examined)
          report.eligible = static_cast<int32_t>(visits.rows.size());
        report.duplicates = visits.duplicates;
        report.filtered = visits.filtered;
        if (review.limited)
          warn(L"History limit reached (100,000 visits or 64 MiB). " +
               (review.examined
                    ? L"Reviewed the newest " +
                          std::to_wstring(review.examined) +
                          (review.examined == 1 ? L" matching visit."
                                                : L" matching visits.") +
                          L" Some visits left out."
                    : std::wstring(L"History left out.")) +
               L" Review fewer profiles or a smaller export.");
      }
      visits.seen.clear();
    }
    if (!history && row.has_history) {
      if (callbacks.history())
        report.declined = true;
      else
        warn(L"History unavailable in this build.");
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
    const auto add_database = [&](void* bookmarks) {
      void* plan = draft.get();
      const auto label = zen ? row.name + L" · Default" : row.name;
      const auto status =
          callbacks.add(&plan,
                        visits.rows.empty() ? AVEN_BROWSER_DATABASE
                                            : AVEN_BROWSER_DATABASE_WITH_VISITS,
                        winrt::to_string(label).c_str(), nullptr, 0, nullptr, 0,
                        nullptr, 0, bookmarks);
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
      if (bookmarks.omissions || !bookmarks.draft)
        warn(bookmarks.message);
      else
        extras.bookmark_summary +=
            L"\n" + row.name + L" — " + bookmarks.message;
      if (!bookmarks.draft && visits.rows.empty())
        continue;
      status = add_database(bookmarks.draft.get());
      if (status == AVEN_BROWSER_ADDED)
        extras.chrome_files.insert(extras.chrome_files.end(), reviewed.begin(),
                                   reviewed.end());
    } else if (oversized) {
      status = AVEN_BROWSER_LIMIT;
    } else if (!HistoryProfileFolder(row) || row.has_bookmarks) {
      status = add(row.path);
    } else {
      status = AVEN_BROWSER_UNREADABLE_SESSION;
    }

    if (backup && status == AVEN_BROWSER_UNREADABLE_SESSION &&
        !cancelled->load()) {
      status = add(row.directory + L"\\zen-sessions-backup\\clean.jsonlz4");
      if (row.has_bookmarks && status == AVEN_BROWSER_ADDED)
        warn(L"Current Zen session unreadable. Using its clean backup.");
    }
    const auto zero_pins = [&](int32_t result) {
      const int32_t skipped = result - AVEN_BROWSER_NO_PINS;
      extras.skipped_bookmarks += skipped;
      report.pins = 0;
      report.unsupported = skipped;
    };
    if (status >= AVEN_BROWSER_NO_PINS) {
      zero_pins(status);
      if (visits.rows.empty())
        continue;
    } else if (status != AVEN_BROWSER_ADDED && HistoryProfileFolder(row) &&
               (row.has_bookmarks || backup || status == AVEN_BROWSER_LIMIT) &&
               !oversized) {
      warn(
          zen ? L"Saved session unavailable. Choose a smaller local Zen export."
              : L"Bookmarks unavailable or over the selection limit. Try a "
                L"smaller bookmark export.");
    } else if (HistoryProfileFolder(row) && oversized && !metadata_too_large) {
      warn(zen ? L"Zen session exceeds 16 MiB. Choose a smaller export."
               : L"Bookmarks exceed 16 MiB. Choose a smaller bookmark export.");
    }

    // A rejected layout or bookmark tree must not consume other categories.
    // A size rejection never authorizes reading an older Zen session.
    if (status != AVEN_BROWSER_ADDED && (gecko || !visits.rows.empty()) &&
        !cancelled->load()) {
      status = add_database(gecko.get());
      if (status >= AVEN_BROWSER_NO_PINS) {
        zero_pins(status);
        continue;
      }
    }
    if (status != AVEN_BROWSER_ADDED && gecko && !visits.rows.empty() &&
        !cancelled->load()) {
      // The bookmark tree can itself exceed the remaining Space budget.
      // Keep the detached visits if Core can still fit their destination.
      status = add_database(nullptr);
      if (status == AVEN_BROWSER_ADDED) {
        warn(
            L"Zen bookmarks could not be added. Review fewer profiles or a "
            L"smaller export.");
      }
    }
    if (status != AVEN_BROWSER_ADDED) {
      if (row.format == AVEN_BROWSER_DIA) {
        warn(status == AVEN_BROWSER_LIMIT
                 ? L"Choose a smaller Dia Markdown export with at most 16 MiB, "
                   L"256 Spaces and 20,000 groups and links."
             : status == AVEN_BROWSER_UNREADABLE_SESSION
                 ? L"Choose a readable local copy of the Dia Markdown export."
                 : L"Unsupported Dia layout. Export tabs, profiles and groups "
                   L"as Markdown in Dia, then choose that file.");
        continue;
      }
      if (!HistoryProfileFolder(row) || !visits.rows.empty() || gecko)
        warn(
            status == AVEN_BROWSER_LIMIT
                ? L"File or selection too large. Review fewer profiles or a "
                  L"smaller export."
                : L"Could not add this source. Choose a supported local file.");
      continue;
    }
    if (summary)
      summary(draft.get(), &report,
              [](void* sink, int32_t pins, int32_t, int32_t duplicates,
                 int32_t unsupported) {
                auto& result = *static_cast<ImportProfileReport*>(sink);
                result.pins = pins;
                result.repeated = duplicates;
                result.unsupported = unsupported;
              });
    if (row.directory.empty() || cancelled->load())
      continue;
    if (extras.review_listings && SupportsExtensionListings(row) &&
        !extras.listings.Read(draft.get(), row,
                              ExtensionListingReader(callbacks), cancelled))
      warn(
          L"Extension list unavailable. Close the source browser and review "
          L"fewer profiles.");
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
      warn(
          L"Could not identify the destination for additional data. Review "
          L"this profile separately.");
      continue;
    }
    if (!targets.urls.empty() &&
        ImportFilePresent(row.directory +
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
                ++report.icons;
                return true;
              },
              callbacks.favicons))
        warn(L"Some site icons unavailable. Pins and tabs are unaffected.");
    }
    if (!visits.rows.empty()) {
      if (targets.profile.empty()) {
        warn(L"No history destination. Review this profile separately.");
      } else {
        visits.profile = targets.profile;
        report.attached = true;
        visits.report = extras.reports.size() - 1;
        extras.KeepHistory(std::move(visits));
      }
    }
  }
  if (draft) {
    // Older Core reports a combined skip total. Counts from empty trees
    // alone cannot establish the breakdown for the accepted profiles.
    if (summary) {
      extras.unsupported_bookmarks = 0;
      for (const auto& report : extras.reports)
        *extras.unsupported_bookmarks += report.unsupported;
    }
    return {std::move(draft), {}};
  }
  std::wstring message =
      L"No new profiles to import." + extras.bookmark_summary;
  for (const auto& warning : extras.warnings)
    message += L"\n" + warning;
  for (const auto& report : extras.reports)
    if (const auto text = report.Summary(false); !text.empty())
      message += L"\n" + text;
  return {{}, message};
}

}  // namespace aven::winui
#endif
