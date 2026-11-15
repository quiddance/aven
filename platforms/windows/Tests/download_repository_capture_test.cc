#include <windows.h>
#include <winsqlite/winsqlite3.h>

#include <charconv>
#include <cwchar>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <memory>
#include <string_view>

#include "../prototype/download_repository.h"

namespace {

using aven::windows::DownloadFileState;
using aven::windows::DownloadUtf8;
using aven::windows::InspectDownloadPath;

int HoldWriter(const std::filesystem::path& path,
               const std::filesystem::path& ready,
               const std::filesystem::path& release) {
  sqlite3* raw = nullptr;
  const auto status = sqlite3_open_v2(DownloadUtf8(path).c_str(), &raw,
                                      SQLITE_OPEN_READWRITE, nullptr);
  const std::unique_ptr<sqlite3, decltype(&sqlite3_close)> db(raw,
                                                              sqlite3_close);
  if (status != SQLITE_OK || sqlite3_exec(db.get(), "BEGIN IMMEDIATE", nullptr,
                                          nullptr, nullptr) != SQLITE_OK) {
    return 1;
  }
  {
    std::ofstream signal(ready);
    if (!(signal << "locked\n"))
      return 1;
  }
  for (int step = 0; step < 300 && !std::filesystem::exists(release); ++step)
    Sleep(50);
  return std::filesystem::exists(release) &&
                 sqlite3_exec(db.get(), "ROLLBACK", nullptr, nullptr,
                              nullptr) == SQLITE_OK
             ? 0
             : 1;
}

int ListCompleted(AvenDownloadRepositoryHandle repository,
                  const char* profile) {
  return aven_download_repository_visit(
      repository, profile, nullptr, nullptr, 1, 0, 0, nullptr, 80, nullptr,
      [](void*, const char* profile, const char* guid, const char*,
         const char* host, const char*, double, int64_t received, int64_t,
         int64_t, int32_t state, uint32_t) {
        std::cout << profile << ' ' << guid << ' ' << host << ' ' << received
                  << ' ' << state << '\n';
      });
}

int CheckFile(AvenDownloadRepositoryHandle repository,
              const char* profile,
              const std::filesystem::path& path) {
  const auto dir = DownloadUtf8(path.parent_path().filename());
  if (dir.size() != 38 || dir.front() != '{' || dir.back() != '}')
    return 2;
  const auto guid = dir.substr(1, 36);
  const auto file = InspectDownloadPath(path, false);
  const bool present = file.state == DownloadFileState::kPresent;
  const auto observation = present ? AVEN_DOWNLOAD_REPOSITORY_FILE_PRESENT
                           : file.state == DownloadFileState::kMissing
                               ? AVEN_DOWNLOAD_REPOSITORY_FILE_MISSING
                               : AVEN_DOWNLOAD_REPOSITORY_FILE_UNVERIFIED;
  const auto candidate = DownloadUtf8(present ? file.canonical_path : path);
  int32_t reveal = 0;
  const auto status = aven_download_repository_check_completed_file(
      repository, profile, guid.c_str(), candidate.c_str(), observation,
      present ? file.identity.c_str() : nullptr, &reveal);
  std::cout << "state=" << static_cast<int>(file.state) << " status=" << status
            << " reveal=" << reveal << '\n';
  return 0;
}

int SeedDownloadGroups(AvenDownloadRepositoryHandle repository,
                       const char* profile,
                       const std::filesystem::path& database,
                       std::string_view yesterday,
                       std::string_view older) {
  const auto root = database.parent_path().parent_path();
  const auto downloads = root / L"Downloads";
  const auto directory = InspectDownloadPath(downloads, true);
  if (!root.filename().native().starts_with(L"aven-e2e-") ||
      directory.state != DownloadFileState::kPresent) {
    return 2;
  }
  const auto parse = [](std::string_view value) {
    int64_t timestamp = 0;
    const auto* end = value.data() + value.size();
    const auto result = std::from_chars(value.data(), end, timestamp);
    return result.ec == std::errc() && result.ptr == end && timestamp > 0 &&
                   timestamp <= 253402300758LL
               ? timestamp
               : 0;
  };
  const auto newest_anchor = parse(yesterday);
  const auto older_anchor = parse(older);
  if (!older_anchor || newest_anchor <= older_anchor)
    return 2;

  for (int index = 1; index <= 42; ++index) {
    wchar_t directory_name[39];
    swprintf_s(directory_name, L"{D2000000-0000-0000-0000-%012d}", index);
    const auto folder = downloads / directory_name;
    if (!std::filesystem::create_directory(folder))
      return 1;
    wchar_t filename[20];
    swprintf_s(filename, L"group-%02d.txt", index);
    const bool older_row = index == 42;
    const auto path = folder / (older_row ? L"older-date.txt" : filename);
    constexpr std::string_view payload = "Aven date group fixture\n";
    {
      std::ofstream output(path, std::ios::binary);
      output.write(payload.data(), payload.size());
      output.close();
      if (!output)
        return 1;
    }
    const auto file = InspectDownloadPath(path, false);
    if (file.state != DownloadFileState::kPresent)
      return 1;
    const auto guid = DownloadUtf8(std::wstring_view(directory_name + 1, 36));
    const auto name = DownloadUtf8(file.canonical_path.filename());
    const auto canonical_path = DownloadUtf8(file.canonical_path);
    const auto bytes = static_cast<int64_t>(payload.size());
    const AvenDownloadRepositorySnapshot snapshot{
        guid.c_str(),
        name.c_str(),
        canonical_path.c_str(),
        older_row ? "http://localhost/date-group"
                  : "http://127.0.0.1/date-group",
        "text/plain",
        "document",
        file.identity.c_str(),
        static_cast<double>(older_row ? older_anchor : newest_anchor + index),
        bytes,
        bytes,
        0,
        1,
        0};
    if (aven_download_repository_upsert(repository, profile, &snapshot, 1) !=
        AVEN_DOWNLOAD_REPOSITORY_OK) {
      return 1;
    }
  }
  return 0;
}

}  // namespace

int wmain(int argc, wchar_t** argv) {
  const auto command = argc > 1 ? std::wstring_view(argv[1]) : L"";
  if (command == L"lock" && argc == 5)
    return HoldWriter(argv[2], argv[3], argv[4]);
  if (command == L"identity" && argc == 3) {
    const auto file = InspectDownloadPath(argv[2], false);
    if (file.state != DownloadFileState::kPresent)
      return 1;
    std::cout << file.identity << '\n';
    return 0;
  }
  if ((command != L"list" || argc != 4) && (command != L"check" || argc != 5) &&
      (command != L"seed-groups" || argc != 6)) {
    return 2;
  }
  if (aven_download_repository_version() != 1 ||
      !std::filesystem::is_regular_file(argv[2]))
    return 2;
  int32_t status = -1;
  const auto db = DownloadUtf8(argv[2]);
  const std::unique_ptr<void, decltype(&aven_download_repository_close)>
      repository(aven_download_repository_open(db.c_str(), &status),
                 aven_download_repository_close);
  if (!repository || status != AVEN_DOWNLOAD_REPOSITORY_OK)
    return 1;
  const auto profile = DownloadUtf8(argv[3]);
  if (command == L"list")
    return ListCompleted(repository.get(), profile.c_str());
  if (command == L"seed-groups") {
    return SeedDownloadGroups(repository.get(), profile.c_str(), argv[2],
                              DownloadUtf8(argv[4]), DownloadUtf8(argv[5]));
  }
  return CheckFile(repository.get(), profile.c_str(), argv[4]);
}
