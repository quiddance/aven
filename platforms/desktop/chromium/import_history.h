#ifndef AVEN_DESKTOP_CHROMIUM_IMPORT_HISTORY_H_
#define AVEN_DESKTOP_CHROMIUM_IMPORT_HISTORY_H_

#include <algorithm>
#include <cstdint>
#include <functional>
#include <set>
#include <utility>
#include <vector>

#include "base/time/time.h"
#include "components/history/core/browser/history_backend.h"
#include "components/history/core/browser/history_database.h"
#include "components/history/core/browser/history_types.h"

namespace aven {

struct HistoryImportResult {
  int32_t saved = 0;
  int32_t skipped = 0;
  int32_t duplicates = 0;
  bool error = false;
};

enum class HistoryImportOrder { kNewestFirst, kSource };

// Run on the selected profile's history sequence. Callers supply validated,
// distinct (URL, time) pairs. Review retains only eligible rows. Saving checks
// them again in case visits were added or expired since review.
inline HistoryImportResult ImportHistory(
    history::HistoryBackend* backend,
    history::HistoryDatabase* database,
    history::URLRows& rows,
    bool save,
    HistoryImportOrder order = HistoryImportOrder::kNewestFirst) {
  if (!backend || !database)
    return {.error = true};

  std::vector<base::Time> times;
  times.reserve(rows.size());
  for (const auto& row : rows)
    times.push_back(row.last_visit());
  std::ranges::sort(times);
  times.erase(std::unique(times.begin(), times.end()), times.end());

  std::set<std::pair<history::URLID, base::Time>> existing;
  const auto read = [&] {
    history::VisitVector visits;
    if (!database->GetVisitsForTimes(times, &visits))
      return false;
    existing.clear();
    for (const auto& visit : visits)
      existing.emplace(visit.url_id, visit.visit_time);
    return true;
  };
  const auto present = [&](const history::URLRow& row) {
    return existing.contains(
        {database->GetRowForURL(row.url(), nullptr), row.last_visit()});
  };
  if (!read())
    return {.error = true};

  HistoryImportResult result;
  std::erase_if(rows, [&](const history::URLRow& row) {
    if (backend->IsExpiredVisitTime(row.last_visit())) {
      ++result.skipped;
      return true;
    }
    if (!present(row))
      return false;
    ++result.duplicates;
    return true;
  });
  if (!save || rows.empty())
    return result;

  // Chromium takes the first row's metadata for a new URL.
  if (order == HistoryImportOrder::kNewestFirst)
    std::ranges::sort(rows, std::greater<>(), &history::URLRow::last_visit);
  backend->AddPagesWithDetails(rows, history::SOURCE_OS_MIGRATION_IMPORTED);
  if (!read()) {
    result.error = true;
    return result;
  }
  // A successful query may still show only part of the batch. Return the
  // verified count so each client can present its existing partial-save policy.
  result.saved = static_cast<int32_t>(std::ranges::count_if(rows, present));
  return result;
}

}  // namespace aven

#endif  // AVEN_DESKTOP_CHROMIUM_IMPORT_HISTORY_H_
