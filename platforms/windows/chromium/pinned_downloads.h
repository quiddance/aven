#ifndef AVEN_WINDOWS_CHROMIUM_PINNED_DOWNLOADS_H_
#define AVEN_WINDOWS_CHROMIUM_PINNED_DOWNLOADS_H_

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <map>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "aven_desktop/automatic_downloads.h"
#include "aven_desktop/aven_core_bridge.h"
#include "aven_desktop/desktop.h"
#include "aven_desktop/ui_bridge.h"
#include "base/functional/callback.h"
#include "base/functional/function_ref.h"
#include "base/location.h"
#include "base/logging.h"
#include "base/time/time.h"
#include "base/timer/timer.h"
#include "base/uuid.h"
#include "chrome/browser/profiles/profile.h"
#include "components/download/content/public/all_download_item_notifier.h"
#include "components/download/public/common/download_item.h"
#include "content/public/browser/download_manager.h"

namespace aven {

// A popup binds either one Swift-registered regular profile or one enrolled
// off-the-record private session. Action tokens refer only to its own rows.
class PinnedDownloads final
    : private download::AllDownloadItemNotifier::Observer {
 public:
  enum class Scope { kRegular, kPrivate };
  using Sink =
      base::FunctionRef<void(const DownloadDisplay*, size_t, size_t, double)>;

  explicit PinnedDownloads(base::RepeatingClosure refresh,
                           Scope scope = Scope::kRegular);
  ~PinnedDownloads() override;

  void SetStartCallback(
      base::RepeatingCallback<void(download::DownloadItem*)> callback) {
    started_ = std::move(callback);
  }
  bool SetProfile(Profile* profile);
  bool ready() const { return Manager() != nullptr; }
  void Publish(const UiApi& ui) { Publish(ui.downloads); }
  void Publish(Sink sink);
  using PublishRows =
      void (*)(void*, const DownloadDisplay*, size_t, size_t, double);
  void Publish(void* context, PublishRows publish) {
    Publish([&](const DownloadDisplay* rows, size_t count, size_t active,
                double progress) {
      publish(context, rows, count, active, progress);
    });
  }
  void Act(Profile* current, DownloadAction action, uint64_t token);
  download::DownloadItem* Openable(Profile* current, uint64_t token) const;
  void PublishRecent(Profile* current,
                     HWND owner,
                     uint64_t generation,
                     UpdateRecentDownloads update) const;

 private:
  using Item = download::DownloadItem;
  bool Allows(Profile* profile) const;
  static bool Includes(const Item& item);
  bool CanOpen(Item& item) const;
  static const wchar_t* Status(const Item& item);

  content::DownloadManager* Manager() const {
    return notifier_ ? notifier_->GetManager() : nullptr;
  }
  void SchedulePublish(content::DownloadManager* manager);
  void OnManagerInitialized(content::DownloadManager* manager) override;
  void OnManagerGoingDown(content::DownloadManager* manager) override;
  void OnDownloadCreated(content::DownloadManager* manager, Item*) override;
  void OnDownloadUpdated(content::DownloadManager* manager, Item*) override;
  void OnDownloadRemoved(content::DownloadManager* manager, Item*) override;
  void OnDownloadDestroyed(content::DownloadManager* manager, Item*) override;

  const Scope scope_;
  std::optional<download::AllDownloadItemNotifier> notifier_;
  std::map<std::string, uint64_t> visible_tokens_;
  std::map<std::string, std::pair<std::wstring, base::Time>> completed_files_;
  uint64_t next_token_ = 0;
  bool all_paused_ = false;
  base::RepeatingCallback<void(Item*)> started_;
  base::RepeatingClosure refresh_;
  base::OneShotTimer publish_timer_;
};

inline bool PinnedDownloads::Allows(Profile* profile) const {
  return scope_ == Scope::kPrivate ? IsPinnedPrivateBrowserContext(profile)
                                   : profile && profile->IsRegularProfile() &&
                                         !profile->IsOffTheRecord();
}

inline bool PinnedDownloads::SetProfile(Profile* profile) {
  content::DownloadManager* manager =
      Allows(profile) ? profile->GetDownloadManager() : nullptr;
  if (manager && manager->GetBrowserContext() != profile)
    manager = nullptr;
  if (manager == Manager())
    return false;
  publish_timer_.Stop();
  visible_tokens_.clear();
  completed_files_.clear();
  notifier_.reset();
  if (manager) {
    notifier_.emplace(
        manager,
        static_cast<download::AllDownloadItemNotifier::Observer*>(this));
    ApplyAutomaticDownloadDefault(profile, manager);
  }
  return true;
}

inline bool PinnedDownloads::Includes(const Item& item) {
  return !item.IsTransient() && !item.IsTemporary() &&
         !item.IsSavePackageDownload() && !item.IsDangerous() &&
         !item.IsInsecure() &&
         base::Uuid::ParseCaseInsensitive(item.GetGuid()).is_valid();
}

inline const wchar_t* PinnedDownloads::Status(const Item& item) {
  switch (item.GetState()) {
    case Item::IN_PROGRESS:
      return item.IsPaused() ? L"Paused" : L"Downloading";
    case Item::COMPLETE:
      return item.GetFileExternallyRemoved() ? L"File missing" : L"Completed";
    case Item::CANCELLED:
      return L"Cancelled";
    case Item::INTERRUPTED:
      return L"Interrupted";
    case Item::MAX_DOWNLOAD_STATE:
      return L"Status unavailable";
  }
  return L"Status unavailable";
}

inline void PinnedDownloads::Publish(Sink sink) {
  content::DownloadManager::DownloadVector items;
  if (auto* manager = Manager())
    manager->GetAllDownloads(&items);
  if (scope_ == Scope::kPrivate && VLOG_IS_ON(1)) {
    VLOG(1) << "Aven private downloads manager_ready=" << (Manager() != nullptr)
            << " raw_empty=" << items.empty();
    for (const auto& item : items) {
      if (!item) {
        VLOG(1) << "Aven private download null_item=1";
        continue;
      }
      VLOG(1) << "Aven private download state="
              << static_cast<int>(item->GetState())
              << " interrupt=" << static_cast<int>(item->GetLastReason())
              << " transient=" << item->IsTransient()
              << " temporary=" << item->IsTemporary()
              << " save_package=" << item->IsSavePackageDownload()
              << " dangerous=" << item->IsDangerous()
              << " insecure=" << item->IsInsecure() << " valid_guid="
              << base::Uuid::ParseCaseInsensitive(item->GetGuid()).is_valid();
    }
  }
  std::erase_if(items,
                [](const auto& item) { return !item || !Includes(*item); });
  constexpr size_t kRecentCount = 12;
  const size_t count = std::min(kRecentCount, items.size());
  const auto running = [](const Item& item) {
    return item.GetState() == Item::IN_PROGRESS;
  };
  std::partial_sort(items.begin(), items.begin() + count, items.end(),
                    [&](const auto& left, const auto& right) {
                      if (running(*left) != running(*right))
                        return running(*left);
                      return left->GetStartTime() > right->GetStartTime();
                    });
  // Count every eligible running item. Only the row list is truncated.
  std::vector<int64_t> received, totals;
  std::vector<uint8_t> paused;
  for (const auto& item : items) {
    if (!running(*item))
      continue;
    received.push_back(item->GetReceivedBytes());
    totals.push_back(item->GetTotalBytes());
    paused.push_back(item->IsPaused());
  }
  const HMODULE core = GetModuleHandleW(L"AvenCoreDesktopBridge.dll");
  const auto activity =
      core ? reinterpret_cast<decltype(&aven_core_downloads_activity)>(
                 GetProcAddress(core, "aven_core_downloads_activity"))
           : nullptr;
  int32_t all_paused = 0;
  const double progress =
      activity
          ? activity(static_cast<intptr_t>(received.size()), received.data(),
                     totals.data(), paused.data(), &all_paused)
          : -1;
  all_paused_ = all_paused != 0;

  std::vector<std::wstring> names;
  std::vector<DownloadDisplay> rows;
  std::map<std::string, uint64_t> current_tokens;
  decltype(completed_files_) files;
  names.reserve(count);
  rows.reserve(count);
  for (size_t i = 0; i < count; ++i) {
    const auto& item = *items[i];
    const auto name = item.GetFileNameToReportUser().BaseName().value();
    names.push_back(name.empty() ? L"Download" : name);
    const auto& guid = item.GetGuid();
    const auto previous = visible_tokens_.find(guid);
    // A path change can leave the displayed basename unchanged. Revoke the
    // old preview and action token before publishing a replacement binding.
    if (item.GetState() == Item::COMPLETE) {
      files.emplace(guid, std::pair{item.GetTargetFilePath().value(),
                                    item.GetStartTime()});
    }
    const auto prior = completed_files_.find(guid);
    const bool changed =
        prior != completed_files_.end() &&
        (!files.contains(guid) || prior->second != files.at(guid));
    const uint64_t token = changed || previous == visible_tokens_.end()
                               ? ++next_token_
                               : previous->second;
    current_tokens.emplace(guid, token);
    const bool active_item = running(item);
    const int percent = item.PercentComplete();
    rows.push_back({token, names.back().c_str(), Status(item),
                    percent < 0 ? -1 : std::clamp(percent, 0, 100) / 100.0,
                    active_item, active_item && !item.IsPaused(),
                    item.CanResume() && (!active_item || item.IsPaused()),
                    active_item});
  }
  completed_files_ = std::move(files);
  visible_tokens_ = std::move(current_tokens);
  sink(rows.data(), rows.size(), received.size(), progress);
}

inline bool PinnedDownloads::CanOpen(Item& item) const {
  // Chromium opens the full path. A checked target cannot authorize another
  // path, even when a transfer still reports the same basename and GUID.
  if (!Includes(item) || item.GetState() != Item::COMPLETE ||
      item.GetFileExternallyRemoved() || item.GetTargetFilePath().empty() ||
      item.GetFullPath() != item.GetTargetFilePath() || !item.CanOpenDownload())
    return false;
  // Only the private session has an in-memory identity for non-web sources.
  // A regular transfer must also pass the repository's identity check.
  const auto& source = item.GetURL();
  return scope_ == Scope::kPrivate ||
         (source.SchemeIsHTTPOrHTTPS() && !source.has_username() &&
          !source.has_password() && source.spec().size() <= 8192);
}

inline download::DownloadItem* PinnedDownloads::Openable(Profile* current,
                                                         uint64_t token) const {
  auto* manager = Manager();
  if (!Allows(current) || !manager || manager->GetBrowserContext() != current)
    return nullptr;
  const auto row = std::ranges::find(
      visible_tokens_, token, &std::pair<const std::string, uint64_t>::second);
  if (row == visible_tokens_.end())
    return nullptr;
  auto* item = manager->GetDownloadByGuid(row->first);
  return item && CanOpen(*item) ? item : nullptr;
}

inline void PinnedDownloads::PublishRecent(Profile* current,
                                           HWND owner,
                                           uint64_t generation,
                                           UpdateRecentDownloads update) const {
  std::vector<RecentDownload> rows;
  std::vector<std::string> hosts;
  hosts.reserve(visible_tokens_.size());
  auto* manager = Manager();
  if (Allows(current) && manager && manager->GetBrowserContext() == current) {
    for (const auto& [guid, token] : visible_tokens_) {
      auto* item = manager->GetDownloadByGuid(guid);
      if (!item || !Includes(*item) || item->GetState() != Item::COMPLETE ||
          item->GetFileExternallyRemoved())
        continue;
      hosts.emplace_back(item->GetURL().host());
      rows.push_back({token, item->GetStartTime().InSecondsFSinceUnixEpoch(),
                      hosts.back().c_str(), CanOpen(*item),
                      item->GetMimeType().starts_with("image/")});
    }
  }
  RecentDownloads snapshot;
  snapshot.rows = rows.data();
  snapshot.count = rows.size();
  snapshot.all_paused = all_paused_;
  update(owner, generation, &snapshot);
}

inline void PinnedDownloads::Act(Profile* current,
                                 DownloadAction action,
                                 uint64_t token) {
  auto* manager = Manager();
  if (!Allows(current) || !manager || manager->GetBrowserContext() != current) {
    return;
  }
  const auto row = std::ranges::find(
      visible_tokens_, token, &std::pair<const std::string, uint64_t>::second);
  if (row == visible_tokens_.end())
    return;
  auto* item = manager->GetDownloadByGuid(row->first);
  if (!item || !Includes(*item))
    return;
  const bool running = item->GetState() == Item::IN_PROGRESS;
  switch (action) {
    case DownloadAction::kInspect:
    case DownloadAction::kDrag:
    case DownloadAction::kVerify:
      return;  // Handled by WindowsWindow with an owner-scoped ticket.
    case DownloadAction::kOpen:
      if (CanOpen(*item))
        item->OpenDownload();
      return;
    case DownloadAction::kPause:
      if (running && !item->IsPaused())
        item->Pause();
      return;
    case DownloadAction::kResume:
      if (item->CanResume() && (!running || item->IsPaused()))
        item->Resume(true);
      return;
    case DownloadAction::kCancel:
      if (running)
        item->Cancel(true);
      return;
  }
}

inline void PinnedDownloads::SchedulePublish(
    content::DownloadManager* manager) {
  if (manager && manager == Manager() && !publish_timer_.IsRunning())
    publish_timer_.Start(FROM_HERE, base::Milliseconds(100), refresh_);
}

inline void PinnedDownloads::OnManagerInitialized(
    content::DownloadManager* manager) {
  SchedulePublish(manager);
}

inline void PinnedDownloads::OnManagerGoingDown(
    content::DownloadManager* manager) {
  visible_tokens_.clear();
  completed_files_.clear();
  SchedulePublish(manager);
}

inline void PinnedDownloads::OnDownloadCreated(
    content::DownloadManager* manager,
    Item* item) {
  SchedulePublish(manager);
  if (manager && manager == Manager() && started_ && item &&
      item->GetState() == Item::IN_PROGRESS && Includes(*item))
    started_.Run(item);
}

inline void PinnedDownloads::OnDownloadUpdated(
    content::DownloadManager* manager,
    Item*) {
  SchedulePublish(manager);
}

inline void PinnedDownloads::OnDownloadRemoved(
    content::DownloadManager* manager,
    Item*) {
  SchedulePublish(manager);
}

inline void PinnedDownloads::OnDownloadDestroyed(
    content::DownloadManager* manager,
    Item*) {
  SchedulePublish(manager);
}

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_PINNED_DOWNLOADS_H_
