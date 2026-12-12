#ifndef AVEN_DESKTOP_PROTOTYPE_DOWNLOADS_H_
#define AVEN_DESKTOP_PROTOTYPE_DOWNLOADS_H_

#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

#include "aven_core_bridge.h"

namespace aven::desktop {

struct DownloadUpdate {
  uint64_t transfer_id;
  std::string_view profile_id;
  std::string_view name = {};
  std::string_view path = {};
  std::string_view source = {};
  std::string_view mime = {};
  AvenCoreDownloadState state = AVEN_DOWNLOAD_RUNNING;
  int64_t received = 0;
  int64_t total = 0;
  int64_t speed = 0;
  bool paused = false;
  bool can_resume = false;
  bool blocked = false;
};

struct DownloadRow {
  uint64_t transfer_id;
  std::string profile_id;
  std::string name;
  AvenCoreDownloadState state;
  std::string status;
  int64_t received;
  int64_t total;
  int64_t speed;
  bool paused;
  bool can_resume;
  bool blocked;
  std::optional<double> progress;
  bool can_pause;
  bool can_cancel;
  bool can_resume_now;
};

class Downloads {
 public:
  explicit operator bool() const { return static_cast<bool>(handle_); }

  bool Update(const DownloadUpdate& update) {
    for (auto value : {update.profile_id, update.name, update.path,
                       update.source, update.mime}) {
      if (value.find('\0') != value.npos)
        return false;
    }
    const uint32_t flags = (update.paused ? AVEN_DOWNLOAD_PAUSED : 0) |
                           (update.can_resume ? AVEN_DOWNLOAD_CAN_RESUME : 0) |
                           (update.blocked ? AVEN_DOWNLOAD_BLOCKED : 0);
    return aven_core_downloads_update(handle_.get(), update.transfer_id,
                                      std::string(update.profile_id).c_str(),
                                      std::string(update.name).c_str(),
                                      std::string(update.path).c_str(),
                                      std::string(update.source).c_str(),
                                      std::string(update.mime).c_str(),
                                      update.state, update.received,
                                      update.total, update.speed, flags) != 0;
  }

  std::vector<DownloadRow> rows(std::string_view profile_id = {}) const {
    std::vector<DownloadRow> rows;
    if (profile_id.find('\0') != profile_id.npos)
      return rows;
    aven_core_downloads_visit(
        handle_.get(), std::string(profile_id).c_str(), &rows,
        [](void* context, uint64_t transfer_id, const char* profile_id,
           const char* name, int32_t state, const char* status,
           int64_t received, int64_t total, int64_t speed, uint32_t flags,
           double progress) {
          static_cast<std::vector<DownloadRow>*>(context)->push_back(
              {transfer_id, profile_id, name,
               static_cast<AvenCoreDownloadState>(state), status, received,
               total, speed, (flags & AVEN_DOWNLOAD_PAUSED) != 0,
               (flags & AVEN_DOWNLOAD_CAN_RESUME) != 0,
               (flags & AVEN_DOWNLOAD_BLOCKED) != 0, KnownProgress(progress),
               (flags & AVEN_DOWNLOAD_CAN_PAUSE) != 0,
               (flags & AVEN_DOWNLOAD_CAN_CANCEL) != 0,
               (flags & AVEN_DOWNLOAD_CAN_RESUME_NOW) != 0});
        });
    return rows;
  }

  std::optional<double> overall_progress(
      std::string_view profile_id = {}) const {
    if (profile_id.find('\0') != profile_id.npos)
      return std::nullopt;
    return KnownProgress(aven_core_downloads_overall_progress(
        handle_.get(), std::string(profile_id).c_str()));
  }

 private:
  static std::optional<double> KnownProgress(double progress) {
    return progress < 0 ? std::nullopt : std::optional<double>(progress);
  }

  std::unique_ptr<void, decltype(&aven_core_downloads_close)> handle_{
      aven_core_downloads_open(), aven_core_downloads_close};
};

}  // namespace aven::desktop

#endif  // AVEN_DESKTOP_PROTOTYPE_DOWNLOADS_H_
