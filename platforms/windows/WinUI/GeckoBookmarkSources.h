#ifndef AVEN_WINDOWS_WINUI_GECKO_BOOKMARK_SOURCES_H_
#define AVEN_WINDOWS_WINUI_GECKO_BOOKMARK_SOURCES_H_

#include "HistorySources.h"
#include "../../desktop/prototype/gecko_bookmark_core_bridge.h"

namespace aven::winui {

// Both reads and conversion complete synchronously on the import worker.
// On success the caller owns a regular aven_core_bookmark_close handle.
inline void* ReadGeckoBookmarks(
    const std::wstring& path,
    decltype(&aven_core_gecko_bookmark_import) parse,
    const std::shared_ptr<std::atomic_bool>& cancelled,
    int32_t& status) {
  status = -1;
  if (!parse || !cancelled)
    return nullptr;
  ClosedImportDatabase database(path, cancelled);
  status = database.Open();
  if (status != 0)
    return nullptr;
  if (!database.HasTables({"moz_places", "moz_bookmarks"})) {
    status = cancelled->load() ? -3 : -1;
    return nullptr;
  }
  struct Source {
    ClosedImportDatabase& database;
    const std::atomic_bool& cancelled;
  } source{database, *cancelled};
  const auto read = [](void* context, const char* sql, void* rows,
                       AvenGeckoBookmarkAdd append) -> int32_t {
    const auto& input = *static_cast<Source*>(context);
    auto statement = input.database.Prepare(sql);
    if (!statement)
      return input.cancelled.load() ? -3 : -1;
    auto* row = statement.get();
    int step;
    while ((step = sqlite3_step(row)) == SQLITE_ROW) {
      if (input.cancelled.load())
        return -3;
      if (sqlite3_column_type(row, 0) != SQLITE_INTEGER ||
          sqlite3_column_type(row, 1) != SQLITE_INTEGER)
        return -1;
      // Null URL denotes a folder. Do not silently turn a malformed or
      // truncated bookmark into a folder or accept a prefix as a root GUID.
      const char* fields[3]{};
      for (int index = 0; index < 3; ++index) {
        const int column = index + 2;
        const int type = sqlite3_column_type(row, column);
        if (type == SQLITE_NULL)
          continue;
        if (type != SQLITE_TEXT)
          return -1;
        const auto* text =
            reinterpret_cast<const char*>(sqlite3_column_text(row, column));
        const int size = sqlite3_column_bytes(row, column);
        if (size > 32768)
          return -2;
        if (!text || std::memchr(text, 0, size))
          return -1;
        fields[index] = text;
      }
      const int32_t result =
          append(rows, sqlite3_column_int64(row, 0),
                 sqlite3_column_int64(row, 1), fields[0], fields[1], fields[2]);
      if (result != 1)
        return result;
    }
    if (input.cancelled.load())
      return -3;
    return step == SQLITE_DONE && input.database.Valid() ? 1 : -1;
  };
  return parse(&source, read, &status);
}

}  // namespace aven::winui
#endif
