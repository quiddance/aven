#ifndef AVEN_WINDOWS_PROTOTYPE_DOWNLOAD_REPOSITORY_H_
#define AVEN_WINDOWS_PROTOTYPE_DOWNLOAD_REPOSITORY_H_

#include <windows.h>
#include <aclapi.h>
#include <process.h>
#include <shlobj.h>

#include <chrono>
#include <condition_variable>
#include <deque>
#include <filesystem>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <string_view>
#include <type_traits>
#include <utility>
#include <vector>

#include "../../../core/Sources/AvenDownloadRepositoryABI/aven_download_repository_bridge.h"
#include "download_file.h"
#include "download_path.h"

namespace aven::windows {

struct CompletedDownload {
  std::string profile, guid, source, mime;
  std::filesystem::path path;
  double started;
  int64_t received, total;
};

struct DownloadHistoryCursor {
  std::string guid;
  double started;

  bool operator==(const DownloadHistoryCursor&) const = default;
};

struct DownloadHistoryQuery {
  uint64_t presentation, serial;
  std::string profile, search;
  std::optional<DownloadHistoryCursor> before;

  bool operator==(const DownloadHistoryQuery&) const = default;
};

struct DownloadHistoryRow {
  std::string guid, name, host;
  double started;
};

struct DownloadHistoryPage {
  DownloadHistoryQuery query;
  std::vector<DownloadHistoryRow> rows;
  std::optional<DownloadHistoryCursor> next;
  int32_t status;
};

struct DownloadRevealRequest {
  uint64_t token;
  std::string profile, guid, name;
};

struct DownloadRevealResult {
  uint64_t token;
  bool unavailable = false;
  InspectedDownloadPath file;
  std::unique_ptr<std::remove_pointer_t<PIDLIST_ABSOLUTE>,
                  decltype(&CoTaskMemFree)>
      item{nullptr, CoTaskMemFree};
};

inline std::string DownloadUtf8(const std::filesystem::path& path) {
  const auto length =
      WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, path.c_str(), -1,
                          nullptr, 0, nullptr, nullptr);
  if (length <= 1)
    return {};
  std::string result(length, '\0');
  if (!WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, path.c_str(), -1,
                           result.data(), length, nullptr, nullptr)) {
    return {};
  }
  result.pop_back();
  return result;
}

class DownloadRepositoryWorker {
 public:
  static std::unique_ptr<DownloadRepositoryWorker> Start(
      const std::filesystem::path& root) {
    std::wstring executable(32768, L'\0');
    const auto length = GetModuleFileNameW(
        nullptr, executable.data(), static_cast<DWORD>(executable.size()));
    if (!length || length >= executable.size())
      return nullptr;
    executable.resize(length);
    const auto addon = std::filesystem::path(executable).parent_path() /
                       L"AvenDownloadRepositoryBridge.dll";
    if (GetFileAttributesW(addon.c_str()) == INVALID_FILE_ATTRIBUTES)
      return nullptr;
    auto worker = std::unique_ptr<DownloadRepositoryWorker>(
        new DownloadRepositoryWorker(root, addon));
    worker->thread_.reset(reinterpret_cast<HANDLE>(
        _beginthreadex(nullptr, 0, RunWorker, worker.get(), 0, nullptr)));
    if (!worker->thread_)
      return nullptr;
    return worker;
  }

  ~DownloadRepositoryWorker() {
    {
      const std::lock_guard lock(mutex_);
      stopping_ = true;
    }
    ready_.notify_one();
    if (thread_)
      WaitForSingleObject(thread_.get(), INFINITE);
  }

  void Capture(CompletedDownload snapshot) {
    {
      const std::lock_guard lock(mutex_);
      if (stopping_)
        return;
      pending_.push_back(std::move(snapshot));
    }
    ready_.notify_one();
  }

  bool HistoryAvailable() {
    const std::lock_guard lock(mutex_);
    return opened_;
  }

  bool ReadHistory(DownloadHistoryQuery query) {
    {
      const std::lock_guard lock(mutex_);
      if (!opened_ || stopping_)
        return false;
      history_serial_ = query.serial;
      history_query_ = std::move(query);
      history_page_.reset();
    }
    ready_.notify_one();
    return true;
  }

  void CancelHistory() {
    const std::lock_guard lock(mutex_);
    history_serial_ = 0;
    history_query_.reset();
    history_page_.reset();
  }

  std::optional<DownloadHistoryPage> TakeHistory() {
    const std::lock_guard lock(mutex_);
    return std::exchange(history_page_, std::nullopt);
  }

