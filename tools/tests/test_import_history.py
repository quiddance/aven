"""Exercise the shared history task with synthetic visits and no browser profile."""

import unittest
from pathlib import Path

from platforms.windows.Tests import links_settings_test
from tools import engine, release_plan


class ImportHistoryTests(unittest.TestCase):
    def test_mac_stages_and_tracks_shared_policy(self):
        header = Path("platforms/desktop/chromium/import_history.h")
        self.assertIn(header, engine.SHARED_EMBEDDER_FILES)
        self.assertIn(header.as_posix(), release_plan.MAC.native)

    def test_review_recheck_save_and_readback(self):
        links_settings_test.LinksSettingsTests.compile_run(
            self,
            r"""
#include <algorithm>
#include <cassert>
#include <vector>
namespace base { using Time = int; }
namespace history {
using URLID = int;
enum VisitSource { SOURCE_OS_MIGRATION_IMPORTED };
struct URLRow {
  int address, timestamp;
  int url() const { return address; }
  int last_visit() const { return timestamp; }
};
using URLRows = std::vector<URLRow>;
struct Visit { URLID url_id; base::Time visit_time; };
using VisitVector = std::vector<Visit>;
struct HistoryDatabase {
  VisitVector visits;
  int reads = 0, fail_on = 0;
  bool GetVisitsForTimes(const std::vector<base::Time>& times, VisitVector* out) {
    if (++reads == fail_on)
      return false;
    assert(std::ranges::is_sorted(times));
    assert(std::adjacent_find(times.begin(), times.end()) == times.end());
    for (const auto& visit : visits)
      if (std::ranges::binary_search(times, visit.visit_time))
        out->push_back(visit);
    return true;
  }
  URLID GetRowForURL(int address, void*) const { return address; }
};
struct HistoryBackend {
  HistoryDatabase db;
  URLRows written;
  bool drop_last = false;
  bool IsExpiredVisitTime(int time) const { return time < 10; }
  void AddPagesWithDetails(const URLRows& rows, VisitSource source) {
    assert(source == SOURCE_OS_MIGRATION_IMPORTED);
    assert(!rows.empty() && written.empty());
    written = rows;
    for (auto row : rows)
      db.visits.push_back({row.url(), row.last_visit()});
    if (drop_last)
      db.visits.pop_back();
  }
};
}  // namespace history

#include "platforms/desktop/chromium/import_history.h"
int main() {
  history::HistoryBackend backend;
  auto& db = backend.db;
  db.visits.push_back({1, 20});
  history::URLRows rows{{1, 20}, {2, 20}, {2, 30}, {3, 5}, {4, 20}};
  auto review = aven::ImportHistory(&backend, &db, rows, false);
  assert(!review.error && !review.saved && rows.size() == 3);
  assert(review.duplicates == 1 && review.skipped == 1 && backend.written.empty());
  db.visits.push_back({4, 20});
  auto saved = aven::ImportHistory(&backend, &db, rows, true);
  assert(!saved.error && saved.saved == 2 && saved.duplicates == 1 && !saved.skipped);
  assert(backend.written.size() == 2 && backend.written.front().last_visit() == 30);
  auto repeated = aven::ImportHistory(&backend, &db, rows, true);
  assert(!repeated.error && repeated.duplicates == 2 && !repeated.saved && rows.empty());

  history::HistoryBackend partial;
  partial.drop_last = true;
  rows = {{1, 10}, {1, 15}};
  auto counted = aven::ImportHistory(&partial, &partial.db, rows, true,
                                     aven::HistoryImportOrder::kSource);
  assert(!counted.error && counted.saved == 1 && partial.written.front().last_visit() == 10);

  assert(aven::ImportHistory(nullptr, &db, rows, true).error);
  assert(aven::ImportHistory(&backend, nullptr, rows, true).error);
  for (int fail : {1, 2}) {
    history::HistoryBackend failed;
    failed.db.fail_on = fail;
    auto result = aven::ImportHistory(&failed, &failed.db, rows, true);
    assert(result.error && !result.saved && failed.written.empty() == (fail == 1));
  }
}
""",
            {
                "base/time/time.h": "",
                "components/history/core/browser/history_backend.h": "",
                "components/history/core/browser/history_database.h": "",
                "components/history/core/browser/history_types.h": "",
            },
        )
