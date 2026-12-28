"""Run WinUI's history review and visit sink against a synthetic SQLite cursor."""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

WINDOWS = Path(__file__).resolve().parents[1]

# Substitute only the closed-file guard and the Core callbacks. DesktopHistoryWindowTests
# exercise the production queries with the actual SQLite schemas and boundary sizes.
FIXTURE = r"""
#include <sqlite3.h>
#include <algorithm>
#include <atomic>
#include <cassert>
#include <cstring>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <vector>
#include "profile_settings_core_bridge.h"

using HWND = void*;
namespace winrt {
std::string to_string(const std::wstring& s) { return {s.begin(), s.end()}; }
}
void* GetModuleHandleW(const wchar_t*) { return nullptr; }
void* GetProcAddress(void*, const char*) { return nullptr; }

// Bookmark-only metadata is not populated by these review checks.
struct ReviewedChromeFile {};
sqlite3* db = nullptr;
bool valid = true;
struct ClosedImportDatabase {
  ClosedImportDatabase(std::wstring, std::shared_ptr<std::atomic_bool>) {}
  int Open() { return 0; }
  bool HasTables(std::initializer_list<const char*>) { return true; }
  bool Valid() { return valid; }
  auto Prepare(const char* sql) {
    sqlite3_stmt* row = nullptr;
    assert(sqlite3_prepare_v2(db, sql, -1, &row, nullptr) == SQLITE_OK);
    return std::unique_ptr<sqlite3_stmt, decltype(&sqlite3_finalize)>(
        row, sqlite3_finalize);
  }
};

int count = 0, queries = 0;
bool invalid = false;
std::string title_sql = "'a'";
std::string rank = ", n";
int32_t Query(int32_t, void* sink, AvenHistoryQuery visit) {
  ++queries;
  const std::string sql =
      "WITH RECURSIVE seq(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM seq "
      "WHERE n < " + std::to_string(count) +
      ") SELECT 'url', " + title_sql + ", 200000-n" + rank + " FROM seq";
  visit(sink, sql.c_str());
  return 1;
}
auto cancelled = std::make_shared<std::atomic_bool>(false);
bool cancel = false;
int32_t Validate(int32_t, const char* url, const char* title, int64_t time,
                 void* sink, AvenHistoryVisit add) {
  if (cancel)
    *cancelled = true;
  if (invalid)
    return 0;
  const std::string trimmed(title, std::min<size_t>(2048, std::strlen(title)));
  add(sink, url, trimmed.c_str(), time);
  return 1;
}
"""

# Inject detached readers in place of OS access. Use the real picker callbacks,
# history reader and review loop, including the fallback into a database-only plan.
ADAPTERS = r"""
bool oversize = false, backup = false;
int backups = 0, payload = 0;
bool icons = false;
bool inventory = false;
int preference_reads = 0;
bool ImportFilePresent(const std::wstring& path) {
  if (path.ends_with(L"Preferences"))
    return inventory;
  return path.ends_with(L"clean.jsonlz4") ? backup : icons;
}
bool LocalBookmarkPath(const std::wstring& path, bool) {
  return backup || (inventory && path == L"Folder");
}
std::vector<uint8_t> ReadLocalImport(const std::wstring& path, size_t, bool& large) {
  if (path.ends_with(L"Preferences")) {
    assert(path == L"Folder\\Preferences" || path == L"Folder\\Secure Preferences");
    ++preference_reads;
    return {1};
  }
  if (path.ends_with(L"clean.jsonlz4"))
    ++backups;
  if (path.ends_with(L"Bookmarks") || path.ends_with(L"zen-sessions.jsonlz4") ||
      path.ends_with(L"Dia.md")) {
    large = oversize;
    if (!oversize)
      return {1};
  }
  return {};
}
bool reject_tree = false;
void* ReadGeckoBookmarks(auto&&...) { return reject_tree ? &payload : nullptr; }
bool ReadDiaProfiles(auto&&...) { return false; }
bool ReadBrowserFavicons(auto&&...) { return false; }
BookmarkRead ReadChromeBookmarks(auto&&...) {
  return {{}, L"Local bookmarks unavailable", true};
}
"""

