#include "aven_desktop/download_index.h"

#include <algorithm>
#include <map>
#include <optional>
#include <string_view>
#include <utility>
#include <vector>

#include "aven_desktop/aven_download_repository_bridge.h"
#include "base/files/file_path.h"
#include "base/files/file_util.h"
#include "base/functional/bind.h"
#include "base/logging.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/raw_ref.h"
#include "base/memory/weak_ptr.h"
#include "base/scoped_native_library.h"
#include "base/strings/string_util.h"
#include "base/task/thread_pool.h"
#include "base/threading/sequence_bound.h"
#include "base/timer/timer.h"
#include "base/uuid.h"
#include "build/build_config.h"
#include "chrome/browser/download/download_core_service.h"
#include "chrome/browser/download/download_core_service_factory.h"
#include "chrome/browser/history/history_service_factory.h"
#include "chrome/browser/profiles/profile.h"
#include "components/download/content/public/all_download_item_notifier.h"
#include "components/download/public/common/download_item.h"
#include "content/public/browser/download_manager.h"
#include "url/gurl.h"

#if BUILDFLAG(IS_WIN)
#include <windows.h>
#endif

namespace aven {
namespace {

constexpr char kAddonName[] = "AvenDownloadRepositoryBridge";
constexpr size_t kBatchLimit = 256;
constexpr auto kFlushInterval = base::Milliseconds(150);

struct Snapshot {
  std::string guid;
  std::string name;
  std::string path;
  std::string source;
  std::string mime;
  const char* kind;
  double started;
  int64_t received;
  int64_t total;
  int64_t speed;
  int32_t state;
  uint32_t flags;

  AvenDownloadRepositorySnapshot Borrow() const {
    return {guid.c_str(), name.c_str(), path.c_str(), source.c_str(),
            mime.c_str(), kind,         nullptr,      started,
            received,     total,        speed,        state,
            flags};
  }
};

const char* Kind(std::string_view mime) {
  if (mime.starts_with("image/"))
    return "image";
  if (mime.starts_with("video/"))
    return "video";
  if (mime.starts_with("audio/"))
    return "audio";
  if (mime.starts_with("text/") || mime == "application/pdf")
    return "document";
  if (mime == "application/zip" || mime == "application/gzip" ||
      mime == "application/x-tar") {
    return "archive";
  }
  return "other";
}

bool IsSafeIndexPath(const base::FilePath& path) {
  if (!path.IsAbsolute() || path.IsNetwork() || path.ReferencesParent() ||
      base::IsLink(path.DirName()) || !base::DirectoryExists(path.DirName())) {
    return false;
  }
  for (const auto& file :
       {path, base::FilePath(path.value() + FILE_PATH_LITERAL("-wal")),
        base::FilePath(path.value() + FILE_PATH_LITERAL("-shm")),
        base::FilePath(path.value() + FILE_PATH_LITERAL("-journal"))}) {
    if (base::IsLink(file) || base::DirectoryExists(file))
      return false;
  }
  return true;
}

int32_t StateFor(download::DownloadItem::DownloadState state) {
  switch (state) {
    case download::DownloadItem::IN_PROGRESS:
      return 0;
    case download::DownloadItem::COMPLETE:
      return 1;
    case download::DownloadItem::CANCELLED:
      return 2;
    case download::DownloadItem::INTERRUPTED:
      return 3;
    case download::DownloadItem::MAX_DOWNLOAD_STATE:
      return -1;
  }
  return -1;
}

template <auto Function>
decltype(Function) Symbol(const base::ScopedNativeLibrary& addon,
                          const char* name) {
  return reinterpret_cast<decltype(Function)>(addon.GetFunctionPointer(name));
}

class Backend {
 public:
  Backend(const base::FilePath& directory, const base::FilePath& profile) {
    const auto db_path = profile.AppendASCII("AvenDownloads.sqlite");
    const auto addon_path =
        directory.AppendASCII(base::GetNativeLibraryName(kAddonName));
    if (!IsSafeIndexPath(db_path) || base::IsLink(addon_path)) {
      LOG(ERROR) << "Aven Downloads index location is unavailable";
      return;
    }
#if BUILDFLAG(IS_WIN)
    addon_ = base::ScopedNativeLibrary(::LoadLibraryExW(
        addon_path.value().c_str(), nullptr,
        LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32));
#else
    addon_ = base::ScopedNativeLibrary(addon_path);
#endif
    if (!addon_.is_valid()) {
      LOG(ERROR) << "Could not load the optional Aven Downloads index";
      return;
    }
    const auto version = Symbol<&aven_download_repository_version>(
        addon_, "aven_download_repository_version");
    const auto open = Symbol<&aven_download_repository_open>(
        addon_, "aven_download_repository_open");
    close_ = Symbol<&aven_download_repository_close>(
        addon_, "aven_download_repository_close");
    upsert_ = Symbol<&aven_download_repository_upsert>(
        addon_, "aven_download_repository_upsert");
    remove_ = Symbol<&aven_download_repository_remove>(
        addon_, "aven_download_repository_remove");
    const auto visit = Symbol<&aven_download_repository_visit>(
        addon_, "aven_download_repository_visit");
    if (!version || !open || !close_ || !upsert_ || !remove_ || !visit ||
        version() != 1) {
      LOG(ERROR) << "Aven Downloads index ABI is incompatible";
      return;
    }
    int32_t status = -1;
    handle_ = open(db_path.AsUTF8Unsafe().c_str(), &status);
    if (!handle_ || status != AVEN_DOWNLOAD_REPOSITORY_OK)
      LOG(ERROR) << "Could not open the Aven Downloads index";
  }

