#ifndef AVEN_DESKTOP_DOWNLOAD_INDEX_H_
#define AVEN_DESKTOP_DOWNLOAD_INDEX_H_

#include <algorithm>
#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

#include "base/callback_list.h"
#include "base/functional/callback.h"
#include "base/functional/callback_helpers.h"
#include "build/build_config.h"

#if BUILDFLAG(IS_WIN)
#include "aven_desktop/download_file.h"
#include <shlobj.h>
#include <wrl/client.h>
#endif

class Profile;

namespace base {
class FilePath;
}

namespace aven {

#if BUILDFLAG(IS_WIN)
class WindowsVault;
#endif
class DesktopDownloadIndex {
 public:
  DesktopDownloadIndex(const base::FilePath& executable_directory,
                       const base::FilePath& profile_directory);
  ~DesktopDownloadIndex();

  DesktopDownloadIndex(const DesktopDownloadIndex&) = delete;
  DesktopDownloadIndex& operator=(const DesktopDownloadIndex&) = delete;

  struct Cursor {
    std::string guid;
    double started;
  };
  struct CompletedRow {
    std::string guid, name, host;
    double started;
  };
  struct CompletedPage {
    int32_t status;
    std::vector<CompletedRow> rows;
    std::optional<Cursor> next;
  };
  struct LibraryFilter {
    std::vector<std::string> profiles;
    std::string profile, query, kind = "all";
    int32_t state = -1;
    bool media = false;

    bool IncludesProfile(const std::string& id) const {
      return !id.empty() &&
             std::binary_search(profiles.begin(), profiles.end(), id);
    }

    // Callers supply the same repository and a current, sorted set of
    // authorized profiles. Only the query is shared, never the facets.
    bool SharesQueryWith(const LibraryFilter& other) const {
      return !media && !other.media && !profiles.empty() &&
             profiles == other.profiles && profile == other.profile &&
             kind == other.kind && state == other.state &&
             (profile.empty() || IncludesProfile(profile));
    }
  };
  // A mounted editor remembers the Downloads type when switching to Media.
  // Only send a type accepted by DownloadKind.visible(mediaOnly:) to a read.
  struct LibrarySelection : LibraryFilter {
    std::string media_kind;

    static bool IsMediaKind(std::string_view value) {
      return value == "image" || value == "video" || value == "audio";
    }

    std::string_view EffectiveKind() const {
      if (!media)
        return kind;
      const std::string_view selected = media_kind.empty() ? kind : media_kind;
      return IsMediaKind(selected) ? selected : "all";
    }

    bool SetKind(const std::string& value) {
      if (value != "all" && !IsMediaKind(value) &&
          (media ||
           (value != "document" && value != "archive" && value != "other")))
        return false;
      if (media) {
        media_kind = value;
      } else {
        kind = value;
        media_kind.clear();
      }
      return true;
    }

    bool MatchesKind(std::string_view value) const {
      const auto selected = EffectiveKind();
      return (!media || IsMediaKind(value)) &&
             (selected == "all" || selected == value);
    }