CHECKS = r"""
int32_t Read(SourceVisits& visits) {
  return ReadHistoryDatabase(L"", false, Query, Validate, visits.review,
                             &visits, SourceVisits::Collect, cancelled);
}

void CheckSelection() {
  // Titles trimmed by Core still consume their full source size. The second
  // profile must stop at the combined decoded-text limit, not the output size.
  count = 1500;
  title_sql = "printf('%030720d', 0)";
  BrowserExtras batch;
  SourceVisits first, second, third;
  assert(batch.ReadHistory(L"", false, Query, Validate, first, cancelled));
  assert(!first.review.limited && first.rows.size() == 1500);
  batch.KeepHistory(std::move(first));
  assert(batch.decoded_bytes == 1500 * (30720 + 3));
  assert(batch.history_bytes == 1500 * (2048 + 3));
  assert(batch.ReadHistory(L"", true, Query, Validate, second, cancelled));
  assert(second.review.limited);
  batch.KeepHistory(std::move(second));
  assert(batch.visits == HistoryReview::kTextLimit / (30720 + 3));
  assert(batch.decoded_bytes == HistoryReview::kTextLimit);
  const int before = queries;
  assert(batch.ReadHistory(L"", false, Query, Validate, third, cancelled));
  assert(queries == before && third.review.limited && third.rows.empty());

  // An invalid-only profile never reaches KeepHistory. Its examined visits
  // still exhaust the row limit before the next selected database can open.
  title_sql = "'a'";
  count = 100001;
  invalid = true;
  BrowserExtras rejected;
  SourceVisits empty, blocked;
  assert(rejected.ReadHistory(L"", false, Query, Validate, empty, cancelled));
  assert(empty.review.limited && empty.rows.empty());
  assert(empty.filtered == 100000 && !blocked.filtered);
  assert(rejected.examined == 100000 && rejected.skipped == 100000);
  assert(rejected.decoded_bytes == 400000 && !rejected.history_bytes);
  invalid = false;
  count = 5;
  const int after = queries;
  assert(rejected.ReadHistory(L"", true, Query, Validate, blocked, cancelled));
  assert(queries == after && blocked.review.limited && blocked.rows.empty());

  // Back and retry start a fresh selection. A failed source contributes no
  // counts and a short output allowance still applies independently.
  BrowserExtras retry;
  SourceVisits failed, again;
  valid = false;
  assert(!retry.ReadHistory(L"", true, Query, Validate, failed, cancelled));
  assert(!retry.examined && !retry.decoded_bytes && !retry.history_bytes);
  valid = true;
  SourceVisits complete;
  assert(retry.ReadHistory(L"", true, Query, Validate, complete, cancelled));
  assert(!complete.review.limited && complete.rows.size() == 5);
  retry.KeepHistory(std::move(complete));
  assert(retry.visits == 5 && retry.decoded_bytes == 20);

  BrowserExtras near_full;
  near_full.history_bytes = HistoryReview::kTextLimit - 8;
  assert(near_full.ReadHistory(L"", true, Query, Validate, again, cancelled));
  assert(again.review.limited && again.rows.size() == 2);
  near_full.KeepHistory(std::move(again));
  assert(near_full.history_bytes == HistoryReview::kTextLimit);
  assert(near_full.examined == 3 && near_full.decoded_bytes == 12);
}

void CheckMixedResults() {
  count = 5;
  BookmarkImportCallbacks callbacks;
  callbacks.query = Query;
  callbacks.validate = Validate;
  callbacks.add = [](void** plan, int32_t format, const char*, const uint8_t*,
                     int32_t, const uint8_t*, int32_t, const uint8_t*, int32_t,
                     void* bookmarks) -> int32_t {
    if (bookmarks && reject_tree)
      return AVEN_BROWSER_LIMIT;
    if (format != AVEN_BROWSER_DATABASE_WITH_VISITS &&
        format != AVEN_BROWSER_CHROMIUM)
      return AVEN_BROWSER_INVALID;
    *plan = &payload;
    return AVEN_BROWSER_ADDED;
  };
  callbacks.release = [](void*) {};
  callbacks.source = [](void*, void* sink, AvenBrowserSource visit) -> int32_t {
    visit(sink, "Destination", "https://example.invalid/?private");
    return 1;
  };
  BrowserProfileSource dia{L"Dia", L"Dia.md", AVEN_BROWSER_DIA, {}};
  const auto check_dia_error = [&](const wchar_t* expected) {
    BrowserExtras failed;
    auto result = ReadBrowserProfiles(failed, false, {dia}, callbacks, cancelled);
    assert(!result.draft && result.message.find(expected) != std::wstring::npos);
  };
  oversize = false;
  check_dia_error(L"Unsupported Dia layout");
  oversize = true;
  check_dia_error(L"smaller Dia Markdown export");
  dia.path = L"Missing.md";
  check_dia_error(L"readable local copy");
  BrowserProfileSource profile{L"First", L"Bookmarks", AVEN_BROWSER_CHROMIUM,
                               L"Folder", true, true};
  oversize = true;
  BrowserExtras mixed;
  assert(ReadBrowserProfiles(mixed, true, {profile}, callbacks, cancelled).draft);
  assert(mixed.history.size() == 1 && mixed.visits == 5);
  assert(mixed.warnings.size() == 1 && mixed.warnings[0].find(L"16 MiB") != std::wstring::npos);
  assert(mixed.warnings[0].find(L"private") == std::wstring::npos);
  const auto& report = mixed.reports[0];
  assert(report.attached && report.eligible == 5 && report.pins < 0);
  assert(report.Summary(false).find(L"saved") == std::wstring::npos);
  mixed.RecordSave(mixed.history[0], {2, 1, 1, true, true});
  assert(mixed.warnings.size() == 2 && mixed.skipped_at_save == 1 && !mixed.skipped);
  const auto final = report.Summary(true);
  assert(final.find(L"2 confirmed saved of 5") != std::wstring::npos);
  assert(final.find(L"1 duplicate,") != std::wstring::npos);
  assert(final.find(L"1 skipped at save") != std::wstring::npos);
  assert(final.find(L"private") == std::wstring::npos);

  BrowserExtras chrome;
  profile.chrome_stores = AVEN_CHROME_LOCAL;
  assert(ReadBrowserProfiles(chrome, true, {profile}, callbacks, cancelled).draft);
  assert(chrome.warnings.size() == 1 && chrome.visits == 5);
  chrome.RecordSave(chrome.history[0], {0, 0, 5, true, false});
  assert(chrome.warnings.size() == 1 && chrome.duplicates == 5);
  assert(chrome.reports[0].Summary(true).find(L"0 confirmed saved of 5") != std::wstring::npos);

  profile.chrome_stores = 0;
  BrowserExtras denied;
  icons = true;
  valid = false;
  oversize = false;
  assert(ReadBrowserProfiles(denied, true, {profile}, callbacks, cancelled).draft);
  assert(denied.warnings.size() == 2 && denied.history.empty());
  assert(denied.warnings[1].find(L"site icons") != std::wstring::npos);
  icons = false;
  assert(denied.reports[0].eligible < 0 && denied.reports[0].Summary(true).empty());
  valid = true;

  // The default profile review does not read extension metadata, even if
  // present. A cancelled read, non-Chromium source or missing reader also
  // leaves it alone. Only the two opt-in preference inputs are consumed.
  inventory = true;
  BrowserExtras separate;
  auto sibling = profile;
  sibling.name = L"Second";
  sibling.has_history = false;
  assert(ReadBrowserProfiles(separate, true, {sibling, profile}, callbacks, cancelled).draft);
  assert(separate.reports.size() == 2 && separate.history.size() == 1);
  assert(separate.warnings.size() == 1 && separate.warnings[0].starts_with(L"Second"));
  separate.RecordSave(separate.history[0], {5, 0, 0, true, false});
  assert(separate.reports[0].saved < 0 && separate.reports[1].saved == 5);

  assert(preference_reads == 0);
  ExtensionListingReader reader(callbacks);
  ExtensionListings links;
  assert(!links.Read(&payload, profile, reader, cancelled));
  reader.choose = [](auto...) -> int32_t { return 1; };
  reader.read = [](void*, const uint8_t*, int32_t a, const uint8_t*, int32_t b,
                   void* sink, AvenExtensionListing emit) -> int32_t {
    assert(a == 1 && b == 1);
    emit(sink, 0, "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "Example", 0, 1);
    return 1;
  };
  *cancelled = true;
  assert(!links.Read(&payload, profile, reader, cancelled));
  *cancelled = false;
  auto other = profile;
  other.format = AVEN_BROWSER_DIA;
  assert(!links.Read(&payload, other, reader, cancelled));
  assert(!preference_reads && links.rows.empty());
  assert(links.Read(&payload, profile, reader, cancelled));
  assert(preference_reads == 2 && links.rows.size() == 1);
  assert(links.rows[0].source == L"First" && !links.rows[0].enabled && links.rows[0].eligible);
  inventory = false;

  BrowserExtras declined;
  callbacks.save_history = [](auto...) -> void* { return nullptr; };
  callbacks.history_status = [](void*) { return ImportHistoryStatus{}; };
  callbacks.close_history = [](void*) {};
  const auto before = queries;
  assert(ReadBrowserProfiles(declined, false, {profile}, callbacks, cancelled).draft);
  // The fixture has no optional summary export. Do not claim zero unsupported
  // when only the combined skip total is known. An explicit zero is meaningful.
  const Counts counts{1, 0, 1, 3};
  assert(!declined.unsupported_bookmarks);
  const auto legacy = counts.Summary(declined.unsupported_bookmarks);
  assert(legacy.ends_with(L"1 duplicate  ·  3 skipped"));
  assert(legacy.find(L"unsupported") == std::wstring::npos);
  assert(counts.Summary(0).ends_with(L"0 unsupported  ·  3 skipped"));
  assert(counts.Summary(1).ends_with(L"1 unsupported  ·  2 skipped"));
  assert(counts.Summary(counts.skipped, true).ends_with(L"3 unsupported"));
  assert(declined.warnings.empty() && queries == before);
  assert(declined.reports[0].Summary(true).find(L"Skipped by choice") != std::wstring::npos);

  BrowserExtras zen;
  profile.format = AVEN_BROWSER_ZEN;
  profile.path = L"zen-sessions.jsonlz4";
  profile.has_bookmarks = false;
  assert(ReadBrowserProfiles(zen, true, {profile}, callbacks, cancelled).draft);
  assert(zen.visits == 5 && zen.warnings.empty());
  zen.RecordSave(zen.history[0], {});
  assert(zen.warnings.size() == 1 && zen.reports[0].saved < 0);
  assert(zen.reports[0].Summary(true).find(L"unconfirmed") != std::wstring::npos);

  BrowserExtras oversized_tree;
  reject_tree = true;
  callbacks.close = [](void*) {};
  assert(ReadBrowserProfiles(oversized_tree, true, {profile}, callbacks, cancelled).draft);
  assert(oversized_tree.visits == 5 && oversized_tree.warnings.size() == 1);
  assert(oversized_tree.warnings[0].find(L"Zen bookmarks") != std::wstring::npos);
  reject_tree = false;

  BrowserExtras large;
  oversize = backup = profile.has_bookmarks = true;
  assert(ReadBrowserProfiles(large, true, {profile}, callbacks, cancelled).draft);
  assert(!backups && large.visits == 5 && large.warnings.size() == 1);
  oversize = backup = false;
}

int main() {
  BrowserProfileSource profile{};
  profile.format = AVEN_BROWSER_CHROMIUM;
  assert(!HistoryProfileFolder(profile));
  profile.directory = L"Selected";
  for (auto format : {AVEN_BROWSER_CHROMIUM, AVEN_BROWSER_OPERA, AVEN_BROWSER_ZEN}) {
    profile.format = format;
    assert(HistoryProfileFolder(profile));
  }
  // Returning to a Dia export preserves the folder used to read labels.
  profile.format = AVEN_BROWSER_DIA;
  assert(!HistoryProfileFolder(profile));
  profile.format = AVEN_BROWSER_ARC;
  assert(!HistoryProfileFolder(profile));
  assert(sqlite3_open(":memory:", &db) == SQLITE_OK);
  for (count = 99999; count <= 100001; ++count) {
    SourceVisits visits;
    assert(Read(visits) == 0);
    assert(visits.review.limited == (count > 100000));
    assert(visits.review.examined == std::min(count, 100000));
    assert(static_cast<int>(visits.rows.size()) == visits.review.examined);
    assert(visits.rows.front().micros == 199999);
    assert(visits.rows.back().micros == 200000 - visits.review.examined);
    SourceVisits::Collect(&visits, "url", "again", 199999);
    assert(visits.duplicates == 1);
  }
  count = 5;
  SourceVisits later;
  later.review.remaining = 2;
  assert(Read(later) == 0 && later.rows.size() == 2 && later.review.limited);
  SourceVisits wide;
  wide.review.capacity = 8;
  assert(Read(wide) == 0 && wide.rows.size() == 2 && wide.review.limited);
  SourceVisits normalized;
  normalized.output_capacity = 3;
  SourceVisits::Collect(&normalized, "url", "title", 1);
  assert(normalized.rows.empty() && normalized.review.limited);

  // Each error invalidates the entire detached sink, including any prefix.
  SourceVisits stopped;
  cancel = true;
  assert(Read(stopped) == -3);
  cancel = false;
  *cancelled = false;
  SourceVisits interrupted;
  sqlite3_progress_handler(db, 10, [](void*) { return 1; }, nullptr);
  assert(Read(interrupted) < 0);
  sqlite3_progress_handler(db, 0, nullptr, nullptr);
  SourceVisits changed;
  valid = false;
  changed.review.remaining = 1;
  assert(Read(changed) < 0);
  valid = true;
  SourceVisits reordered;
  rank = ", 6 - n";
  assert(Read(reordered) < 0);
  SourceVisits legacy;
  rank = "";
  legacy.review.remaining = 1;
  assert(Read(legacy) < 0);
  SourceVisits retry;
  rank = ", n";
  assert(Read(retry) == 0 && retry.rows.size() == 5 && !retry.review.limited);
  CheckSelection();
  CheckMixedResults();
  assert(sqlite3_close(db) == SQLITE_OK);
}
"""