  ~Backend() {
    if (handle_)
      close_(handle_);
  }

  bool IsAvailable() const { return handle_ != nullptr; }

  using Change = std::pair<std::string, std::optional<Snapshot>>;

  void Write(std::string profile, std::vector<Change> changes) {
    if (!handle_)
      return;
    std::vector<AvenDownloadRepositorySnapshot> rows;
    rows.reserve(changes.size());
    for (const auto& [guid, snapshot] : changes) {
      if (snapshot) {
        rows.push_back(snapshot->Borrow());
      } else if (remove_(handle_, profile.c_str(), guid.c_str()) !=
                 AVEN_DOWNLOAD_REPOSITORY_OK) {
        LOG(ERROR) << "Could not remove an Aven Downloads index entry";
      }
    }
    if (rows.empty())
      return;
    const auto status = upsert_(handle_, profile.c_str(), rows.data(),
                                static_cast<uint32_t>(rows.size()));
    if (status == AVEN_DOWNLOAD_REPOSITORY_INVALID && rows.size() > 1) {
      // A rejected historical record can otherwise suppress valid completions.
      for (const auto& row : rows) {
        if (upsert_(handle_, profile.c_str(), &row, 1) !=
            AVEN_DOWNLOAD_REPOSITORY_OK) {
          LOG(ERROR) << "Could not update an Aven Downloads index entry";
        }
      }
    } else if (status != AVEN_DOWNLOAD_REPOSITORY_OK) {
      LOG(ERROR) << "Could not update the Aven Downloads index: " << status;
    }
  }

 private:
  base::ScopedNativeLibrary addon_;
  AvenDownloadRepositoryHandle handle_ = nullptr;
  decltype(&aven_download_repository_close) close_ = nullptr;
  decltype(&aven_download_repository_upsert) upsert_ = nullptr;
  decltype(&aven_download_repository_remove) remove_ = nullptr;
};

std::string DownloadGuid(download::DownloadItem* item) {
  const auto guid = base::Uuid::ParseCaseInsensitive(item->GetGuid());
  return guid.is_valid() ? base::ToUpperASCII(guid.AsLowercaseString()) : "";
}

bool Included(download::DownloadItem* item) {
  return !item->IsTransient() && !item->IsSavePackageDownload() &&
         !item->IsTemporary();
}

}  // namespace

class DesktopDownloadIndex::State {
 public:
  State(const base::FilePath& directory, const base::FilePath& profile)
      : backend_(base::ThreadPool::CreateSequencedTaskRunner(
                     {base::MayBlock(), base::TaskPriority::USER_VISIBLE,
                      base::TaskShutdownBehavior::BLOCK_SHUTDOWN}),
                 directory,
                 profile) {
    backend_.AsyncCall(&Backend::IsAvailable)
        .Then(base::BindOnce(&State::BackendReady, weak_.GetWeakPtr()));
  }