  bool ReadReveal(DownloadRevealRequest request) {
    {
      const std::lock_guard lock(mutex_);
      if (!opened_ || stopping_ || reveal_token_)
        return false;
      reveal_token_ = request.token;
      reveal_request_ = std::move(request);
    }
    ready_.notify_one();
    return true;
  }

  void CancelReveal() {
    const std::lock_guard lock(mutex_);
    reveal_token_ = 0;
    reveal_request_.reset();
    reveal_result_.reset();
  }

  std::optional<DownloadRevealResult> TakeReveal() {
    const std::lock_guard lock(mutex_);
    if (reveal_result_)
      reveal_token_ = 0;
    return std::exchange(reveal_result_, std::nullopt);
  }

 private:
  DownloadRepositoryWorker(std::filesystem::path root,
                           std::filesystem::path addon)
      : root_(std::move(root)), addon_(std::move(addon)) {}

  static unsigned __stdcall RunWorker(void* context) {
    auto& worker = *static_cast<DownloadRepositoryWorker*>(context);
    worker.Run(worker.root_, worker.addon_);
    const std::lock_guard lock(worker.mutex_);
    worker.stopping_ = true;
    worker.opened_ = false;
    worker.pending_.clear();
    worker.history_query_.reset();
    worker.history_page_.reset();
    worker.reveal_request_.reset();
    worker.reveal_result_.reset();
    return 0;
  }

