#ifndef AVEN_CORE_SOURCES_AVENMEDIASCAN_MEDIA_SCAN_H_
#define AVEN_CORE_SOURCES_AVENMEDIASCAN_MEDIA_SCAN_H_

#include <stdbool.h>
#include <stddef.h>

// One zero-initialized budget per scan, shared across its authorized roots.
// Keep both reasons for truncation independent of per-source read errors.
typedef struct {
  size_t visited;
  bool entries_limited;
  bool files_limited;
} AvenMediaScanBudget;

// Also usable before opening another directory on platforms that enumerate
// an entire directory eagerly.
static inline bool AvenMediaScanHasRoom(AvenMediaScanBudget* budget) {
  if (budget->visited >= 50000) {
    budget->entries_limited = true;
    return false;
  }
  return true;
}

static inline bool AvenMediaScanVisit(AvenMediaScanBudget* budget) {
  if (!AvenMediaScanHasRoom(budget))
    return false;
  ++budget->visited;
  return true;
}

// Apply to the deduplicated list after sorting it by recency.
static inline size_t AvenMediaScanRetain(AvenMediaScanBudget* budget,
                                         size_t count) {
  budget->files_limited = count > 2000;
  return budget->files_limited ? 2000 : count;
}

#endif  // AVEN_CORE_SOURCES_AVENMEDIASCAN_MEDIA_SCAN_H_
