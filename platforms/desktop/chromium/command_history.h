#ifndef AVEN_DESKTOP_CHROMIUM_COMMAND_HISTORY_H_
#define AVEN_DESKTOP_CHROMIUM_COMMAND_HISTORY_H_

#include <set>
#include <string>
#include <vector>

#include "components/history/core/browser/history_backend.h"
#include "components/history/core/browser/history_database.h"
#include "components/history/core/browser/history_types.h"
#include "url/gurl.h"

namespace aven {

// Read both sources on the same profile's history sequence. Chromium Top Sites
// only suggests candidates. Each one needs a visible visit for that exact URL,
// and ranking uses the URL's own count rather than a site-wide segment total.
inline bool QueryCommandHistory(history::HistoryBackend* backend,
                                history::HistoryDatabase* db,
                                const std::u16string& query,
                                bool counted,
                                std::vector<history::URLResult>& rows) {
  rows.clear();
  if (!backend || !db)
    return false;
  history::QueryOptions options;
  options.max_count = counted ? 512 : 20;
  options.matching_algorithm =
      query_parser::MatchingAlgorithm::ALWAYS_PREFIX_SEARCH;
  options.policy_for_404_visits = history::VisitQuery404sPolicy::kExclude404s;
  const bool frequent = counted && query.empty();
  std::set<GURL> seen;
  for (const auto& match : backend->QueryHistory(query, options)) {
    if (match.hidden())
      continue;
    if (frequent)
      seen.insert(match.url());
    rows.push_back(match);
  }
  if (!frequent)
    return true;

  options.max_count = 1;
  for (const auto& site : backend->QueryMostVisitedURLs(64)) {
    if (!seen.insert(site.url).second)
      continue;
    history::URLRow row;
    if (!db->GetRowForURL(site.url, &row) || row.hidden())
      continue;
    history::VisitVector visits;
    db->GetVisibleVisitsForURL(row.id(), options, &visits);
    if (visits.empty())
      continue;
    rows.emplace_back(row);
    rows.back().set_visit_time(visits.front().visit_time);
  }
  return true;
}

}  // namespace aven

#endif  // AVEN_DESKTOP_CHROMIUM_COMMAND_HISTORY_H_