  ~State() {
    observers_.clear();
    flush_.Stop();
    while (!pending_.empty()) {
      auto [profile, changes] = TakeBatch();
      backend_.AsyncCall(&Backend::Write)
          .WithArgs(std::move(profile), std::move(changes));
    }
  }

  void Observe(std::string profile_id, Profile* profile) {
    if (!profile || !profile->IsRegularProfile() || profile->IsOffTheRecord() ||
        !base::Uuid::ParseCaseInsensitive(profile_id).is_valid() ||
        observers_.contains(profile_id)) {
      return;
    }
    if (!backend_ready_) {
      // Desktop retains registered profiles until this state detaches.
      waiting_profiles_.try_emplace(std::move(profile_id), profile);
      return;
    }
    if (!*backend_ready_ || !HistoryServiceFactory::GetForProfile(
                                profile, ServiceAccessType::EXPLICIT_ACCESS)) {
      return;
    }
    auto* service = DownloadCoreServiceFactory::GetForBrowserContext(profile);
    if (!service)
      return;
    auto* manager = profile->GetDownloadManager();
    if (!manager || manager->GetBrowserContext() != profile)
      return;
    auto watcher = std::make_unique<Observer>(*this, profile_id, manager);
    auto* registered = watcher.get();
    observers_.emplace(std::move(profile_id), std::move(watcher));
    registered->Start();
    service->InitializeHistory(
        DownloadCoreService::DownloadHistoryLoadTrigger::kDownloadsPage);
  }

 private:
  void BackendReady(bool available) {
    backend_ready_ = available;
    auto profiles = std::move(waiting_profiles_);
    for (const auto& [id, profile] : profiles)
      Observe(id, profile);
  }

  class Observer final : public download::AllDownloadItemNotifier::Observer {
   public:
    Observer(State& owner,
             std::string profile,
             content::DownloadManager* manager)
        : owner_(owner), profile_(std::move(profile)), manager_(manager) {}

    void Start() { notifier_.emplace(manager_, this); }

    void OnManagerInitialized(content::DownloadManager* manager) override {
      if (manager != manager_)
        return;
      content::DownloadManager::DownloadVector items;
      manager->GetAllDownloads(&items);
      for (auto& item : items)
        OnDownloadUpdated(manager, item.get());
    }

    void OnManagerGoingDown(content::DownloadManager* manager) override {
      if (manager == manager_) {
        manager_ = nullptr;
        owner_->Flush();
      }
    }

    void OnDownloadCreated(content::DownloadManager* manager,
                           download::DownloadItem* item) override {
      OnDownloadUpdated(manager, item);
    }

    void OnDownloadUpdated(content::DownloadManager* manager,
                           download::DownloadItem* item) override {
      if (manager && manager == manager_ && Included(item))
        owner_->Queue(profile_, item);
    }

    void OnDownloadRemoved(content::DownloadManager* manager,
                           download::DownloadItem* item) override {
      if (!manager || manager != manager_)
        return;
      auto guid = DownloadGuid(item);
      if (guid.empty())
        return;
      owner_->pending_.insert_or_assign({profile_, guid}, std::nullopt);
      owner_->ScheduleFlush();
    }

   private:
    const raw_ref<State> owner_;
    const std::string profile_;
    raw_ptr<content::DownloadManager> manager_;
    std::optional<download::AllDownloadItemNotifier> notifier_;
  };