  static bool PrivateDirectory(const std::filesystem::path& directory) {
    PACL acl = nullptr;
    PSECURITY_DESCRIPTOR descriptor = nullptr;
    auto owned = directory.native();
    const auto result = GetNamedSecurityInfoW(
        owned.data(), SE_FILE_OBJECT, DACL_SECURITY_INFORMATION, nullptr,
        nullptr, &acl, nullptr, &descriptor);
    std::unique_ptr<void, decltype(&LocalFree)> security(descriptor, LocalFree);
    SECURITY_DESCRIPTOR_CONTROL protection = 0;
    DWORD revision = 0;
    void* entry = nullptr;
    if (result != ERROR_SUCCESS || !acl || acl->AceCount != 1 ||
        !GetSecurityDescriptorControl(descriptor, &protection, &revision) ||
        !(protection & SE_DACL_PROTECTED) || !GetAce(acl, 0, &entry)) {
      return false;
    }
    const auto* ace = static_cast<const ACCESS_ALLOWED_ACE*>(entry);
    if (ace->Header.AceType != ACCESS_ALLOWED_ACE_TYPE ||
        ace->Mask != FILE_ALL_ACCESS ||
        ace->Header.AceFlags != (OBJECT_INHERIT_ACE | CONTAINER_INHERIT_ACE)) {
      return false;
    }
    HANDLE raw = nullptr;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &raw))
      return false;
    const DownloadFileHandle token(raw);
    DWORD bytes = 0;
    GetTokenInformation(token.get(), TokenUser, nullptr, 0, &bytes);
    std::vector<unsigned char> user(bytes);
    if (!bytes || !GetTokenInformation(token.get(), TokenUser, user.data(),
                                       bytes, &bytes)) {
      return false;
    }
    return EqualSid(const_cast<DWORD*>(&ace->SidStart),
                    reinterpret_cast<const TOKEN_USER*>(user.data())->User.Sid);
  }

  template <auto Function>
  static auto Symbol(HMODULE module, const char* name) {
    return reinterpret_cast<decltype(Function)>(GetProcAddress(module, name));
  }

  static const char* Kind(std::string_view mime) {
    if (mime.starts_with("image/"))
      return "image";
    if (mime.starts_with("audio/"))
      return "audio";
    if (mime.starts_with("video/"))
      return "video";
    if (mime.starts_with("text/") || mime == "application/pdf")
      return "document";
    return "other";
  }

  void VisitHistory(AvenDownloadRepositoryHandle repository,
                    decltype(&aven_download_repository_visit) visit,
                    DownloadHistoryQuery query) {
    constexpr int32_t kPageSize = 40;
    struct Projection {
      DownloadHistoryPage page;
      int32_t count = 0;
    } projection{{std::move(query), {}, {}, AVEN_DOWNLOAD_REPOSITORY_INVALID}};
    const auto& request = projection.page.query;
    projection.page.status = visit(
        repository, request.profile.c_str(), request.search.c_str(), nullptr, 1,
        0, request.before ? request.before->started : 0,
        request.before ? request.before->guid.c_str() : nullptr, kPageSize,
        &projection,
        [](void* context, const char* profile, const char* guid,
           const char* name, const char* host, const char*, double started,
           int64_t, int64_t, int64_t, int32_t state, uint32_t flags) {
          auto& result = *static_cast<Projection*>(context);
          if (result.page.query.profile != profile || state != 1)
            return;
          ++result.count;
          result.page.next = DownloadHistoryCursor{guid, started};
          if (!(flags & AVEN_DOWNLOAD_REPOSITORY_BLOCKED))
            result.page.rows.push_back({guid, name, host, started});
        });
    if (projection.count != kPageSize)
      projection.page.next.reset();

    const std::lock_guard lock(mutex_);
    if (!stopping_ && history_serial_ == request.serial)
      history_page_ = std::move(projection.page);
  }

  static DownloadRevealResult VerifyReveal(
      AvenDownloadRepositoryHandle repository,
      decltype(&aven_download_repository_check_completed_file) check,
      const std::filesystem::path& root,
      const DownloadRevealRequest& request) {
    DownloadRevealResult result{};
    result.token = request.token;
    if (request.guid.size() != 36 ||
        request.guid.find_first_not_of("0123456789ABCDEF-") !=
            request.guid.npos ||
        request.name.empty() || request.name.size() > 1024 ||
        request.name.find('\0') != request.name.npos) {
      return result;
    }
    const auto guid =
        L"{" + std::wstring(request.guid.begin(), request.guid.end()) + L"}";
    GUID id{};
    wchar_t canonical_guid[39];
    if (FAILED(CLSIDFromString(guid.c_str(), &id)) ||
        !StringFromGUID2(id, canonical_guid, 39)) {
      return result;
    }
    wchar_t name[1025];
    if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                             request.name.c_str(), -1, name, 1025)) {
      return result;
    }
    const std::wstring_view basename(name);
    // Reserved device names can gain a prefix after capture truncates to 180.
    if (DownloadFileName(basename) != basename &&
        !(basename.size() == 181 && basename.front() == L'_' &&
          DownloadFileName(basename.substr(1)) == basename)) {
      return result;
    }
    const auto path = root / L"Downloads" / canonical_guid / name;
    auto file = InspectDownloadPath(path, false);
    const bool present = file.state == DownloadFileState::kPresent;
    if (present ? file.canonical_path.filename().native() != basename
                : file.state != DownloadFileState::kMissing) {
      return result;
    }
    const auto native = DownloadUtf8(present ? file.canonical_path : path);
    int32_t can_reveal = 0;
    if (native.empty() || check(repository, request.profile.c_str(),
                                request.guid.c_str(), native.c_str(),
                                present ? AVEN_DOWNLOAD_REPOSITORY_FILE_PRESENT
                                        : AVEN_DOWNLOAD_REPOSITORY_FILE_MISSING,
                                present ? file.identity.c_str() : nullptr,
                                &can_reveal) != AVEN_DOWNLOAD_REPOSITORY_OK) {
      return result;
    }
    if (!can_reveal) {
      result.unavailable = true;
      return result;
    }
    if (!present || FAILED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED)))
      return result;
    PIDLIST_ABSOLUTE item = nullptr;
    const auto parsed = SHParseDisplayName(file.canonical_path.c_str(), nullptr,
                                           &item, 0, nullptr);
    result.item.reset(item);
    std::wstring shell_path(32768, L'\0');
    if (FAILED(parsed) || !item ||
        !SHGetPathFromIDListEx(item, shell_path.data(),
                               static_cast<DWORD>(shell_path.size()),
                               GPFIDL_DEFAULT) ||
        file.canonical_path.native() != shell_path.c_str()) {
      result.item.reset();
    } else {
      result.file = std::move(file);
    }
    CoUninitialize();
    return result;
  }

  void Run(const std::filesystem::path& root,
           const std::filesystem::path& addon) {
    const auto load_addon = [&]() -> HMODULE {
      const auto addon_file = InspectDownloadPath(addon, false);
      if (addon_file.state != DownloadFileState::kPresent)
        return nullptr;
      return LoadLibraryExW(
          addon.c_str(), nullptr,
          LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
    };
    const std::unique_ptr<std::remove_pointer_t<HMODULE>,
                          decltype(&FreeLibrary)>
        module(load_addon(), FreeLibrary);
    if (!module)
      return;
    const auto version = Symbol<&aven_download_repository_version>(
        module.get(), "aven_download_repository_version");
    const auto open = Symbol<&aven_download_repository_open>(
        module.get(), "aven_download_repository_open");
    const auto close = Symbol<&aven_download_repository_close>(
        module.get(), "aven_download_repository_close");
    const auto upsert = Symbol<&aven_download_repository_upsert>(
        module.get(), "aven_download_repository_upsert");
    const auto visit = Symbol<&aven_download_repository_visit>(
        module.get(), "aven_download_repository_visit");
    const auto check = Symbol<&aven_download_repository_check_completed_file>(
        module.get(), "aven_download_repository_check_completed_file");
    if (!version || version() != 1 || !open || !close || !upsert || !visit ||
        !check) {
      return;
    }

    int32_t status = -1;
    std::filesystem::path canonical_root;
    const auto open_repository = [&]() -> AvenDownloadRepositoryHandle {
      const auto app_root = InspectDownloadPath(root, true);
      if (app_root.state != DownloadFileState::kPresent)
        return nullptr;
      canonical_root = app_root.canonical_path;
      const auto directory = root / L"DownloadIndex";
      if (!IsDirectoryWithoutReparsePoint(directory))
        CreatePrivateDownloadDirectory(directory);
      const auto index = InspectDownloadPath(directory, true);
      if (index.state != DownloadFileState::kPresent ||
          !PrivateDirectory(directory))
        return nullptr;
      for (const auto* name :
           {L"AvenDownloads.sqlite", L"AvenDownloads.sqlite-wal",
            L"AvenDownloads.sqlite-shm", L"AvenDownloads.sqlite-journal"}) {
        const auto file = InspectDownloadPath(directory / name, false);
        if (file.state != DownloadFileState::kPresent &&
            file.state != DownloadFileState::kMissing)
          return nullptr;
      }
      const auto path = DownloadUtf8(directory / L"AvenDownloads.sqlite");
      return path.empty() ? nullptr : open(path.c_str(), &status);
    };
    const std::unique_ptr<void, decltype(close)> repository(open_repository(),
                                                            close);
    if (!repository || status != AVEN_DOWNLOAD_REPOSITORY_OK)
      return;
    {
      const std::lock_guard lock(mutex_);
      opened_ = true;
    }

    for (;;) {
      std::unique_lock lock(mutex_);
      ready_.wait(lock, [this] {
        return stopping_ || !pending_.empty() || history_query_ ||
               reveal_request_;
      });
      if (pending_.empty()) {
        if (stopping_)
          return;
        if (auto query = std::exchange(history_query_, std::nullopt)) {
          lock.unlock();
          VisitHistory(repository.get(), visit, std::move(*query));
        } else {
          const auto request = std::exchange(reveal_request_, std::nullopt);
          lock.unlock();
          auto result =
              VerifyReveal(repository.get(), check, canonical_root, *request);
          lock.lock();
          if (!stopping_ && reveal_token_ == result.token)
            reveal_result_ = std::move(result);
        }
        continue;
      }
      auto download = std::move(pending_.front());
      pending_.pop_front();
      lock.unlock();

      const auto allocated = (root / L"Downloads" /
                              std::filesystem::path("{" + download.guid + "}"))
                                 .lexically_normal();
      if (download.path.parent_path().lexically_normal() != allocated)
        continue;
      const auto file = InspectDownloadPath(download.path, false);
      if (file.state != DownloadFileState::kPresent)
        continue;
      const auto native_path = DownloadUtf8(file.canonical_path);
      const auto name = DownloadUtf8(file.canonical_path.filename());
      if (native_path.empty() || name.empty())
        continue;
      const AvenDownloadRepositorySnapshot row{download.guid.c_str(),
                                               name.c_str(),
                                               native_path.c_str(),
                                               download.source.c_str(),
                                               download.mime.c_str(),
                                               Kind(download.mime),
                                               file.identity.c_str(),
                                               download.started,
                                               download.received,
                                               download.total,
                                               0,
                                               1,
                                               0};
      auto saved = upsert(repository.get(), download.profile.c_str(), &row, 1);
      if (saved == AVEN_DOWNLOAD_REPOSITORY_BUSY ||
          saved == AVEN_DOWNLOAD_REPOSITORY_STORAGE) {
        lock.lock();
        if (ready_.wait_for(lock, std::chrono::milliseconds(200),
                            [this] { return stopping_; }))
          return;
        lock.unlock();
        saved = upsert(repository.get(), download.profile.c_str(), &row, 1);
      }
      if (saved != AVEN_DOWNLOAD_REPOSITORY_OK)
        OutputDebugStringW(L"Aven could not record a completed download.\n");
    }
  }

  std::mutex mutex_;
  std::condition_variable ready_;
  std::deque<CompletedDownload> pending_;
  uint64_t history_serial_ = 0;
  std::optional<DownloadHistoryQuery> history_query_;
  std::optional<DownloadHistoryPage> history_page_;
  uint64_t reveal_token_ = 0;
  std::optional<DownloadRevealRequest> reveal_request_;
  std::optional<DownloadRevealResult> reveal_result_;
  bool opened_ = false;
  bool stopping_ = false;
  const std::filesystem::path root_, addon_;
  DownloadFileHandle thread_;
};

}  // namespace aven::windows

#endif  // AVEN_WINDOWS_PROTOTYPE_DOWNLOAD_REPOSITORY_H_
