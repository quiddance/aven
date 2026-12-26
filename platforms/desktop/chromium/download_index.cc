#include "aven_desktop/download_index.h"

#include <algorithm>
#include <array>
#include <map>
#include <mutex>
#include <limits>
#include <optional>
#include <set>
#include <string_view>
#include <utility>
#include <vector>

#include "aven_desktop/aven_download_repository_bridge.h"
#if BUILDFLAG(IS_WIN)
#include "aven_desktop/automatic_downloads.h"
#include "aven_desktop/vault.h"
#endif
#include "base/check.h"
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
#include "base/task/single_thread_task_runner.h"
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
#include <wrl/implements.h>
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
  std::string identity;

  bool operator==(const Snapshot&) const = default;

  AvenDownloadRepositorySnapshot Borrow() const {
    return {guid.c_str(),
            name.c_str(),
            path.c_str(),
            source.c_str(),
            mime.c_str(),
            kind,
            identity.empty() ? nullptr : identity.c_str(),
            started,
            received,
            total,
            speed,
            state,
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

bool IsSafeIndexPath(const base::FilePath& path, bool admitted_parent = false) {
  if (!path.IsAbsolute() || path.IsNetwork() || path.ReferencesParent() ||
      (!admitted_parent && base::IsLink(path.DirName())) ||
      !base::DirectoryExists(path.DirName())) {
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

#if BUILDFLAG(IS_WIN)
windows::InspectedDownloadPath InspectIndexedFile(
    const std::shared_ptr<WindowsVault>& vault,
    std::filesystem::path path,
    bool directory) {
  if (vault) {
    path.make_preferred();
    const auto root = vault->profile_path().value();
    const auto& text = path.native();
    const bool exact = text.size() == root.size();
    if (text.size() >= root.size() &&
        CompareStringOrdinal(text.data(), static_cast<int>(root.size()),
                             root.data(), static_cast<int>(root.size()),
                             TRUE) == CSTR_EQUAL &&
        (exact || text[root.size()] == L'\\'))
      return vault->InspectFile(std::move(path), directory);
  }
  return windows::InspectDownloadPath(std::move(path), directory, true);
}

// Read-only stream over the already inspected file. Clones share its locked
// handles, never a pathname; serialized reads have independent seek positions.
class VerifiedDownloadStream final
    : public Microsoft::WRL::RuntimeClass<
          Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>,
          IStream,
          Microsoft::WRL::FtmBase> {
 public:
  struct File {
    // Release the root lease after every inspected handle has closed.
    base::ScopedClosureRunner private_access;
    windows::InspectedDownloadPath inspected;
    std::mutex mutex;
  };
  explicit VerifiedDownloadStream(std::shared_ptr<File> file,
                                  uint64_t position = 0)
      : file_(std::move(file)), position_(position) {}
  HRESULT STDMETHODCALLTYPE Read(void* data,
                                 ULONG count,
                                 ULONG* read) override {
    if (read)
      *read = 0;
    if (!data && count)
      return STG_E_INVALIDPOINTER;
    std::lock_guard lock(file_->mutex);
    LARGE_INTEGER offset;
    offset.QuadPart = static_cast<LONGLONG>(position_);
    DWORD actual = 0;
    const auto handle = file_->inspected.handles.back().get();
    if (!SetFilePointerEx(handle, offset, nullptr, FILE_BEGIN) ||
        !ReadFile(handle, data, count, &actual, nullptr))
      return HRESULT_FROM_WIN32(GetLastError());
    position_ += actual;
    if (read)
      *read = actual;
    return actual == count ? S_OK : S_FALSE;
  }
  HRESULT STDMETHODCALLTYPE Write(const void*, ULONG, ULONG*) override {
    return STG_E_ACCESSDENIED;
  }
  HRESULT STDMETHODCALLTYPE Seek(LARGE_INTEGER move,
                                 DWORD origin,
                                 ULARGE_INTEGER* result) override {
    std::lock_guard lock(file_->mutex);
    LARGE_INTEGER size{};
    if (!GetFileSizeEx(file_->inspected.handles.back().get(), &size))
      return HRESULT_FROM_WIN32(GetLastError());
    if (origin > STREAM_SEEK_END)
      return STG_E_INVALIDFUNCTION;
    const uint64_t start = origin == STREAM_SEEK_SET ? 0
                           : origin == STREAM_SEEK_CUR
                               ? position_
                               : static_cast<uint64_t>(size.QuadPart);
    if (move.QuadPart < 0) {
      const uint64_t distance =
          uint64_t{0} - static_cast<uint64_t>(move.QuadPart);
      if (distance > start)
        return STG_E_INVALIDFUNCTION;
      position_ = start - distance;
    } else {
      if (static_cast<uint64_t>(move.QuadPart) >
          static_cast<uint64_t>(std::numeric_limits<LONGLONG>::max()) - start)
        return STG_E_INVALIDFUNCTION;
      position_ = start + static_cast<uint64_t>(move.QuadPart);
    }
    if (result)
      result->QuadPart = position_;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE SetSize(ULARGE_INTEGER) override {
    return STG_E_ACCESSDENIED;
  }
  HRESULT STDMETHODCALLTYPE CopyTo(IStream* destination,
                                   ULARGE_INTEGER amount,
                                   ULARGE_INTEGER* read,
                                   ULARGE_INTEGER* written) override {
    if (read)
      read->QuadPart = 0;
    if (written)
      written->QuadPart = 0;
    if (!destination)
      return STG_E_INVALIDPOINTER;
    std::array<uint8_t, 65536> buffer;
    uint64_t remaining = amount.QuadPart;
    while (remaining) {
      ULONG count = 0;
      const HRESULT status =
          Read(buffer.data(),
               static_cast<ULONG>(std::min<uint64_t>(remaining, buffer.size())),
               &count);
      if (FAILED(status))
        return status;
      if (read)
        read->QuadPart += count;
      if (!count)
        return S_FALSE;
      ULONG copied = 0;
      const HRESULT output = destination->Write(buffer.data(), count, &copied);
      if (written)
        written->QuadPart += copied;
      if (FAILED(output))
        return output;
      if (copied != count)
        return STG_E_MEDIUMFULL;
      remaining -= count;
    }
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE Commit(DWORD) override { return S_OK; }
  HRESULT STDMETHODCALLTYPE Revert() override { return STG_E_ACCESSDENIED; }
  HRESULT STDMETHODCALLTYPE LockRegion(ULARGE_INTEGER,
                                       ULARGE_INTEGER,
                                       DWORD) override {
    return STG_E_INVALIDFUNCTION;
  }
  HRESULT STDMETHODCALLTYPE UnlockRegion(ULARGE_INTEGER,
                                         ULARGE_INTEGER,
                                         DWORD) override {
    return STG_E_INVALIDFUNCTION;
  }
  HRESULT STDMETHODCALLTYPE Stat(STATSTG* stat, DWORD) override {
    if (!stat)
      return STG_E_INVALIDPOINTER;
    std::lock_guard lock(file_->mutex);
    LARGE_INTEGER size{};
    if (!GetFileSizeEx(file_->inspected.handles.back().get(), &size))
      return HRESULT_FROM_WIN32(GetLastError());
    *stat = {};
    stat->type = STGTY_STREAM;
    stat->grfMode = STGM_READ;
    stat->cbSize.QuadPart = size.QuadPart;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE Clone(IStream** clone) override {
    if (!clone)
      return STG_E_INVALIDPOINTER;
    std::lock_guard lock(file_->mutex);
    auto stream =
        Microsoft::WRL::Make<VerifiedDownloadStream>(file_, position_);
    return stream ? stream.CopyTo(clone) : E_OUTOFMEMORY;
  }

 private:
  std::shared_ptr<File> file_;
  uint64_t position_;
};
DesktopDownloadIndex::LibraryFileResult FinishLibraryFile(
    windows::InspectedDownloadPath file,
    std::string mime,
    base::OnceClosure private_access = {}) {
  DesktopDownloadIndex::LibraryFileResult result;
  result.path = base::FilePath(file.canonical_path.native()).AsUTF8Unsafe();
  result.identity = file.identity;
  auto shared = std::make_shared<VerifiedDownloadStream::File>();
  shared->inspected = std::move(file);
  shared->private_access.ReplaceClosure(std::move(private_access));
  result.stream = Microsoft::WRL::Make<VerifiedDownloadStream>(shared);
  result.mime = std::move(mime);
  PIDLIST_ABSOLUTE item = nullptr;
  const auto parsed = SHParseDisplayName(
      shared->inspected.canonical_path.c_str(), nullptr, &item, 0, nullptr);
  result.item.reset(item);
  std::wstring shell_path(32768, L'\0');
  if (FAILED(parsed) || !item ||
      !SHGetPathFromIDListEx(item, shell_path.data(),
                             static_cast<DWORD>(shell_path.size()),
                             GPFIDL_DEFAULT) ||
      shared->inspected.canonical_path.native() != shell_path.c_str())
    result.item.reset();
  return result;
}

#endif

struct IndexWriteResult {
  bool committed = true;
  bool completed_changed = false;
  bool terminal_changed = false;
  // A missing sibling can fail the batch while verified records commit.
  std::set<std::string> verified = {};
  bool CommittedForDrag(const std::string& id) const {
    return committed || verified.contains(id);
  }
};

class Backend {
 public:
  using Change = std::pair<std::string, std::optional<Snapshot>>;
  Backend(const base::FilePath& directory, const base::FilePath& profile) {
#if BUILDFLAG(IS_WIN)
    user_data_ = profile.DirName();
#endif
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
    open_ = Symbol<&aven_download_repository_open>(
        addon_, "aven_download_repository_open");
    close_ = Symbol<&aven_download_repository_close>(
        addon_, "aven_download_repository_close");
    upsert_ = Symbol<&aven_download_repository_upsert>(
        addon_, "aven_download_repository_upsert");
    remove_ = Symbol<&aven_download_repository_remove>(
        addon_, "aven_download_repository_remove");
    visit_ = Symbol<&aven_download_repository_visit>(
        addon_, "aven_download_repository_visit");
    library_ = Symbol<&aven_download_repository_visit_library>(
        addon_, "aven_download_repository_visit_library");
    record_ = Symbol<&aven_download_repository_library_record>(
        addon_, "aven_download_repository_library_record");
    remove_library_ = Symbol<&aven_download_repository_remove_library_record>(
        addon_, "aven_download_repository_remove_library_record");
    check_library_ = Symbol<&aven_download_repository_check_library_file>(
        addon_, "aven_download_repository_check_library_file");
#if BUILDFLAG(IS_WIN)
    reference_ = Symbol<&aven_download_repository_file_reference>(
        addon_, "aven_download_repository_file_reference");
    rename_ = Symbol<&aven_download_repository_reconcile_rename>(
        addon_, "aven_download_repository_reconcile_rename");
    check_ = Symbol<&aven_download_repository_check_completed_file>(
        addon_, "aven_download_repository_check_completed_file");
    drain_close_ = reinterpret_cast<DrainClose>(
        addon_.GetFunctionPointer("aven_download_repository_drain_and_close"));
    close_unavailable_ = Symbol<&aven_download_repository_close_unavailable>(
        addon_, "aven_download_repository_close_unavailable");
    copy_profile_ = Symbol<&aven_download_repository_copy_profile>(
        addon_, "aven_download_repository_copy_profile");
    retire_profile_ = Symbol<&aven_download_repository_retire_profile>(
        addon_, "aven_download_repository_retire_profile");
    rebind_profile_ = Symbol<&aven_download_repository_rebind_copied_profile>(
        addon_, "aven_download_repository_rebind_copied_profile");
#endif
    if (!version || !open_ || !close_ || !upsert_ || !remove_ || !visit_ ||
        version() != 1) {
      LOG(ERROR) << "Aven Downloads index ABI is incompatible";
      return;
    }
    int32_t status = -1;
    handle_ = open_(db_path.AsUTF8Unsafe().c_str(), &status);
    if (!handle_ || status != AVEN_DOWNLOAD_REPOSITORY_OK)
      LOG(ERROR) << "Could not open the Aven Downloads index";
  }

  ~Backend() {
#if BUILDFLAG(IS_WIN)
    for (const auto& [profile, handle] : private_)
      close_(handle);
    for (const auto& [profile, handles] : removal_) {
      if (handles.source)
        close_(handles.source);
      if (handles.destination)
        close_(handles.destination);
    }
#endif
    if (handle_)
      close_(handle_);
  }

  bool IsAvailable() const { return handle_ != nullptr; }
#if BUILDFLAG(IS_WIN)
  bool AttachPrivate(std::string profile,
                     base::FilePath path,
                     std::shared_ptr<WindowsVault> vault) {
    if (!CanReadLibrary() || !drain_close_ || !close_unavailable_ || !vault ||
        !vault->ValidateProfileRoot() || path != vault->profile_path() ||
        !IsSafeIndexPath(path.AppendASCII("AvenDownloads.sqlite"), true))
      return false;
    if (private_.contains(profile))
      return encrypted_.contains(profile) && vaults_.at(profile) == vault;
    int32_t status = AVEN_DOWNLOAD_REPOSITORY_INVALID;
    const auto handle =
        open_(path.AppendASCII("AvenDownloads.sqlite").AsUTF8Unsafe().c_str(),
              &status);
    if (!handle || status != AVEN_DOWNLOAD_REPOSITORY_OK) {
      if (handle)
        close_(handle);
      return false;
    }
    private_.emplace(profile, handle);
    encrypted_.insert(profile);
    vaults_.emplace(profile, std::move(vault));
    unavailable_.erase(profile);
    return true;
  }
  bool PreparePrivate(std::string profile,
                      std::shared_ptr<WindowsVault> vault,
                      bool migrate) {
    if (!vault || !AttachPrivate(profile, vault->profile_path(), vault))
      return false;
    if (!migrate)
      return true;
    // Legacy rows still belong to the ordinary source until Core commits.
    if (!ReplayRetained(profile, handle_))
      return false;
    if (!copy_profile_ || !retire_profile_)
      return false;
    std::vector<AvenDownloadRepositoryFileRebinding> rebindings;
    for (const auto& item : vault->rebindings())
      rebindings.push_back(
          {item.source_path.c_str(), item.source_identity.c_str(),
           item.destination_path.c_str(), item.destination_identity.c_str()});
    const auto canonical = vault->profile_path().AsUTF8Unsafe();
    const bool copied =
        copy_profile_(handle_, private_.at(profile), profile.c_str(),
                      canonical.c_str(), canonical.c_str(), rebindings.data(),
                      static_cast<uint32_t>(rebindings.size())) ==
        AVEN_DOWNLOAD_REPOSITORY_OK;
    // The provider verifies the copied tree only after writable SQLite handles
    // and their WAL/checkpoint work have closed successfully.
    return copied && ClosePrivate(profile);
  }
  bool RetirePrivateSource(std::string profile,
                           std::shared_ptr<WindowsVault> vault) {
    if (!private_.contains(profile) &&
        (!vault || !AttachPrivate(profile, vault->profile_path(), vault)))
      return false;
    const auto entry = private_.find(profile);
    // Native has now admitted the exact Core payload. Replay retained RAM
    // before any browsing grant; fresh root validation alone cannot authorize a
    // retry.
    if (entry == private_.end() || !ReplayRetained(profile, entry->second))
      return false;
    const bool retired =
        retire_profile_ &&
        retire_profile_(handle_, entry->second, profile.c_str()) ==
            AVEN_DOWNLOAD_REPOSITORY_OK;
    return retired && ClosePrivate(profile);
  }
  int32_t RebindPrivateRemoval(std::string profile,
                               std::shared_ptr<WindowsVault> vault) {
    if (!vault || !vault->ValidateRemovalSource() || !rebind_profile_ ||
        !drain_close_ || private_.contains(profile))
      return AVEN_DOWNLOAD_REPOSITORY_INVALID;
    const auto source =
        vault->profile_path().AppendASCII("AvenDownloads.sqlite");
    const auto target =
        vault->removal_copy_path().AppendASCII("AvenDownloads.sqlite");
    if (!IsSafeIndexPath(source, true) || !IsSafeIndexPath(target))
      return AVEN_DOWNLOAD_REPOSITORY_INVALID;
    auto& handles = removal_[profile];
    if (handles.vault && handles.vault != vault)
      return AVEN_DOWNLOAD_REPOSITORY_INVALID;
    handles.vault = vault;
    if (handles.rebound)
      return CloseRemovalIndex(profile) ? AVEN_DOWNLOAD_REPOSITORY_OK
                                        : AVEN_DOWNLOAD_REPOSITORY_BUSY;
    int32_t status = AVEN_DOWNLOAD_REPOSITORY_INVALID;
    if (!handles.source)
      handles.source = open_(source.AsUTF8Unsafe().c_str(), &status);
    if (!handles.destination)
      handles.destination = open_(target.AsUTF8Unsafe().c_str(), &status);
    if (!handles.source || !handles.destination)
      return AVEN_DOWNLOAD_REPOSITORY_STORAGE;
    std::vector<AvenDownloadRepositoryFileRebinding> rebindings;
    for (const auto& item : vault->rebindings())
      rebindings.push_back(
          {item.source_path.c_str(), item.source_identity.c_str(),
           item.destination_path.c_str(), item.destination_identity.c_str()});
    const auto root = vault->profile_path().AsUTF8Unsafe();
    const auto rebound =
        rebind_profile_(handles.source, handles.destination, profile.c_str(),
                        root.c_str(), root.c_str(), rebindings.data(),
                        static_cast<uint32_t>(rebindings.size()));
    if (rebound != AVEN_DOWNLOAD_REPOSITORY_OK)
      return rebound;
    handles.rebound = true;
    return CloseRemovalIndex(profile) ? AVEN_DOWNLOAD_REPOSITORY_OK
                                      : AVEN_DOWNLOAD_REPOSITORY_BUSY;
  }
  bool CloseRemovalIndex(const std::string& profile) {
    const auto found = removal_.find(profile);
    if (found == removal_.end())
      return true;
    auto& handles = found->second;
    for (AvenDownloadRepositoryHandle* handle :
         {&handles.source, &handles.destination}) {
      if (*handle) {
        if (drain_close_(*handle) != AVEN_DOWNLOAD_REPOSITORY_OK)
          return false;
        *handle = nullptr;
      }
    }
    removal_.erase(found);
    return true;
  }
  void RetainUnavailableChanges(std::string profile,
                                std::vector<Change> changes) {
    RememberFailedWrite(profile, changes, true);
  }
  std::pair<bool, bool> ClosePrivateUnavailable(
      std::string profile,
      std::shared_ptr<WindowsVault> vault) {
    // Native already requires exact owned process exit, NT-root withdrawal and
    // Core retirement. Recheck the immutable owned session proof on this queue.
    if (!vault || !close_unavailable_ || !vault->ConfirmWithdrawn())
      return {false, retry_.contains(profile)};
    if (const auto owner = vaults_.find(profile);
        owner != vaults_.end() && owner->second != vault)
      return {false, retry_.contains(profile)};
    unavailable_.insert(profile);
    if (const auto found = removal_.find(profile); found != removal_.end()) {
      auto& handles = found->second;
      if (handles.vault != vault)
        return {false, retry_.contains(profile)};
      if (handles.source) {
        if (close_unavailable_(handles.source) != AVEN_DOWNLOAD_REPOSITORY_OK)
          return {false, retry_.contains(profile)};
        handles.source = nullptr;
      }
      // The unpublished ordinary destination remains on a live ordinary volume.
      if (handles.destination) {
        if (!drain_close_ ||
            drain_close_(handles.destination) != AVEN_DOWNLOAD_REPOSITORY_OK)
          return {false, retry_.contains(profile)};
        handles.destination = nullptr;
      }
      removal_.erase(found);
    }
    if (const auto found = private_.find(profile); found != private_.end()) {
      if (close_unavailable_(found->second) != AVEN_DOWNLOAD_REPOSITORY_OK)
        return {false, retry_.contains(profile)};
      private_.erase(found);
    }
    vaults_.erase(profile);
    // Keep encrypted admission required. No ordinary-path/default DB fallback.
    encrypted_.insert(profile);
    return {true, retry_.contains(profile)};
  }
  void DenyProtectedProfiles(std::vector<std::string> profiles) {
    encrypted_.insert(profiles.begin(), profiles.end());
  }
  void CommitOrdinaryProfile(std::string profile) {
    CHECK(!private_.contains(profile));
    CHECK(!removal_.contains(profile));
    CHECK(!retry_.contains(profile));
    encrypted_.erase(profile);
    unavailable_.erase(profile);
  }
  bool ClosePrivate(std::string profile) {
    if (!CloseRemovalIndex(profile))
      return false;
    const auto entry = private_.find(profile);
    if (entry == private_.end())
      return true;
    if (const auto failed = retry_.find(profile); failed != retry_.end()) {
      std::vector<Change> changes;
      for (const auto& row : failed->second)
        changes.push_back(row);
      Write(profile, std::move(changes));
      if (retry_.contains(profile))
        return false;
    }
    if (!drain_close_ ||
        drain_close_(entry->second) != AVEN_DOWNLOAD_REPOSITORY_OK)
      return false;
    private_.erase(entry);
    vaults_.erase(profile);
    return true;
  }
#endif

  bool CanRead() const {
#if BUILDFLAG(IS_WIN)
    return handle_ && check_;
#else
    return handle_ != nullptr;
#endif
  }

  bool CanReadLibrary() const {
    return CanRead() && library_ && record_ && remove_library_ &&
           check_library_;
  }

  DesktopDownloadIndex::CompletedPage ReadCompleted(
      std::string profile,
      std::string query,
      std::optional<DesktopDownloadIndex::Cursor> before) {
    const auto handle = ForProfile(profile);
    DesktopDownloadIndex::CompletedPage page{
        AVEN_DOWNLOAD_REPOSITORY_INVALID, {}, {}};
    if (!CanRead())
      return page;
    constexpr int32_t kPageSize = 40;
    struct Projection {
      const raw_ref<const std::string> profile;
      const raw_ref<DesktopDownloadIndex::CompletedPage> page;
      int32_t count = 0;
    } projection{raw_ref<const std::string>(profile), raw_ref(page)};
    page.status = visit_(
        handle, profile.c_str(), query.c_str(), nullptr, 1, 0,
        before ? before->started : 0, before ? before->guid.c_str() : nullptr,
        kPageSize, &projection,
        [](void* context, const char* profile, const char* guid,
           const char* name, const char* host, const char*, double started,
           int64_t, int64_t, int64_t, int32_t state, uint32_t flags) {
          auto& result = *static_cast<Projection*>(context);
          if (result.profile.get() != profile || state != 1)
            return;
          ++result.count;
          result.page->next = DesktopDownloadIndex::Cursor{guid, started};
          if (!(flags & AVEN_DOWNLOAD_REPOSITORY_BLOCKED))
            result.page->rows.push_back({guid, name, host, started});
        });
    if (projection.count != kPageSize ||
        page.status != AVEN_DOWNLOAD_REPOSITORY_OK)
      page.next.reset();
    if (page.status != AVEN_DOWNLOAD_REPOSITORY_OK)
      page.rows.clear();
    return page;
  }

  DesktopDownloadIndex::LibraryPage ReadLibrary(
      DesktopDownloadIndex::LibraryFilter filter,
      std::optional<DesktopDownloadIndex::Cursor> before) {
    std::map<AvenDownloadRepositoryHandle, std::vector<std::string>> stores;
    for (const auto& profile : filter.profiles) {
      if (filter.profile.empty() || filter.profile == profile)
        stores[ForProfile(profile)].push_back(profile);
    }
    DesktopDownloadIndex::LibraryPage page{AVEN_DOWNLOAD_REPOSITORY_OK, {}, {}};
    bool more = false;
    for (auto& [handle, profiles] : stores) {
      auto scoped = filter;
      scoped.profiles = std::move(profiles);
      auto part = ReadLibraryFrom(handle, std::move(scoped), before);
      if (part.status != AVEN_DOWNLOAD_REPOSITORY_OK)
        return {part.status, {}, {}};
      more |= part.next.has_value();
      for (auto& row : part.rows)
        page.rows.push_back(std::move(row));
    }
    std::ranges::sort(page.rows, [](const auto& left, const auto& right) {
      return left.started != right.started ? left.started > right.started
                                           : left.id > right.id;
    });
    more |= page.rows.size() > 40;
    if (page.rows.size() > 40)
      page.rows.resize(40);
    if (more && !page.rows.empty())
      page.next = DesktopDownloadIndex::Cursor{page.rows.back().id,
                                               page.rows.back().started};
    return page;
  }

#if BUILDFLAG(IS_WIN)
  struct FileReference {
    std::string engine_name, engine_path, path, identity;
    bool retry = false;
  };

  FileReference Reference(AvenDownloadRepositoryHandle handle,
                          const std::string& profile,
                          const std::string& id,
                          double started) {
    FileReference result;
    if (!reference_ || !rename_ || !handle || VaultForProfile(profile))
      return result;
    const auto status = reference_(
        handle, profile.c_str(), id.c_str(), started, &result,
        [](void* context, const char* engine_name, const char* engine_path,
           const char* path, const char* identity) {
          *static_cast<FileReference*>(context) = {engine_name, engine_path,
                                                   path, identity};
        });
    // New transfers do not have a completed reference yet. A storage
    // failure is different: a verified binding may already exist.
    result.retry = status != AVEN_DOWNLOAD_REPOSITORY_OK &&
                   status != AVEN_DOWNLOAD_REPOSITORY_INVALID;
    return result;
  }

  enum class RenameResult { kUnchanged, kRenamed, kRetry };

  RenameResult ReconcileRename(
      AvenDownloadRepositoryHandle handle,
      const std::string& profile,
      const std::string& id,
      double started,
      const FileReference& reference,
      const windows::InspectedDownloadPath* observed = nullptr) {
    if (reference.retry)
      return RenameResult::kRetry;
    if (reference.path.empty())
      return RenameResult::kUnchanged;
    const auto previous = base::FilePath::FromUTF8Unsafe(reference.path);
    if (previous.IsNetwork())
      return RenameResult::kUnchanged;
    // Never treat a denied observation as a missing file. Existing UNC and
    // protected file authorities continue to use their exact paths only.
    windows::InspectedDownloadPath current;
    if (!observed) {
      current = windows::InspectDownloadPath(previous.value(), false);
      observed = &current;
    }
    if (observed->state != windows::DownloadFileState::kPresent &&
        observed->state != windows::DownloadFileState::kMissing)
      return RenameResult::kRetry;
    if (observed->state == windows::DownloadFileState::kPresent &&
        observed->identity == reference.identity &&
        observed->canonical_path.native() == previous.value())
      return RenameResult::kUnchanged;
    auto file =
        windows::FindRenamedDownload(previous.value(), reference.identity);
    if (file.state == windows::DownloadFileState::kMissing)
      return RenameResult::kUnchanged;
    if (file.state != windows::DownloadFileState::kPresent)
      return RenameResult::kRetry;
    const base::FilePath path(file.canonical_path.native());
    const auto status =
        rename_(handle, profile.c_str(), id.c_str(), started,
                reference.path.c_str(), path.AsUTF8Unsafe().c_str(),
                path.BaseName().AsUTF8Unsafe().c_str(), file.identity.c_str());
    return status == AVEN_DOWNLOAD_REPOSITORY_OK ? RenameResult::kRenamed
                                                 : RenameResult::kRetry;
  }
#endif

  DesktopDownloadIndex::LibraryPage ReadLibraryFrom(
      AvenDownloadRepositoryHandle handle,
      DesktopDownloadIndex::LibraryFilter filter,
      std::optional<DesktopDownloadIndex::Cursor> before,
      [[maybe_unused]] bool inspect_renames = true) {
    DesktopDownloadIndex::LibraryPage page{
        AVEN_DOWNLOAD_REPOSITORY_INVALID, {}, {}};
    if (!CanRead() || !library_)
      return page;
    std::vector<const char*> profiles;
    for (const auto& profile : filter.profiles)
      profiles.push_back(profile.c_str());
    page.status = library_(
        handle, profiles.data(), static_cast<uint32_t>(profiles.size()),
        filter.profile.empty() ? nullptr : filter.profile.c_str(),
        filter.query.c_str(), filter.kind.c_str(), filter.state, filter.media,
        before ? before->started : 0, before ? before->guid.c_str() : nullptr,
        40, &page,
        [](void* context, const char* profile, const char* id, const char* name,
           const char* host, const char* kind, const char* mime,
           const char* detail, double started, double progress, int32_t state,
           uint32_t flags, uint32_t actions) {
          auto& result =
              *static_cast<DesktopDownloadIndex::LibraryPage*>(context);
          result.rows.push_back({profile,
                                 id,
                                 name,
                                 host,
                                 kind,
                                 mime,
                                 detail,
                                 started,
                                 progress,
                                 state,
                                 flags,
                                 actions,
                                 {},
                                 {}});
        });
    if (page.status != AVEN_DOWNLOAD_REPOSITORY_OK)
      page.rows.clear();
#if BUILDFLAG(IS_WIN)
    bool changed = false;
    for (auto& row : page.rows) {
      if (VaultForProfile(row.profile))
        row.actions &= ~128u;
      if (row.state != 1 || (row.flags & AVEN_DOWNLOAD_REPOSITORY_BLOCKED) ||
          row.id.starts_with("capture:"))
        continue;
      auto reference = Reference(handle, row.profile, row.id, row.started);
      if (reference.retry)
        row.actions &= ~64u;
      if (inspect_renames &&
          ReconcileRename(handle, row.profile, row.id, row.started,
                          reference) == RenameResult::kRenamed)
        changed = true;
      row.engine_name = std::move(reference.engine_name);
      row.engine_path = std::move(reference.engine_path);
    }
    // Apply the query and cursor to the updated search index, including
    // when a renamed file no longer matches the current query.
    if (changed)
      return ReadLibraryFrom(handle, std::move(filter), before, false);
#endif
    if (page.rows.size() == 40)
      page.next = DesktopDownloadIndex::Cursor{page.rows.back().id,
                                               page.rows.back().started};
    return page;
  }

  bool RemoveLibraryRecord(std::string profile, std::string id) {
    const auto handle = ForProfile(profile);
    return handle && remove_library_ &&
           remove_library_(handle, profile.c_str(), id.c_str()) ==
               AVEN_DOWNLOAD_REPOSITORY_OK;
  }

#if BUILDFLAG(IS_WIN)
  DesktopDownloadIndex::LibraryFileResult OpenLibraryFile(
      std::string profile,
      std::string id,
      std::string expected_path,
      std::string expected_name,
      double expected_started,
      base::ScopedClosureRunner private_access,
      bool preview_only) {
    const auto handle = ForProfile(profile);
    DesktopDownloadIndex::LibraryFileResult result;
    struct Metadata {
      std::string name, path, mime;
      double started = 0;
      int32_t state = -1;
      uint32_t flags = 0;
    } metadata;
    if (!CanRead() || !record_ || !check_library_ ||
        record_(handle, profile.c_str(), id.c_str(), &metadata,
                [](void* context, const char* name, const char* path,
                   const char*, const char* mime, double started, int32_t state,
                   uint32_t flags) {
                  auto& value = *static_cast<Metadata*>(context);
                  value = {name, path, mime, started, state, flags};
                }) != AVEN_DOWNLOAD_REPOSITORY_OK ||
        metadata.state != 1 ||
        (metadata.flags & AVEN_DOWNLOAD_REPOSITORY_BLOCKED) ||
        metadata.name != expected_name || metadata.started != expected_started)
      return result;
    const auto reference = Reference(handle, profile, id, metadata.started);
    if (!expected_path.empty() &&
        (reference.path.empty() ? metadata.path : reference.engine_path) !=
            expected_path)
      return result;
    auto file = InspectIndexedFile(
        VaultForProfile(profile),
        std::filesystem::path(
            base::FilePath::FromUTF8Unsafe(metadata.path).value()),
        false);
    const bool present = file.state == windows::DownloadFileState::kPresent;
    const bool missing = file.state == windows::DownloadFileState::kMissing;
    if (!present && !missing)
      return result;
    if (!reference.path.empty() && reference.path != metadata.path)
      return result;
    const auto rename = ReconcileRename(handle, profile, id, metadata.started,
                                        reference, &file);
    if (rename != RenameResult::kUnchanged) {
      // Never dispatch against a name the user hasn't seen. An inconclusive
      // lookup must not pass a missing or replacement path to check_library_.
      result.renamed = rename == RenameResult::kRenamed;
      return result;
    }
    const std::string canonical =
        present ? base::FilePath(file.canonical_path.native()).AsUTF8Unsafe()
                : metadata.path;
    int32_t allowed = 0;
    if (check_library_(handle, profile.c_str(), id.c_str(), canonical.c_str(),
                       present ? AVEN_DOWNLOAD_REPOSITORY_FILE_PRESENT
                               : AVEN_DOWNLOAD_REPOSITORY_FILE_MISSING,
                       present ? file.identity.c_str() : nullptr,
                       &allowed) != AVEN_DOWNLOAD_REPOSITORY_OK)
      return result;
    if (!allowed) {
      result.unavailable = true;
      return result;
    }
    if (!present)
      return result;
    if (preview_only && !reference.path.empty() &&
        !base::FilePath(file.canonical_path.native()).IsNetwork()) {
      // Keep the preview bound to the verified object while allowing Explorer
      // to rename it. Never give this stream a path or Shell item. A separate
      // action must acquire fresh, non-delete-sharing handles.
      auto& leaf = file.handles.back();
      const auto reader =
          ReOpenFile(leaf.get(), FILE_READ_DATA | FILE_READ_ATTRIBUTES,
                     FILE_SHARE_READ | FILE_SHARE_DELETE, 0);
      if (reader != INVALID_HANDLE_VALUE)
        leaf.reset(reader);
      result.identity = file.identity;
      auto shared = std::make_shared<VerifiedDownloadStream::File>();
      shared->inspected = std::move(file);
      shared->private_access = std::move(private_access);
      result.stream = Microsoft::WRL::Make<VerifiedDownloadStream>(shared);
      result.mime = metadata.mime;
      return result;
    }
    return FinishLibraryFile(std::move(file), metadata.mime,
                             private_access.Release());
  }
#endif

#if BUILDFLAG(IS_WIN)
  DesktopDownloadIndex::RevealResult CheckCompletedFile(
      std::string profile,
      std::string guid,
      double started,
      std::filesystem::path path,
      base::ScopedClosureRunner private_access) {
    const auto handle = ForProfile(profile);
    DesktopDownloadIndex::RevealResult result;
    result.private_access = std::move(private_access);
    if (!CanRead())
      return result;
    auto file = InspectIndexedFile(VaultForProfile(profile), path, false);
    const bool present = file.state == windows::DownloadFileState::kPresent;
    if (!present && file.state != windows::DownloadFileState::kMissing)
      return result;
    // The legacy reveal-only drawer must not invalidate a row while its
    // rename lookup is pending either. It only supports the original path.
    const auto id = profile + ":" + guid;
    const auto reference = Reference(handle, profile, id, started);
    if (reference.retry ||
        (!reference.path.empty() &&
         (reference.path != base::FilePath(path.native()).AsUTF8Unsafe() ||
          ReconcileRename(handle, profile, id, started, reference, &file) !=
              RenameResult::kUnchanged)))
      return result;
    const auto observed = present ? file.canonical_path : path;
    const std::string native = base::FilePath(observed.native()).AsUTF8Unsafe();
    int32_t can_reveal = 0;
    if (check_(handle, profile.c_str(), guid.c_str(), native.c_str(),
               present ? AVEN_DOWNLOAD_REPOSITORY_FILE_PRESENT
                       : AVEN_DOWNLOAD_REPOSITORY_FILE_MISSING,
               present ? file.identity.c_str() : nullptr,
               &can_reveal) != AVEN_DOWNLOAD_REPOSITORY_OK)
      return result;
    if (!can_reveal) {
      result.unavailable = true;
      return result;
    }
    if (!present)
      return result;
    PIDLIST_ABSOLUTE item = nullptr;
    const auto parsed =
        SHParseDisplayName(observed.c_str(), nullptr, &item, 0, nullptr);
    result.item.reset(item);
    std::wstring shell_path(32768, L'\0');
    if (FAILED(parsed) || !item ||
        !SHGetPathFromIDListEx(item, shell_path.data(),
                               static_cast<DWORD>(shell_path.size()),
                               GPFIDL_DEFAULT) ||
        observed.native() != shell_path.c_str()) {
      result.item.reset();
    } else {
      result.file = std::move(file);
    }
    return result;
  }
#endif

  IndexWriteResult Write(std::string profile, std::vector<Change> changes) {
#if BUILDFLAG(IS_WIN)
    if (unavailable_.contains(profile)) {
      RememberFailedWrite(profile, changes, true);
      return {false, false};
    }
#endif
    const auto handle = ForProfile(profile);
    if (!handle)
      return {false, false};
    bool completed_changed = false;
    bool committed = true;
    bool terminal_changed = false;
    bool storage_failed = false;
    std::set<std::string> new_terminal, skip_replay, verified;
    std::vector<AvenDownloadRepositorySnapshot> rows;
    rows.reserve(changes.size());
#if BUILDFLAG(IS_WIN)
    std::vector<windows::InspectedDownloadPath> files;
    files.reserve(changes.size());
#endif
    for (auto& [guid, snapshot] : changes) {
      if (snapshot) {
#if BUILDFLAG(IS_WIN)
        if (snapshot->state == 1 &&
            !(snapshot->flags & AVEN_DOWNLOAD_REPOSITORY_BLOCKED)) {
          auto file = InspectIndexedFile(
              VaultForProfile(profile),
              std::filesystem::path(
                  base::FilePath::FromUTF8Unsafe(snapshot->path).value()),
              false);
          // Reconcile before a replayed engine snapshot can mark a renamed
          // completion unavailable because another file took its old name.
          const auto id = profile + ":" + guid;
          const auto reference =
              Reference(handle, profile, id, snapshot->started);
          // After restart Chromium can replay the original transfer after a
          // rename was already persisted. Never replace that record with a
          // new occupant of the engine path. Verify the resolved file again.
          if (!reference.retry && !reference.path.empty() &&
              reference.path != snapshot->path &&
              reference.engine_path == snapshot->path) {
            skip_replay.insert(guid);
            const auto bound = base::FilePath::FromUTF8Unsafe(reference.path);
            const auto current =
                windows::InspectDownloadPath(bound.value(), false);
            if (current.state == windows::DownloadFileState::kPresent &&
                !reference.identity.empty() &&
                current.identity == reference.identity &&
                current.canonical_path.native() == bound.value()) {
              verified.insert(id);
            } else {
              committed = false;
            }
            continue;
          }
          if (reference.retry || reference.path == snapshot->path) {
            const auto rename = ReconcileRename(
                handle, profile, id, snapshot->started, reference, &file);
            if (rename != RenameResult::kUnchanged) {
              completed_changed |= rename == RenameResult::kRenamed;
              committed &= rename != RenameResult::kRetry;
              if (rename == RenameResult::kRenamed)
                verified.insert(id);
              // The existing row remains authoritative. Don't retain this
              // stale path for a later raw replay if another row fails.
              skip_replay.insert(guid);
              continue;
            }
          }
          if (file.state != windows::DownloadFileState::kPresent ||
              base::FilePath(file.canonical_path.native()).AsUTF8Unsafe() !=
                  snapshot->path) {
            committed = false;
            if (const auto vault = VaultForProfile(profile);
                vault && vault->process_handle() &&
                WaitForSingleObject(vault->process_handle(), 0) ==
                    WAIT_OBJECT_0)
              storage_failed = true;
            int32_t stored_state = -1;
            if (record_)
              record_(handle, profile.c_str(), id.c_str(), &stored_state,
                      [](void* context, const char*, const char*, const char*,
                         const char*, double, int32_t state, uint32_t) {
                        *static_cast<int32_t*>(context) = state;
                      });
            // Persist the first terminal observation without file permission.
            // Retry verification on a later engine update or explicit query.
            if (stored_state == 1 || !record_)
              continue;
            new_terminal.insert(guid);
          } else {
            snapshot->identity = file.identity;
            files.push_back(std::move(file));
          }
        }
#endif
        rows.push_back(snapshot->Borrow());
      } else if (remove_(handle, profile.c_str(), guid.c_str()) ==
                 AVEN_DOWNLOAD_REPOSITORY_OK) {
        completed_changed |= completed_identities_.erase({profile, guid}) != 0;
      } else {
        committed = false;
        storage_failed = true;
        LOG(ERROR) << "Could not remove an Aven Downloads index entry";
      }
    }
    if (rows.empty()) {
      RememberFailedWrite(profile, changes, storage_failed, skip_replay);
      return {committed, completed_changed, false, std::move(verified)};
    }
    const auto committed_row = [&](const AvenDownloadRepositorySnapshot& row) {
#if BUILDFLAG(IS_WIN)
      if (row.file_identity && *row.file_identity)
        verified.insert(profile + ":" + row.guid);
#endif
      completed_changed |= RecordCompletedCommit(profile, row);
    };
    const auto status = upsert_(handle, profile.c_str(), rows.data(),
                                static_cast<uint32_t>(rows.size()));
    if (status == AVEN_DOWNLOAD_REPOSITORY_INVALID && rows.size() > 1) {
      // A rejected historical record can otherwise suppress valid completions.
      for (const auto& row : rows) {
        const auto row_status = upsert_(handle, profile.c_str(), &row, 1);
        if (row_status == AVEN_DOWNLOAD_REPOSITORY_OK) {
          committed_row(row);
          terminal_changed |= new_terminal.contains(row.guid);
        } else {
          committed = false;
          storage_failed |= row_status != AVEN_DOWNLOAD_REPOSITORY_INVALID;
          LOG(ERROR) << "Could not update an Aven Downloads index entry";
        }
      }
    } else if (status == AVEN_DOWNLOAD_REPOSITORY_OK) {
      for (const auto& row : rows)
        committed_row(row);
      terminal_changed = !new_terminal.empty();
    } else {
      committed = false;
      storage_failed |= status != AVEN_DOWNLOAD_REPOSITORY_INVALID;
      LOG(ERROR) << "Could not update the Aven Downloads index: " << status;
    }
    RememberFailedWrite(profile, changes, storage_failed, skip_replay);
    return {committed, completed_changed, terminal_changed,
            std::move(verified)};
  }

 private:
#if BUILDFLAG(IS_WIN)
  std::shared_ptr<WindowsVault> VaultForProfile(
      const std::string& profile) const {
    const auto entry = vaults_.find(profile);
    return entry == vaults_.end() ? nullptr : entry->second;
  }
#endif
#if BUILDFLAG(IS_WIN)
  bool ReplayRetained(const std::string& profile,
                      AvenDownloadRepositoryHandle handle) {
    const auto found = retry_.find(profile);
    if (found == retry_.end())
      return true;
    for (auto row = found->second.begin(); row != found->second.end();) {
      int32_t status;
      if (row->second) {
        const auto raw = row->second->Borrow();
        // Preserve its existing file proof, including an unverified reference.
        // Replaying RAM never invents permission for a changed or unknown file.
        status = upsert_(handle, profile.c_str(), &raw, 1);
      } else {
        status = remove_(handle, profile.c_str(), row->first.c_str());
      }
      if (status == AVEN_DOWNLOAD_REPOSITORY_OK)
        row = found->second.erase(row);
      else
        ++row;
    }
    if (!found->second.empty())
      return false;
    retry_.erase(found);
    return true;
  }
#endif
  void RememberFailedWrite(const std::string& profile,
                           const std::vector<Change>& changes,
                           bool failed,
                           const std::set<std::string>& skip_replay = {}) {
#if BUILDFLAG(IS_WIN)
    for (const auto& [id, snapshot] : changes) {
      if (failed && !skip_replay.contains(id))
        retry_[profile].insert_or_assign(id, snapshot);
      else if (auto pending = retry_.find(profile); pending != retry_.end()) {
        pending->second.erase(id);
        if (pending->second.empty())
          retry_.erase(pending);
      }
    }
#endif
  }
  AvenDownloadRepositoryHandle ForProfile(const std::string& profile) {
#if BUILDFLAG(IS_WIN)
    const auto entry = private_.find(profile);
    if (entry != private_.end())
      return entry->second;
    if (encrypted_.contains(profile))
      return nullptr;
    const auto id = base::Uuid::ParseCaseInsensitive(profile);
    if (!id.is_valid() || base::ToUpperASCII(id.AsLowercaseString()) != profile)
      return nullptr;
    const auto database = user_data_.AppendASCII("Profile " + profile)
                              .AppendASCII("AvenDownloads.sqlite");
    // Removal retains its per-profile catalog, including unloaded profiles.
    if (base::PathExists(database)) {
      if (!IsSafeIndexPath(database))
        return nullptr;
      int32_t status = AVEN_DOWNLOAD_REPOSITORY_INVALID;
      const auto isolated = open_(database.AsUTF8Unsafe().c_str(), &status);
      if (!isolated || status != AVEN_DOWNLOAD_REPOSITORY_OK) {
        if (isolated)
          close_(isolated);
        return nullptr;
      }
      private_.emplace(profile, isolated);
      return isolated;
    }
#endif
    return handle_;
  }
  bool RecordCompletedCommit(const std::string& profile,
                             const AvenDownloadRepositorySnapshot& row) {
    const auto key = std::pair(profile, std::string(row.guid));
    if (row.state != 1 || row.flags & AVEN_DOWNLOAD_REPOSITORY_BLOCKED ||
        !row.file_identity || !*row.file_identity)
      return completed_identities_.erase(key) != 0;
    const auto previous = completed_identities_.find(key);
    if (previous != completed_identities_.end() &&
        previous->second == row.file_identity)
      return false;
    completed_identities_.insert_or_assign(key, row.file_identity);
    return true;
  }
  std::map<std::pair<std::string, std::string>, std::string>
      completed_identities_;

  base::ScopedNativeLibrary addon_;
  AvenDownloadRepositoryHandle handle_ = nullptr;
  decltype(&aven_download_repository_open) open_ = nullptr;
  decltype(&aven_download_repository_close) close_ = nullptr;
  decltype(&aven_download_repository_upsert) upsert_ = nullptr;
  decltype(&aven_download_repository_remove) remove_ = nullptr;
  decltype(&aven_download_repository_visit) visit_ = nullptr;
  decltype(&aven_download_repository_visit_library) library_ = nullptr;
  decltype(&aven_download_repository_library_record) record_ = nullptr;
  decltype(&aven_download_repository_remove_library_record) remove_library_ =
      nullptr;
  decltype(&aven_download_repository_check_library_file) check_library_ =
      nullptr;
#if BUILDFLAG(IS_WIN)
  decltype(&aven_download_repository_file_reference) reference_ = nullptr;
  decltype(&aven_download_repository_reconcile_rename) rename_ = nullptr;
  using DrainClose = int32_t (*)(AvenDownloadRepositoryHandle);
  DrainClose drain_close_ = nullptr;
  decltype(&aven_download_repository_close_unavailable) close_unavailable_ =
      nullptr;
  decltype(&aven_download_repository_copy_profile) copy_profile_ = nullptr;
  decltype(&aven_download_repository_retire_profile) retire_profile_ = nullptr;
  decltype(&aven_download_repository_rebind_copied_profile) rebind_profile_ =
      nullptr;
  base::FilePath user_data_;
  std::map<std::string, AvenDownloadRepositoryHandle> private_;
  struct RemovalIndex {
    AvenDownloadRepositoryHandle source = nullptr, destination = nullptr;
    bool rebound = false;
    std::shared_ptr<WindowsVault> vault;
  };
  std::map<std::string, RemovalIndex> removal_;
  std::set<std::string> encrypted_, unavailable_;
  std::map<std::string, std::shared_ptr<WindowsVault>> vaults_;
  std::map<std::string, std::map<std::string, std::optional<Snapshot>>> retry_;
  decltype(&aven_download_repository_check_completed_file) check_ = nullptr;
#endif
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
      : backend_(
#if BUILDFLAG(IS_WIN)
            base::ThreadPool::CreateCOMSTATaskRunner(
#else
            base::ThreadPool::CreateSequencedTaskRunner(
#endif
                {base::MayBlock(), base::TaskPriority::USER_VISIBLE,
                 base::TaskShutdownBehavior::BLOCK_SHUTDOWN}),
            directory,
            profile) {
#if BUILDFLAG(IS_WIN)
    if (const auto core = GetModuleHandleW(L"AvenCoreDesktopBridge.dll")) {
      auto create = reinterpret_cast<void* (*)()>(
          GetProcAddress(core, "aven_core_download_drag_create"));
      auto destroy = reinterpret_cast<void (*)(void*)>(
          GetProcAddress(core, "aven_core_download_drag_destroy"));
      drag_ = reinterpret_cast<decltype(drag_)>(
          GetProcAddress(core, "aven_core_download_drag"));
      if (create && drag_ && destroy)
        drag_gate_ = {create(), destroy};
    }
#endif
    backend_.AsyncCall(&Backend::IsAvailable)
        .Then(base::BindOnce(&State::BackendReady, weak_.GetWeakPtr()));
    backend_.AsyncCall(&Backend::CanRead)
        .Then(base::BindOnce(&State::ReadReady, weak_.GetWeakPtr()));
    backend_.AsyncCall(&Backend::CanReadLibrary)
        .Then(base::BindOnce(&State::LibraryReady, weak_.GetWeakPtr()));
  }

  ~State() {
    observers_.clear();
    flush_.Stop();
    while (!pending_.empty()) {
      auto [profile, changes] = TakeBatch();
      backend_.AsyncCall(base::IgnoreResult(&Backend::Write))
          .WithArgs(std::move(profile), std::move(changes));
    }
  }

  void Observe(std::string profile_id, Profile* profile) {
    if (!profile || !profile->IsRegularProfile() || profile->IsOffTheRecord() ||
        !base::Uuid::ParseCaseInsensitive(profile_id).is_valid() ||
        observers_.contains(profile_id)) {
      return;
    }
#if BUILDFLAG(IS_WIN)
    // The workspace has admitted this profile, even when its download
    // history is unavailable. Creating a manager here would require history.
    if (closing_private_.contains(profile_id))
      return;
    if (const auto pending = waiting_profiles_.find(profile_id);
        pending != waiting_profiles_.end() && pending->second != profile)
      return;
    const auto alive = weak_.GetWeakPtr();
    ApplyAutomaticDownloadDefault(profile->GetPrefs());
    // Preference changes can synchronously notify another observer.
    if (!alive || closing_private_.contains(profile_id) ||
        observers_.contains(profile_id))
      return;
#endif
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

#if BUILDFLAG(IS_WIN)
  void PreparePrivate(std::string profile,
                      std::shared_ptr<WindowsVault> vault,
                      bool migrate,
                      base::OnceCallback<void(bool)> done) {
    backend_.AsyncCall(&Backend::PreparePrivate)
        .WithArgs(profile, std::move(vault), migrate)
        .Then(base::BindOnce(
            [](base::WeakPtr<State> owner, std::string profile,
               base::OnceCallback<void(bool)> done, bool ready) {
              if (owner && ready)
                owner->private_profiles_.insert(profile);
              std::move(done).Run(ready);
            },
            weak_.GetWeakPtr(), std::move(profile), std::move(done)));
  }
  void RetirePrivateSource(std::string profile,
                           std::shared_ptr<WindowsVault> vault,
                           base::OnceCallback<void(bool)> done) {
    backend_.AsyncCall(&Backend::RetirePrivateSource)
        .WithArgs(std::move(profile), std::move(vault))
        .Then(std::move(done));
  }
  void RebindPrivateRemoval(std::string profile,
                            std::shared_ptr<WindowsVault> vault,
                            base::OnceCallback<void(int32_t)> done) {
    backend_.AsyncCall(&Backend::RebindPrivateRemoval)
        .WithArgs(std::move(profile), std::move(vault))
        .Then(std::move(done));
  }
  void ObservePrivate(std::string profile_id,
                      Profile* profile,
                      std::shared_ptr<WindowsVault> vault,
                      base::OnceCallback<void(bool)> done) {
    if (!profile || observers_.contains(profile_id) ||
        closing_private_.contains(profile_id)) {
      std::move(done).Run(false);
      return;
    }
    backend_.AsyncCall(&Backend::AttachPrivate)
        .WithArgs(profile_id, profile->GetPath(), std::move(vault))
        .Then(base::BindOnce(
            [](base::WeakPtr<State> owner, std::string id, Profile* profile,
               base::OnceCallback<void(bool)> done, bool attached) {
              if (!owner) {
                std::move(done).Run(false);
                return;
              }
              if (attached && !owner->closing_private_.contains(id))
                owner->Observe(id, profile);
              std::move(done).Run(attached && owner &&
                                  owner->observers_.contains(id));
            },
            weak_.GetWeakPtr(), profile_id, base::Unretained(profile),
            std::move(done)));
  }

  void DenyProtectedProfiles(std::vector<std::string> profiles) {
    backend_.AsyncCall(&Backend::DenyProtectedProfiles)
        .WithArgs(std::move(profiles));
  }

  void CommitOrdinaryProfile(std::string profile) {
    backend_.AsyncCall(&Backend::CommitOrdinaryProfile)
        .WithArgs(std::move(profile));
  }

  void DetachPrivateUnavailable(std::string profile,
                                std::shared_ptr<WindowsVault> vault,
                                base::OnceCallback<void(bool, bool)> done) {
    closing_private_.insert(profile);
    waiting_profiles_.erase(profile);
    if (const auto observer = observers_.find(profile);
        observer != observers_.end())
      observer->second->RefreshLibrary();
    observers_.erase(profile);
    flush_.Stop();
    while (!pending_.empty()) {
      auto [id, changes] = TakeBatch();
      if (id == profile) {
        backend_.AsyncCall(&Backend::RetainUnavailableChanges)
            .WithArgs(std::move(id), std::move(changes));
      } else {
        WriteBatch(std::move(id), std::move(changes), false);
      }
    }
    backend_.AsyncCall(&Backend::ClosePrivateUnavailable)
        .WithArgs(profile, std::move(vault))
        .Then(base::BindOnce(
            [](base::WeakPtr<State> owner, std::string profile,
               base::OnceCallback<void(bool, bool)> done,
               std::pair<bool, bool> result) {
              if (owner && result.first) {
                owner->private_profiles_.erase(profile);
                owner->closing_private_.erase(profile);
                std::erase_if(owner->observed_, [&](const auto& row) {
                  return row.first.first == profile;
                });
              }
              std::move(done).Run(result.first, result.second);
            },
            weak_.GetWeakPtr(), std::move(profile), std::move(done)));
  }

  void DetachPrivate(std::string profile, base::OnceCallback<void(bool)> done) {
    closing_private_.insert(profile);
    waiting_profiles_.erase(profile);
    observers_.erase(profile);
    flush_.Stop();
    while (!pending_.empty()) {
      auto [id, changes] = TakeBatch();
      WriteBatch(std::move(id), std::move(changes), false);
    }
    backend_.AsyncCall(&Backend::ClosePrivate)
        .WithArgs(profile)
        .Then(base::BindOnce(
            [](base::WeakPtr<State> owner, std::string profile,
               base::OnceCallback<void(bool)> done, bool closed) {
              if (owner && closed) {
                owner->private_profiles_.erase(profile);
                owner->closing_private_.erase(profile);
                std::erase_if(owner->observed_, [&](const auto& row) {
                  return row.first.first == profile;
                });
              }
              std::move(done).Run(closed);
            },
            weak_.GetWeakPtr(), std::move(profile), std::move(done)));
  }
#endif

  bool ready() const { return backend_ready_.value_or(false) && read_ready_; }
  bool library_ready() const { return ready() && library_ready_; }
  base::CallbackListSubscription ObserveReadiness(
      base::RepeatingClosure callback) {
    return ready_callbacks_.Add(std::move(callback));
  }
  base::CallbackListSubscription ObserveLibrary(
      base::RepeatingCallback<void(const std::string&)> callback) {
    return library_callbacks_.Add(std::move(callback));
  }
  base::CallbackListSubscription ObserveCompleted(
      base::RepeatingCallback<void(const std::string&)> callback) {
    return completed_callbacks_.Add(std::move(callback));
  }

  void ReadCompleted(
      std::string profile,
      std::string query,
      std::optional<DesktopDownloadIndex::Cursor> before,
      base::OnceCallback<void(DesktopDownloadIndex::CompletedPage)> done) {
    if (!ready() || !observers_.contains(profile)) {
      std::move(done).Run({AVEN_DOWNLOAD_REPOSITORY_INVALID, {}, {}});
      return;
    }
    observers_.find(profile)->second->RefreshCompleted();
    flush_.Stop();
    while (!pending_.empty()) {
      auto [batch_profile, changes] = TakeBatch();
      WriteBatch(std::move(batch_profile), std::move(changes), false);
    }
    backend_.AsyncCall(&Backend::ReadCompleted)
        .WithArgs(std::move(profile), std::move(query), std::move(before))
        .Then(std::move(done));
  }
  void ReadLibrary(
      DesktopDownloadIndex::LibraryFilter filter,
      std::optional<DesktopDownloadIndex::Cursor> before,
      base::OnceCallback<void(DesktopDownloadIndex::LibraryPage)> done) {
    if (!library_ready() || filter.profiles.empty() ||
        filter.profiles.size() > 256 ||
        std::ranges::any_of(filter.profiles, [](const auto& id) {
          return !base::Uuid::ParseCaseInsensitive(id).is_valid();
        })) {
      std::move(done).Run({AVEN_DOWNLOAD_REPOSITORY_INVALID, {}, {}});
      return;
    }
    for (const auto& id : filter.profiles) {
      const auto found = observers_.find(id);
      if (found != observers_.end())
        found->second->RefreshLibrary();
    }
    flush_.Stop();
    while (!pending_.empty()) {
      auto [profile, changes] = TakeBatch();
      WriteBatch(std::move(profile), std::move(changes), false);
    }
    // Replies from this sequenced backend follow the write completions.
    // Stamp each page independently, including pages of a background refresh.
    backend_.AsyncCall(&Backend::ReadLibrary)
        .WithArgs(std::move(filter), std::move(before))
        .Then(base::BindOnce(
            [](base::WeakPtr<State> owner,
               base::OnceCallback<void(DesktopDownloadIndex::LibraryPage)> done,
               DesktopDownloadIndex::LibraryPage page) {
#if BUILDFLAG(IS_WIN)
              if (owner) {
                const auto version = owner->DragRevision();
                for (auto& row : page.rows)
                  row.drag_revision = version;
              }
#endif
              std::move(done).Run(std::move(page));
            },
            weak_.GetWeakPtr(), std::move(done)));
  }
  void RemoveLibraryRecord(std::string profile,
                           std::string id,
                           base::OnceCallback<void(bool)> done) {
    if (!library_ready() ||
        !base::Uuid::ParseCaseInsensitive(profile).is_valid()) {
      std::move(done).Run(false);
      return;
    }
#if BUILDFLAG(IS_WIN)
    if (drag_gate_)
      drag_(drag_gate_.get(), 1, id.c_str(), 0);
#endif
    auto removed = id;
    backend_.AsyncCall(&Backend::RemoveLibraryRecord)
        .WithArgs(std::move(profile), std::move(id))
        .Then(base::BindOnce(
            [](base::WeakPtr<State> owner, std::string id,
               base::OnceCallback<void(bool)> done, bool ok) {
#if BUILDFLAG(IS_WIN)
              if (owner && owner->drag_gate_)
                owner->drag_(owner->drag_gate_.get(), ok ? 2 : 3, id.c_str(),
                             0);
#endif
              std::move(done).Run(ok);
            },
            weak_.GetWeakPtr(), std::move(removed), std::move(done)));
  }
#if BUILDFLAG(IS_WIN)
  uint64_t DragRevision() const {
    return drag_gate_ ? drag_(drag_gate_.get(), 0, nullptr, 0) : 0;
  }
  bool DragCurrent(const std::string& profile,
                   const std::string& id,
                   uint64_t revision) const {
    const std::string prefix = profile + ":";
    return drag_gate_ && library_ready() &&
           !closing_private_.contains(profile) &&
           !private_profiles_.contains(profile) && id.starts_with(prefix) &&
           !pending_.contains({profile, id.substr(prefix.size())}) &&
           drag_(drag_gate_.get(), 4, id.c_str(), revision) == 1;
  }

  void OpenLibraryFile(
      std::string profile,
      std::string id,
      std::string path,
      std::string name,
      double started,
      base::OnceCallback<void(DesktopDownloadIndex::LibraryFileResult)> done,
      base::OnceClosure private_access,
      bool preview_only) {
    const bool held = static_cast<bool>(private_access);
    base::ScopedClosureRunner lease(std::move(private_access));
    if (!library_ready() ||
        !base::Uuid::ParseCaseInsensitive(profile).is_valid() ||
        (private_profiles_.contains(profile) && !held)) {
      std::move(done).Run({});
      return;
    }
    backend_.AsyncCall(&Backend::OpenLibraryFile)
        .WithArgs(std::move(profile), std::move(id), std::move(path),
                  std::move(name), started, std::move(lease), preview_only)
        .Then(std::move(done));
  }
#endif

#if BUILDFLAG(IS_WIN)
  void CheckCompletedFile(
      std::string profile,
      std::string guid,
      double started,
      std::filesystem::path path,
      base::OnceCallback<void(DesktopDownloadIndex::RevealResult)> done,
      base::OnceClosure private_access) {
    const bool held = static_cast<bool>(private_access);
    base::ScopedClosureRunner lease(std::move(private_access));
    if (!ready() || !observers_.contains(profile) ||
        (private_profiles_.contains(profile) && !held)) {
      std::move(done).Run({});
      return;
    }
    backend_.AsyncCall(&Backend::CheckCompletedFile)
        .WithArgs(std::move(profile), std::move(guid), started, std::move(path),
                  std::move(lease))
        .Then(std::move(done));
  }
#endif

 private:
  void LibraryReady(bool available) {
    library_ready_ = available;
    ready_callbacks_.Notify();
  }
  void ReadReady(bool available) {
    read_ready_ = available;
    ready_callbacks_.Notify();
  }
  void CompletionWritten(std::string profile, IndexWriteResult result) {
    if (!result.committed) {
      std::erase_if(observed_, [&](const auto& entry) {
        return entry.first.first == profile;
      });
      if (result.terminal_changed)
        library_callbacks_.Notify(profile);
      return;
    }
    library_callbacks_.Notify(profile);
    if (result.completed_changed)
      completed_callbacks_.Notify(profile);
  }

  void BackendReady(bool available) {
    backend_ready_ = available;
    auto profiles = std::move(waiting_profiles_);
    const auto owner = weak_.GetWeakPtr();
    for (const auto& [id, profile] : profiles) {
      if (!owner)
        return;
      owner->Observe(id, profile);
    }
  }

  class Observer final : public download::AllDownloadItemNotifier::Observer {
   public:
    Observer(State& owner,
             std::string profile,
             content::DownloadManager* manager)
        : owner_(owner), profile_(std::move(profile)), manager_(manager) {}

    void Start() { notifier_.emplace(manager_, this); }

    void RefreshLibrary() {
      if (!manager_)
        return;
      content::DownloadManager::DownloadVector items;
      manager_->GetAllDownloads(&items);
      for (const auto& item : items) {
        if (item && Included(item))
          owner_->Queue(profile_, item);
      }
    }

    void RefreshCompleted() {
      if (!manager_)
        return;
      content::DownloadManager::DownloadVector items;
      manager_->GetAllDownloads(&items);
      for (const auto& item : items) {
        if (item && Included(item) &&
            item->GetState() == download::DownloadItem::COMPLETE)
          owner_->Queue(profile_, item, true);
      }
    }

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
      owner_->observed_.erase({profile_, guid});
      owner_->pending_.insert_or_assign({profile_, guid}, std::nullopt);
      owner_->ScheduleFlush();
    }

   private:
    const raw_ref<State> owner_;
    const std::string profile_;
    raw_ptr<content::DownloadManager> manager_;
    std::optional<download::AllDownloadItemNotifier> notifier_;
  };

  void Queue(const std::string& profile,
             download::DownloadItem* item,
             bool force = false) {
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
        native_path.IsAbsolute() &&
                (!native_path.IsNetwork() || BUILDFLAG(IS_WIN)) &&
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
    Snapshot snapshot{guid,
                      std::move(name),
                      std::move(path),
                      source.spec(),
                      std::move(mime),
                      kind,
                      seconds,
                      std::max<int64_t>(0, item->GetReceivedBytes()),
                      std::max<int64_t>(-1, item->GetTotalBytes()),
                      std::max<int64_t>(0, item->CurrentSpeed()),
                      state,
                      flags,
                      {}};
    const auto previous = observed_.find({profile, guid});
    if (!force && previous != observed_.end() && previous->second == snapshot)
      return;
    observed_.insert_or_assign({profile, guid}, snapshot);
    pending_.insert_or_assign({profile, guid}, std::move(snapshot));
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
    WriteBatch(std::move(profile), std::move(changes), true);
  }

  void WriteBatch(std::string profile,
                  std::vector<Backend::Change> changes,
                  bool scheduled) {
    std::vector<std::string> ids;
#if BUILDFLAG(IS_WIN)
    if (drag_gate_) {
      for (const auto& change : changes) {
        ids.push_back(profile + ":" + change.first);
        drag_(drag_gate_.get(), 1, ids.back().c_str(), 0);
      }
    }
#endif
    auto observed = profile;
    backend_.AsyncCall(&Backend::Write)
        .WithArgs(std::move(profile), std::move(changes))
        .Then(base::BindOnce(&State::WriteFinished, weak_.GetWeakPtr(),
                             std::move(observed), std::move(ids), scheduled));
  }

  void WriteFinished(std::string profile,
                     std::vector<std::string> ids,
                     bool scheduled,
                     IndexWriteResult result) {
#if BUILDFLAG(IS_WIN)
    for (const auto& id : ids)
      drag_(drag_gate_.get(), result.CommittedForDrag(id) ? 2 : 3, id.c_str(),
            0);
#endif
    if (scheduled)
      writing_ = false;
    const auto lifetime = weak_.GetWeakPtr();
    CompletionWritten(std::move(profile), std::move(result));
    if (scheduled && lifetime)
      Flush();
  }

#if BUILDFLAG(IS_WIN)
  std::unique_ptr<void, void (*)(void*)> drag_gate_{nullptr, nullptr};
  uint64_t (*drag_)(void*, int32_t, const char*, uint64_t) = nullptr;
#endif
  base::SequenceBound<Backend> backend_;
  std::optional<bool> backend_ready_;
  bool read_ready_ = false, library_ready_ = false;
  std::map<std::string, raw_ptr<Profile>> waiting_profiles_;
  std::map<std::string, std::unique_ptr<Observer>> observers_;
#if BUILDFLAG(IS_WIN)
  std::set<std::string> closing_private_;
  std::set<std::string> private_profiles_;
#endif
  std::map<std::pair<std::string, std::string>, std::optional<Snapshot>>
      pending_;
  base::RepeatingClosureList ready_callbacks_;
  base::RepeatingCallbackList<void(const std::string&)> completed_callbacks_;
  base::RepeatingCallbackList<void(const std::string&)> library_callbacks_;
  std::map<std::pair<std::string, std::string>, Snapshot> observed_;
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

bool DesktopDownloadIndex::ready() const {
  return state_->ready();
}
bool DesktopDownloadIndex::library_ready() const {
  return state_->library_ready();
}

base::CallbackListSubscription DesktopDownloadIndex::ObserveReadiness(
    base::RepeatingClosure ready) {
  return state_->ObserveReadiness(std::move(ready));
}
base::CallbackListSubscription DesktopDownloadIndex::ObserveLibrary(
    base::RepeatingCallback<void(const std::string&)> changed) {
  return state_->ObserveLibrary(std::move(changed));
}
base::CallbackListSubscription DesktopDownloadIndex::ObserveCompleted(
    base::RepeatingCallback<void(const std::string&)> committed) {
  return state_->ObserveCompleted(std::move(committed));
}

void DesktopDownloadIndex::ReadCompleted(
    std::string profile,
    std::string query,
    std::optional<Cursor> before,
    base::OnceCallback<void(CompletedPage)> done) {
  state_->ReadCompleted(std::move(profile), std::move(query), std::move(before),
                        std::move(done));
}

void DesktopDownloadIndex::ReadLibrary(
    LibraryFilter filter,
    std::optional<Cursor> before,
    base::OnceCallback<void(LibraryPage)> done) {
  state_->ReadLibrary(std::move(filter), std::move(before), std::move(done));
}
void DesktopDownloadIndex::RemoveLibraryRecord(
    std::string profile,
    std::string id,
    base::OnceCallback<void(bool)> done) {
  state_->RemoveLibraryRecord(std::move(profile), std::move(id),
                              std::move(done));
}
#if BUILDFLAG(IS_WIN)
uint64_t DesktopDownloadIndex::DragRevision() const {
  return state_->DragRevision();
}
bool DesktopDownloadIndex::DragCurrent(const std::string& profile,
                                       const std::string& id,
                                       uint64_t revision) const {
  return state_->DragCurrent(profile, id, revision);
}
void DesktopDownloadIndex::OpenLibraryFile(
    std::string profile,
    std::string id,
    std::string path,
    std::string name,
    double started,
    base::OnceCallback<void(LibraryFileResult)> done,
    bool preview_only) {
  auto access =
      retain_private_ ? retain_private_.Run(profile) : base::OnceClosure();
  state_->OpenLibraryFile(std::move(profile), std::move(id), std::move(path),
                          std::move(name), started, std::move(done),
                          std::move(access), preview_only);
}

void DesktopDownloadIndex::SetPrivateFileRetainer(
    base::RepeatingCallback<base::OnceClosure(const std::string&)> retain) {
  retain_private_ = std::move(retain);
}
#endif

#if BUILDFLAG(IS_WIN)
void DesktopDownloadIndex::OpenSessionLibraryFile(
    std::string path,
    std::string identity,
    base::OnceCallback<void(LibraryFileResult)> done,
    std::shared_ptr<WindowsVault> vault,
    base::OnceClosure private_access) {
  base::ScopedClosureRunner lease(std::move(private_access));
  if (vault && !lease) {
    std::move(done).Run({});
    return;
  }
  base::ThreadPool::CreateCOMSTATaskRunner(
      {base::MayBlock(), base::TaskPriority::USER_VISIBLE,
       base::TaskShutdownBehavior::SKIP_ON_SHUTDOWN})
      ->PostTaskAndReplyWithResult(
          FROM_HERE,
          base::BindOnce(
              [](std::string path, std::string identity,
                 std::shared_ptr<WindowsVault> vault,
                 base::ScopedClosureRunner lease) {
                auto inspected = InspectIndexedFile(
                    vault,
                    std::filesystem::path(
                        base::FilePath::FromUTF8Unsafe(path).value()),
                    false);
                if (inspected.state != windows::DownloadFileState::kPresent ||
                    (!identity.empty() && inspected.identity != identity)) {
                  LibraryFileResult result;
                  result.unavailable =
                      inspected.state == windows::DownloadFileState::kMissing ||
                      inspected.state == windows::DownloadFileState::kUnsafe ||
                      (inspected.state ==
                           windows::DownloadFileState::kPresent &&
                       !identity.empty() && inspected.identity != identity);
                  return result;
                }
                return FinishLibraryFile(std::move(inspected), {},
                                         lease.Release());
              },
              std::move(path), std::move(identity), std::move(vault),
              std::move(lease)),
          std::move(done));
}

void DesktopDownloadIndex::CheckCompletedFile(
    std::string profile,
    std::string guid,
    double started,
    std::filesystem::path path,
    base::OnceCallback<void(RevealResult)> done) {
  auto access =
      retain_private_ ? retain_private_.Run(profile) : base::OnceClosure();
  state_->CheckCompletedFile(std::move(profile), std::move(guid), started,
                             std::move(path), std::move(done),
                             std::move(access));
}
#endif

void DesktopDownloadIndex::Observe(std::string profile_id, Profile* profile) {
  state_->Observe(std::move(profile_id), profile);
}

#if BUILDFLAG(IS_WIN)
void DesktopDownloadIndex::ObservePrivate(std::string profile_id,
                                          Profile* profile,
                                          std::shared_ptr<WindowsVault> vault,
                                          base::OnceCallback<void(bool)> done) {
  state_->ObservePrivate(std::move(profile_id), profile, std::move(vault),
                         std::move(done));
}

void DesktopDownloadIndex::PreparePrivate(std::string profile_id,
                                          std::shared_ptr<WindowsVault> vault,
                                          bool migrate,
                                          base::OnceCallback<void(bool)> done) {
  state_->PreparePrivate(std::move(profile_id), std::move(vault), migrate,
                         std::move(done));
}

void DesktopDownloadIndex::RetirePrivateSource(
    std::string profile_id,
    std::shared_ptr<WindowsVault> vault,
    base::OnceCallback<void(bool)> done) {
  state_->RetirePrivateSource(std::move(profile_id), std::move(vault),
                              std::move(done));
}

void DesktopDownloadIndex::RebindPrivateRemoval(
    std::string profile_id,
    std::shared_ptr<WindowsVault> vault,
    base::OnceCallback<void(int32_t)> done) {
  state_->RebindPrivateRemoval(std::move(profile_id), std::move(vault),
                               std::move(done));
}

void DesktopDownloadIndex::DenyProtectedProfiles(
    std::vector<std::string> profiles) {
  state_->DenyProtectedProfiles(std::move(profiles));
}

void DesktopDownloadIndex::CommitOrdinaryProfile(std::string profile) {
  state_->CommitOrdinaryProfile(std::move(profile));
}

void DesktopDownloadIndex::DetachPrivateUnavailable(
    std::string profile,
    std::shared_ptr<WindowsVault> vault,
    base::OnceCallback<void(bool, bool)> done) {
  state_->DetachPrivateUnavailable(std::move(profile), std::move(vault),
                                   std::move(done));
}

void DesktopDownloadIndex::DetachPrivate(std::string profile_id,
                                         base::OnceCallback<void(bool)> done) {
  state_->DetachPrivate(std::move(profile_id), std::move(done));
}
#endif

}  // namespace aven
