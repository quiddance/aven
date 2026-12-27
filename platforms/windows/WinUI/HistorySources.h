#ifndef AVEN_WINDOWS_WINUI_HISTORY_SOURCES_H_
#define AVEN_WINDOWS_WINUI_HISTORY_SOURCES_H_

#include <windows.h>
#include <winsqlite/winsqlite3.h>
#include <atomic>
#include <cstring>
#include <initializer_list>
#include <memory>
#include <string>
#include <utility>
#include <vector>

#include "BookmarkSources.h"
#include "../../desktop/prototype/history_import_core_bridge.h"

#pragma comment(lib, "winsqlite3.lib")

namespace aven::winui {

// The immutable SQLite connection ignores sidecars. Only use it while the
// selected local store is closed to writers and has no pending transaction.
// Keep its ancestors open without delete sharing until all statements retire.
class ClosedImportDatabase {
 public:
  using Statement = std::unique_ptr<sqlite3_stmt, decltype(&sqlite3_finalize)>;

  ClosedImportDatabase(const std::wstring& path,
                       const std::shared_ptr<std::atomic_bool>& cancelled)
      : path_(path), cancelled_(cancelled) {}
  ClosedImportDatabase(const ClosedImportDatabase&) = delete;
  ClosedImportDatabase& operator=(const ClosedImportDatabase&) = delete;