    LibraryFilter ForRead() const {
      LibraryFilter result = *this;
      result.kind = EffectiveKind();
      return result;
    }
  };
  struct LibraryRow {
    std::string profile, id, name, host, kind, mime, detail;
    double started = 0, progress = -1;
    int32_t state = 0;
    uint32_t flags = 0, actions = 0;
    // The display name can follow a rename. The native engine still reports
    // the original transfer name and path. Neither path crosses the UI ABI.
    std::string engine_name, engine_path;
    uint64_t drag_revision = 0;
  };
  struct LibraryPage {
    int32_t status;
    std::vector<LibraryRow> rows;
    std::optional<Cursor> next;
  };
  void ReadLibrary(LibraryFilter filter,
                   std::optional<Cursor> before,
                   base::OnceCallback<void(LibraryPage)> done);
  void RemoveLibraryRecord(std::string profile,
                           std::string id,
                           base::OnceCallback<void(bool)> done);
  bool ready() const;
  bool library_ready() const;
  base::CallbackListSubscription ObserveReadiness(base::RepeatingClosure ready);
  base::CallbackListSubscription ObserveLibrary(
      base::RepeatingCallback<void(const std::string&)> changed);
  base::CallbackListSubscription ObserveCompleted(
      base::RepeatingCallback<void(const std::string&)> committed);
  void ReadCompleted(std::string profile,
                     std::string query,
                     std::optional<Cursor> before,
                     base::OnceCallback<void(CompletedPage)> done);
#if BUILDFLAG(IS_WIN)
  uint64_t DragRevision() const;
  bool DragCurrent(const std::string& profile,
                   const std::string& id,
                   uint64_t revision) const;
  struct ReleaseShellItem {
    using pointer = PIDLIST_ABSOLUTE;
    void operator()(pointer item) const { CoTaskMemFree(item); }
  };
  struct RevealResult {
    base::ScopedClosureRunner private_access;
    bool unavailable = false;
    windows::InspectedDownloadPath file;
    std::unique_ptr<ITEMIDLIST, ReleaseShellItem> item;
  };
  struct LibraryFileResult {
    bool renamed = false;
    bool unavailable = false;
    std::string path, mime, identity;
    // Stream owns the verified leaf and ancestor handles through final Release.
    Microsoft::WRL::ComPtr<IStream> stream;
    std::unique_ptr<ITEMIDLIST, ReleaseShellItem> item;
  };
  void OpenLibraryFile(std::string profile,
                       std::string id,
                       std::string expected_path,
                       std::string expected_name,
                       double expected_started,
                       base::OnceCallback<void(LibraryFileResult)> done,
                       bool preview_only = false);
  // Session-private callers supply engine-authenticated paths and retain only
  // an in-memory identity. This worker never constructs or accesses an index.
  static void OpenSessionLibraryFile(
      std::string path,
      std::string identity,
      base::OnceCallback<void(LibraryFileResult)> done,
      std::shared_ptr<WindowsVault> vault = nullptr,
      base::OnceClosure private_access = {});
  void SetPrivateFileRetainer(
      base::RepeatingCallback<base::OnceClosure(const std::string&)> retain);
  void CheckCompletedFile(std::string profile,
                          std::string guid,
                          double started,
                          std::filesystem::path path,
                          base::OnceCallback<void(RevealResult)> done);
#endif

  // The caller has registered this exact regular profile in the Swift
  // Workspace and validated its native path.
  void Observe(std::string profile_id, Profile* profile);
#if BUILDFLAG(IS_WIN)
  void ObservePrivate(std::string profile_id,
                      Profile* profile,
                      std::shared_ptr<WindowsVault> vault,
                      base::OnceCallback<void(bool)> done);
  void PreparePrivate(std::string profile_id,
                      std::shared_ptr<WindowsVault> vault,
                      bool migrate,
                      base::OnceCallback<void(bool)> done);
  void RetirePrivateSource(std::string profile_id,
                           std::shared_ptr<WindowsVault> vault,
                           base::OnceCallback<void(bool)> done);
  void RebindPrivateRemoval(std::string profile_id,
                            std::shared_ptr<WindowsVault> vault,
                            base::OnceCallback<void(int32_t)> done);
  void DenyProtectedProfiles(std::vector<std::string> profiles);
  // Core ordinary commit and provider completion proof are required. Enqueued
  // before any ordinary observations on the same database sequence.
  void CommitOrdinaryProfile(std::string profile_id);
  // Only after exact owned-process exit, stored NT-root absence and Core
  // retirement; closed does not claim durability. Retry rows remain in RAM.
  void DetachPrivateUnavailable(std::string profile_id,
                                std::shared_ptr<WindowsVault> vault,
                                base::OnceCallback<void(bool, bool)> done);
  void DetachPrivate(std::string profile_id,
                     base::OnceCallback<void(bool)> done);
#endif

 private:
  class State;
  std::unique_ptr<State> state_;
#if BUILDFLAG(IS_WIN)
  base::RepeatingCallback<base::OnceClosure(const std::string&)>
      retain_private_;
#endif
};

}  // namespace aven

#endif  // AVEN_DESKTOP_DOWNLOAD_INDEX_H_