  void Queue(const std::string& profile, download::DownloadItem* item) {
    auto guid = DownloadGuid(item);
    const auto& source = item->GetURL();
    const auto started = item->GetStartTime();
    const auto seconds = started.InSecondsFSinceUnixEpoch();
    const auto state = StateFor(item->GetState());
    if (guid.empty() || started.is_null() || seconds < 0 ||
        seconds > 253402300799 || state < 0 || !source.is_valid() ||
        !source.SchemeIsHTTPOrHTTPS() || source.has_username() ||
        source.has_password() || source.spec().size() > 8192) {
      return;
    }
    auto name = item->GetFileNameToReportUser().BaseName().AsUTF8Unsafe();
    if (name.empty() || name == "." || name == ".." || name.size() > 1024 ||
        name.find_first_of("/\\") != std::string::npos ||
        !base::IsStringUTF8(name)) {
      name = "Download";
    }
    const auto& native_path = item->GetTargetFilePath();
    const auto components = native_path.GetComponents();
    auto path =
        native_path.IsAbsolute() && !native_path.IsNetwork() &&
                !native_path.ReferencesParent() &&
                !std::ranges::contains(components, FILE_PATH_LITERAL("."))
            ? native_path.AsUTF8Unsafe()
            : std::string();
    if (path.size() > 8192 || !base::IsStringUTF8(path))
      path.clear();
    auto mime = item->GetMimeType();
    if (mime.size() > 255 || !base::IsStringUTF8(mime))
      mime.clear();
    const auto flags =
        (item->IsPaused() ? AVEN_DOWNLOAD_REPOSITORY_PAUSED : 0u) |
        (item->CanResume() ? AVEN_DOWNLOAD_REPOSITORY_CAN_RESUME : 0u) |
        (item->IsDangerous() || item->IsInsecure()
             ? AVEN_DOWNLOAD_REPOSITORY_BLOCKED
             : 0u);
    const char* kind = Kind(mime);
    pending_.insert_or_assign(
        {profile, guid},
        Snapshot{guid, std::move(name), std::move(path), source.spec(),
                 std::move(mime), kind, seconds,
                 std::max<int64_t>(0, item->GetReceivedBytes()),
                 std::max<int64_t>(-1, item->GetTotalBytes()),
                 std::max<int64_t>(0, item->CurrentSpeed()), state, flags});
    ScheduleFlush();
  }

  void ScheduleFlush() {
    if (writing_)
      return;
    if (pending_.size() >= kBatchLimit) {
      Flush();
    } else if (!flush_.IsRunning()) {
      flush_.Start(FROM_HERE, kFlushInterval, this, &State::Flush);
    }
  }

  auto TakeBatch() -> std::pair<std::string, std::vector<Backend::Change>> {
    auto profile = pending_.begin()->first.first;
    std::vector<Backend::Change> changes;
    for (auto next = pending_.begin(); next != pending_.end() &&
                                       next->first.first == profile &&
                                       changes.size() < kBatchLimit;) {
      changes.emplace_back(next->first.second, std::move(next->second));
      next = pending_.erase(next);
    }
    return {std::move(profile), std::move(changes)};
  }

  void Flush() {
    flush_.Stop();
    if (writing_ || pending_.empty())
      return;
    writing_ = true;
    auto [profile, changes] = TakeBatch();
    backend_.AsyncCall(&Backend::Write)
        .WithArgs(std::move(profile), std::move(changes))
        .Then(base::BindOnce(&State::WriteFinished, weak_.GetWeakPtr()));
  }

  void WriteFinished() {
    writing_ = false;
    Flush();
  }

  base::SequenceBound<Backend> backend_;
  std::optional<bool> backend_ready_;
  std::map<std::string, raw_ptr<Profile>> waiting_profiles_;
  std::map<std::string, std::unique_ptr<Observer>> observers_;
  std::map<std::pair<std::string, std::string>, std::optional<Snapshot>>
      pending_;
  base::OneShotTimer flush_;
  bool writing_ = false;
  base::WeakPtrFactory<State> weak_{this};
};

DesktopDownloadIndex::DesktopDownloadIndex(
    const base::FilePath& executable_directory,
    const base::FilePath& profile_directory)
    : state_(std::make_unique<State>(executable_directory, profile_directory)) {
}

DesktopDownloadIndex::~DesktopDownloadIndex() = default;

void DesktopDownloadIndex::Observe(std::string profile_id, Profile* profile) {
  state_->Observe(std::move(profile_id), profile);
}

}  // namespace aven
