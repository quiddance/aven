#include <windows.h>
#include <winsqlite/winsqlite3.h>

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
  if ((command != L"list" || argc != 4) && (command != L"check" || argc != 5))
    return 2;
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
  return CheckFile(repository.get(), profile.c_str(), argv[4]);
}