class HistoryWindowTest(unittest.TestCase):
    def test_review_limits_interrupt_and_retry(self):
        compiler = os.getenv("CXX") or shutil.which("clang++") or shutil.which("g++")
        if not compiler:
            self.skipTest("Requires a C++ compiler")
        history = (WINDOWS / "WinUI/HistorySources.h").read_text()
        profiles = (WINDOWS / "WinUI/BrowserProfileSources.h").read_text()
        read = history[history.index("struct HistoryReview {") : history.index("}  // namespace aven::winui")]
        dia = (WINDOWS / "WinUI/DiaProfileSources.h").read_text()
        reader = dia[dia.index("template <typename Reader>") : dia.index("struct DiaProfileReader {")]
        sink = profiles[profiles.index("struct SourceVisits {") : profiles.index("}  // namespace aven::winui")]
        editor = (WINDOWS / "WinUI/BrowserImport.h").read_text()
        counts = editor[editor.index("struct Counts {") : editor.index("static void Configure(")]
        bridge = (WINDOWS / "chromium/settings_profiles_bridge.h").read_text()
        callbacks = bridge[bridge.index("struct ImportHistoryStatus {") : bridge.index("// Management requires")]
        bookmarks = (WINDOWS / "WinUI/BookmarkSources.h").read_text()
        result = bookmarks[
            bookmarks.index("struct BookmarkRead {") : bookmarks.index("inline winrt::handle OpenLocalImport")
        ]
        folder_check = profiles[
            profiles.index("struct BrowserProfileSource {") : profiles.index("struct BrowserSources {")
        ]
        with tempfile.TemporaryDirectory() as folder:
            source = Path(folder) / "test.cc"
            source.write_text(
                FIXTURE + callbacks + result + ADAPTERS + folder_check + read + reader + sink + counts + CHECKS
            )
            binary = source.with_suffix("")
            include = WINDOWS.parent / "desktop/prototype"
            subprocess.run(
                [compiler, "-std=c++20", "-I", include, source, "-lsqlite3", "-o", binary],
                check=True,
            )
            subprocess.run([binary], check=True)


if __name__ == "__main__":
    unittest.main()
