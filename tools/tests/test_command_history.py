"""Synthetic Chromium history inputs for the shared command bar query."""

import unittest
from pathlib import Path

from platforms.windows.Tests import links_settings_test
from tools import engine, release_plan

HEADER = Path("platforms/desktop/chromium/command_history.h")


class CommandHistoryTests(unittest.TestCase):
    def test_shared_header_is_a_native_mac_input(self):
        self.assertIn(HEADER, engine.SHARED_EMBEDDER_FILES)
        self.assertIn(HEADER.as_posix(), release_plan.MAC.native)

    def test_frequent_candidates_must_have_their_own_visible_visits(self):
        includes = [
            "components/history/core/browser/" + name + ".h"
            for name in ("history_backend", "history_database", "history_types")
        ]
        links_settings_test.LinksSettingsTests.compile_run(
            self,
            r"""
#include <cassert>
#include <string>
#include <vector>

using GURL = int;
namespace query_parser { enum class MatchingAlgorithm { OTHER, ALWAYS_PREFIX_SEARCH }; }
namespace history {
enum class VisitQuery404sPolicy { OTHER, kExclude404s };
struct QueryOptions {
  int max_count = 0;
  query_parser::MatchingAlgorithm matching_algorithm = {};
  VisitQuery404sPolicy policy_for_404_visits = {};
};
struct URLRow {
  int key = 0, count = 0;
  int id() const { return key; }
  int url() const { return key; }
  bool hidden() const { return key == 2; }
};
struct URLResult : URLRow {
  explicit URLResult(URLRow row) : URLRow(row) {}
  int time = 0;
  void set_visit_time(int value) { time = value; }
};
struct Visit { int visit_time; };
using VisitVector = std::vector<Visit>;
struct HistoryDatabase {
  bool GetRowForURL(int key, URLRow* out) {
    *out = URLRow{key, 17};
    return key != 3;
  }
  bool GetVisibleVisitsForURL(int key, QueryOptions options, VisitVector* out) {
    assert(options.max_count == 1);
    assert(options.policy_for_404_visits == VisitQuery404sPolicy::kExclude404s);
    assert(key == 4 || key == 5);
    if (key == 5) out->push_back({123});
    return false;  // No more results, even if we did return one visit.
  }
};
struct Site { int url; };
struct HistoryBackend {
  int cap = 0, top = 0;
  std::vector<URLResult> QueryHistory(const std::u16string&, QueryOptions options) {
    cap = options.max_count;
    assert(options.policy_for_404_visits == VisitQuery404sPolicy::kExclude404s);
    assert(options.matching_algorithm == query_parser::MatchingAlgorithm::ALWAYS_PREFIX_SEARCH);
    return {URLResult({1, 9}), URLResult({2, 99})};
  }
  std::vector<Site> QueryMostVisitedURLs(int limit) {
    top = limit;
    return {{1}, {2}, {3}, {4}, {5}, {5}};
  }
};
}  // namespace history

#include "platforms/desktop/chromium/command_history.h"
int main() {
  std::vector<history::URLResult> rows;
  history::HistoryDatabase db;
  history::HistoryBackend backend;
  assert(aven::QueryCommandHistory(&backend, &db, u"", true, rows));
  assert(backend.cap == 512 && backend.top == 64);
  assert(rows.size() == 2 && rows[0].count == 9);
  const auto& extra = rows[1];
  assert(extra.id() == 5 && extra.count == 17 && extra.time == 123);
  backend = {};
  assert(aven::QueryCommandHistory(&backend, &db, u"ex", true, rows));
  assert(backend.cap == 512 && backend.top == 0 && rows.size() == 1);
  assert(aven::QueryCommandHistory(&backend, &db, u"", false, rows));
  assert(backend.cap == 20 && backend.top == 0 && rows.size() == 1);
  assert(!aven::QueryCommandHistory(&backend, nullptr, u"", true, rows));
  assert(rows.empty());
}
""",
            dict.fromkeys([*includes, "url/gurl.h"], ""),
        )

    def test_only_current_loaded_regular_profile_can_finish(self):
        source = Path("platforms/desktop/chromium/desktop.cc").read_text()
        check = links_settings_test.method(source, "  bool CanReadHistory(")
        links_settings_test.LinksSettingsTests.compile_run(
            self,
            r"""
#include <cassert>
#include <string>
struct Profile {
  bool off_record = false;
  bool IsOffTheRecord() const { return off_record; }
};
struct Desktop {
  Profile* loaded;
  bool accessible = true;
  Profile* LoadedProfile(const std::string& id) const {
    return id == "work" ? loaded : nullptr;
  }
  bool IsWorkspaceProfileAccessible(const std::string&) const { return accessible; }
};
struct Session {
  Desktop* desktop_;
  CHECK_HISTORY
};
int main() {
  Profile work, replacement;
  Desktop desktop{&work};
  Session session{&desktop};
  assert(session.CanReadHistory("work", &work));
  assert(!session.CanReadHistory("other", &work));
  assert(!session.CanReadHistory("work", nullptr));
  desktop.accessible = false;
  assert(!session.CanReadHistory("work", &work));
  desktop.accessible = true;
  work.off_record = true;
  assert(!session.CanReadHistory("work", &work));
  desktop.loaded = &replacement;
  work.off_record = false;
  assert(!session.CanReadHistory("work", &work));
  assert(session.CanReadHistory("work", &replacement));
}
""".replace("CHECK_HISTORY", check),
        )