  int32_t Open() {
    if (Cancelled())
      return -3;
    // Refuse database imports on systems without trusted_schema control.
    if (sqlite3_libversion_number() < 3031000 || file_ ||
        !LocalBookmarkPath(path_))
      return -1;
    for (auto end = path_.find(L'\\', 3); end != std::wstring::npos;
         end = path_.find(L'\\', end + 1)) {
      if (Cancelled())
        return -3;
      winrt::handle directory(CreateFileW(
          path_.substr(0, end).c_str(), FILE_READ_ATTRIBUTES,
          FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING,
          FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
      BY_HANDLE_FILE_INFORMATION info{};
      if (!directory || !GetFileInformationByHandle(directory.get(), &info) ||
          !(info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) ||
          (info.dwFileAttributes &
           (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_OFFLINE)))
        return -1;
      directories_.push_back(std::move(directory));
    }
    file_ = winrt::handle(CreateFileW(path_.c_str(), GENERIC_READ,
                                      FILE_SHARE_READ, nullptr, OPEN_EXISTING,
                                      FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
    BY_HANDLE_FILE_INFORMATION info{};
    if (!file_ || GetFileType(file_.get()) != FILE_TYPE_DISK ||
        !GetFileInformationByHandle(file_.get(), &info) ||
        (info.dwFileAttributes &
         (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT |
          FILE_ATTRIBUTE_OFFLINE)))
      return -1;
    if (info.nFileSizeHigh || info.nFileSizeLow > 512u * 1024 * 1024)
      return -2;
    if (!info.nFileSizeLow || !Valid())
      return Cancelled() ? -3 : -1;

    sqlite3* handle = nullptr;
    const auto uri = Uri();
    const int status = sqlite3_open_v2(
        uri.c_str(), &handle,
        SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_PRIVATECACHE,
        nullptr);
    db_.reset(handle);
    if (status != SQLITE_OK || !handle ||
        sqlite3_db_readonly(handle, "main") != 1)
      return -1;
    sqlite3_limit(handle, SQLITE_LIMIT_LENGTH, 1024 * 1024);
    sqlite3_limit(handle, SQLITE_LIMIT_ATTACHED, 0);
    sqlite3_progress_handler(
        handle, 1000,
        [](void* context) -> int {
          auto& db = *static_cast<ClosedImportDatabase*>(context);
          return db.Cancelled() || --db.remaining_ <= 0;
        },
        this);
    if (sqlite3_exec(handle,
                     "PRAGMA query_only=ON; PRAGMA trusted_schema=OFF; "
                     "PRAGMA temp_store=MEMORY;",
                     nullptr, nullptr, nullptr) != SQLITE_OK ||
        !Valid())
      return Cancelled() ? -3 : -1;
    return 0;
  }

  Statement Prepare(const char* sql) const {
    sqlite3_stmt* statement = nullptr;
    if (!Cancelled() && db_ && sql &&
        sqlite3_prepare_v3(db_.get(), sql, -1, SQLITE_PREPARE_NO_VTAB,
                           &statement, nullptr) == SQLITE_OK &&
        statement && sqlite3_stmt_readonly(statement))
      return Statement(statement, sqlite3_finalize);
    sqlite3_finalize(statement);
    return Statement(nullptr, sqlite3_finalize);
  }

  bool HasTables(std::initializer_list<const char*> names) const {
    auto tables = Prepare(
        "SELECT 1 FROM sqlite_master WHERE type='table' "
        "AND name=?");
    if (!tables)
      return false;
    for (const auto* name : names) {
      if (sqlite3_reset(tables.get()) != SQLITE_OK ||
          sqlite3_bind_text(tables.get(), 1, name, -1, SQLITE_TRANSIENT) !=
              SQLITE_OK ||
          sqlite3_step(tables.get()) != SQLITE_ROW ||
          sqlite3_step(tables.get()) != SQLITE_DONE)
        return false;
    }
    return true;
  }

  bool Valid() const {
    if (Cancelled() || !file_ || !LocalBookmarkPath(path_))
      return false;
    std::wstring resolved(path_.size() + 5, L'\0');
    const auto length = GetFinalPathNameByHandleW(
        file_.get(), resolved.data(), static_cast<DWORD>(resolved.size()),
        FILE_NAME_NORMALIZED | VOLUME_NAME_DOS);
    if (length != path_.size() + 4 ||
        CompareStringOrdinal(resolved.c_str(), -1, (L"\\\\?\\" + path_).c_str(),
                             -1, TRUE) != CSTR_EQUAL)
      return false;
    for (const auto* suffix : {L"-wal", L"-journal", L"-shm"}) {
      WIN32_FILE_ATTRIBUTE_DATA data{};
      const auto sidecar = path_ + suffix;
      if (!GetFileAttributesExW(sidecar.c_str(), GetFileExInfoStandard,
                                &data)) {
        if (GetLastError() != ERROR_FILE_NOT_FOUND)
          return false;
      } else if ((data.dwFileAttributes &
                  (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_OFFLINE |
                   FILE_ATTRIBUTE_REPARSE_POINT)) ||
                 data.nFileSizeHigh || data.nFileSizeLow) {
        return false;
      }
    }
    return true;
  }

 private:
  bool Cancelled() const { return !cancelled_ || cancelled_->load(); }

  std::string Uri() const {
    std::string uri = "file:///";
    for (const char c : winrt::to_string(winrt::hstring(path_))) {
      switch (c) {
        case '\\':
          uri += '/';
          break;
        case '%':
          uri += "%25";
          break;
        case '?':
          uri += "%3F";
          break;
        case '#':
          uri += "%23";
          break;
        default:
          uri += c;
      }
    }
    return uri + "?immutable=1&mode=ro";
  }

  std::wstring path_;
  std::shared_ptr<std::atomic_bool> cancelled_;
  std::vector<winrt::handle> directories_;
  winrt::handle file_;
  int remaining_ = 20000;
  std::unique_ptr<sqlite3, decltype(&sqlite3_close)> db_{nullptr,
                                                         sqlite3_close};
};

// A source is reviewed against the selection space still available. Both
// decoded text and normalized output must fit before a visit can be kept.
struct HistoryReview {
  static constexpr size_t kTextLimit = 64 * 1024 * 1024;
  int32_t remaining = 100000;
  size_t capacity = kTextLimit;
  size_t decoded = 0;
  int32_t examined = 0;
  bool limited = false;
};

// Pass a detached, per-source sink. A negative result invalidates all rows
// from this source, including rows received before cancellation or an error.
// Success returns the number skipped before destination deduplication.
inline int32_t ReadHistoryDatabase(
    const std::wstring& path,
    bool gecko,
    decltype(&aven_core_history_import_query) query,
    decltype(&aven_core_history_import_visit) validate,
    HistoryReview& review,
    void* sink,
    AvenHistoryVisit add,
    const std::shared_ptr<std::atomic_bool>& cancelled) {
  if (!query || !validate || !add)
    return -1;
  ClosedImportDatabase source(path, cancelled);
  const auto opened = source.Open();
  if (opened != 0)
    return opened;
  if (!(gecko ? source.HasTables({"moz_places", "moz_historyvisits"})
              : source.HasTables({"urls", "visits"})))
    return cancelled->load() ? -3 : -1;
  std::string sql;
  if (!query(gecko, &sql, [](void* context, const char* value) {
        *static_cast<std::string*>(context) = value;
      }))
    return -1;
  auto statement = source.Prepare(sql.c_str());
  if (!statement)
    return cancelled->load() ? -3 : -1;
  auto* row = statement.get();
  const auto text = [&](int column) -> const char* {
    if (review.limited || sqlite3_column_type(row, column) != SQLITE_TEXT)
      return nullptr;
    const auto length = static_cast<size_t>(sqlite3_column_bytes(row, column));
    if (length > review.capacity - review.decoded) {
      // Exhaust this selection, including for later profiles. Never retry
      // with the same leftover bytes once a field has exceeded them.
      review.decoded = review.capacity;
      review.limited = true;
      return nullptr;
    }
    review.decoded += length;
    const auto* data =
        reinterpret_cast<const char*>(sqlite3_column_text(row, column));
    if (!data || length > 32768 || std::memchr(data, 0, length))
      return nullptr;
    return data;
  };
  const bool ranked = sqlite3_column_count(row) == 4;
  int32_t skipped = 0;
  int step;
  while ((step = sqlite3_step(row)) == SQLITE_ROW) {
    if (cancelled->load())
      return -3;
    if (ranked && sqlite3_column_int(row, 3) != review.examined + 1)
      return -1;
    if (review.examined == review.remaining) {
      review.limited = true;
      break;
    }
    const auto* url = text(0);
    const auto* title =
        sqlite3_column_type(row, 1) == SQLITE_NULL ? "" : text(1);
    if (review.limited)
      break;
    if (!url || !title || sqlite3_column_type(row, 2) != SQLITE_INTEGER ||
        !validate(gecko, url, title, sqlite3_column_int64(row, 2), sink, add))
      ++skipped;
    ++review.examined;
    if (review.limited)
      break;
  }
  if (cancelled->load())
    return -3;
  // Older Core libraries return unranked triples. Never present an arbitrary
  // subset of such a result as the newest matching visits.
  if (review.limited && !ranked)
    return -2;
  return (step == SQLITE_DONE || review.limited) && source.Valid() ? skipped
                                                                   : -1;
}

}  // namespace aven::winui
#endif
