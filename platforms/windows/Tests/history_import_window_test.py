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
#include <set>
#include <string>
#include <vector>
#include "history_import_core_bridge.h"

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
        sink = profiles[
            profiles.index("struct SourceVisits {") : profiles.index("inline BookmarkRead ReadBrowserProfiles(")
        ]
        bridge = (WINDOWS.parent / "desktop/prototype/profile_settings_core_bridge.h").read_text()
        formats = bridge[bridge.index("enum AvenBrowserFormat {") : bridge.index("typedef void (*AvenBrowserSpace)")]
        folder_check = profiles[
            profiles.index("struct BrowserProfileSource {") : profiles.index("struct BrowserSources {")
        ]
        with tempfile.TemporaryDirectory() as folder:
            source = Path(folder) / "test.cc"
            source.write_text(FIXTURE + formats + folder_check + read + sink + CHECKS)
            binary = source.with_suffix("")
            include = WINDOWS.parent / "desktop/prototype"
            subprocess.run(
                [compiler, "-std=c++20", "-I", include, source, "-lsqlite3", "-o", binary],
                check=True,
            )
            subprocess.run([binary], check=True)


if __name__ == "__main__":
    unittest.main()
