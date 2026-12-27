#ifndef AVEN_WINDOWS_CHROMIUM_MEDIA_DRAG_H_
#define AVEN_WINDOWS_CHROMIUM_MEDIA_DRAG_H_

#include <windows.h>
#include <sddl.h>

#include <mutex>

#include "media_service.h"
#include "space_vault_provider.h"

namespace aven {
class WindowsVault;
}

namespace aven::windows {

struct PrivateMediaExportSignal {
  std::atomic_bool canceled = false;
  std::atomic_bool withdrawn = false;
  DownloadFileHandle released{CreateEventW(nullptr, FALSE, FALSE, nullptr)};
  std::mutex mutex;
  size_t consumers = 0;
  bool view_released = false, retiring = false;

  void Cancel() {
    canceled = true;
    if (released)
      SetEvent(released.get());
  }
  bool CanRetire() {
    std::lock_guard guard(mutex);
    if (withdrawn || (!consumers && (canceled || view_released)))
      retiring = true;
    return retiring;
  }
  void ConfirmWithdrawal() {
    std::lock_guard guard(mutex);
    withdrawn = true;
    canceled = true;
    retiring = true;
    if (released)
      SetEvent(released.get());
  }
};

struct PrivateMediaExportRecord {
  std::string profile;
  std::weak_ptr<WindowsVault> vault;
  std::weak_ptr<PrivateMediaExportSignal> signal;
};

std::vector<PrivateMediaExportRecord>& PrivateMediaExportRecords();
std::mutex& PrivateMediaExportRecordsMutex();

inline void RegisterPrivateMediaExport(
    const std::string& profile,
    const std::shared_ptr<WindowsVault>& vault,
    const std::shared_ptr<PrivateMediaExportSignal>& signal) {
  std::lock_guard guard(PrivateMediaExportRecordsMutex());
  auto& records = PrivateMediaExportRecords();
  std::erase_if(records, [](const auto& item) {
    return item.vault.expired() || item.signal.expired();
  });
  records.push_back({profile, vault, signal});
}

// Only the Native process/NT/Core withdrawal proof may call this recovery path.
inline void WithdrawPrivateMediaExportRecords(
    const std::string& profile,
    const std::shared_ptr<WindowsVault>& expected_vault) {
  if (!expected_vault)
    return;
  std::lock_guard guard(PrivateMediaExportRecordsMutex());
  std::erase_if(PrivateMediaExportRecords(), [&](const auto& item) {
    const auto vault = item.vault.lock();
    const auto signal = item.signal.lock();
    if (!vault || !signal)
      return true;
    if (item.profile == profile && vault == expected_vault)
      signal->ConfirmWithdrawal();
    return false;
  });
}

struct PreparedPrivateMediaFile {
  PreparedPrivateMediaFile();
  PreparedPrivateMediaFile(const PreparedPrivateMediaFile&) = delete;
  PreparedPrivateMediaFile& operator=(const PreparedPrivateMediaFile&) = delete;
  std::filesystem::path path;
  std::shared_ptr<PrivateMediaExportSignal> signal;
  ~PreparedPrivateMediaFile();
};

inline PreparedPrivateMediaFile::PreparedPrivateMediaFile() = default;

inline PreparedPrivateMediaFile::~PreparedPrivateMediaFile() {
  if (signal && signal->released) {
    std::lock_guard guard(signal->mutex);
    signal->view_released = true;
    SetEvent(signal->released.get());
  }
}

class PrivateMediaConsumer {
 public:
  static std::shared_ptr<PrivateMediaConsumer> Acquire(
      const std::shared_ptr<PreparedPrivateMediaFile>& image) {
    std::lock_guard guard(image->signal->mutex);
    if (image->signal->canceled || image->signal->retiring)
      return {};
    ++image->signal->consumers;
    return std::shared_ptr<PrivateMediaConsumer>(
        new PrivateMediaConsumer(image));
  }
  ~PrivateMediaConsumer();

 private:
  explicit PrivateMediaConsumer(
      std::shared_ptr<PreparedPrivateMediaFile> image);
  std::shared_ptr<PreparedPrivateMediaFile> image_;
};

inline PrivateMediaConsumer::PrivateMediaConsumer(
    std::shared_ptr<PreparedPrivateMediaFile> image)
    : image_(std::move(image)) {}

inline PrivateMediaConsumer::~PrivateMediaConsumer() {
  std::lock_guard guard(image_->signal->mutex);
  --image_->signal->consumers;
  SetEvent(image_->signal->released.get());
}

// Both export paths reopen by name only while verifying the same file ID.
struct MediaExportIdentity {
  static bool Identity(HANDLE file, FILE_ID_INFO& id, bool directory) {
    FILE_ATTRIBUTE_TAG_INFO attributes{};
    return GetFileInformationByHandleEx(file, FileIdInfo, &id, sizeof(id)) &&
           GetFileInformationByHandleEx(file, FileAttributeTagInfo, &attributes,
                                        sizeof(attributes)) &&
           !(attributes.FileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) &&
           ((attributes.FileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) ==
               directory;
  }
  static bool Same(const FILE_ID_INFO& left, const FILE_ID_INFO& right) {
    return left.VolumeSerialNumber == right.VolumeSerialNumber &&
           std::ranges::equal(left.FileId.Identifier, right.FileId.Identifier);
  }
};

// Lives entirely on the blocking preparation worker. Its UI view owns no files.
class PrivateMediaImage : private MediaExportIdentity {
 public:
  PrivateMediaImage();
  ~PrivateMediaImage();
  bool Prepare(const std::filesystem::path& profile,
               InspectedDownloadPath admitted_root,
               const MediaRecord& item,
               const std::function<bool()>& validate,
               const std::atomic_bool& canceled);
  bool Retire();
  void CloseWithdrawn();
  const std::filesystem::path& path() const { return path_; }

 private:
  DownloadFileHandle root_, directory_, file_;
  InspectedDownloadPath root_proof_;
  FILE_ID_INFO root_id_{}, directory_id_{}, file_id_{};
  std::wstring directory_nt_, file_nt_;
  std::filesystem::path path_;
  bool created_directory_ = false, created_file_ = false,
       writable_file_ = false, identified_file_ = false,
       retiring_directory_ = false;
};

inline PrivateMediaImage::PrivateMediaImage() = default;

inline PrivateMediaImage::~PrivateMediaImage() = default;

inline void PrivateMediaImage::CloseWithdrawn() {
  file_.reset();
  directory_.reset();
  root_.reset();
  root_proof_ = {};
  // Scratch may remain encrypted in the withdrawn volume; no deletion claim.
  created_file_ = created_directory_ = false;
}

inline bool PrivateMediaImage::Prepare(const std::filesystem::path& profile,
                                       InspectedDownloadPath admitted_root,
                                       const MediaRecord& item,
                                       const std::function<bool()>& validate,
                                       const std::atomic_bool& canceled) {
  if (!profile.is_absolute() || !validate || canceled || item.image.empty() ||
      item.image.size() > MAXDWORD ||
      (item.expires && item.expires <= MediaNow()) || !validate())
    return false;
  if (admitted_root.state != DownloadFileState::kPresent ||
      admitted_root.canonical_path != profile || admitted_root.handles.empty())
    return false;
  root_proof_ = std::move(admitted_root);
  root_.reset(root_proof_.handles.back().release());
  auto raw = root_.get();
  if (!Identity(raw, root_id_, true) || !validate() || canceled)
    return false;
  std::wstring nt(32768, L'\0');
  const DWORD count = GetFinalPathNameByHandleW(
      raw, nt.data(), static_cast<DWORD>(nt.size()), VOLUME_NAME_NT);
  if (!count || count >= nt.size())
    return false;
  nt.resize(count);
  const auto virtual_root = space_vault::VirtualRoot(nt);
  if (!virtual_root)
    return false;
  GUID id{};
  wchar_t name[40]{};
  if (FAILED(CoCreateGuid(&id)) ||
      !StringFromGUID2(id, name, static_cast<int>(std::size(name))))
    return false;
  const std::wstring leaf = std::wstring(L".aven-media-") + name;
  directory_nt_ = *virtual_root + leaf;
  PSECURITY_DESCRIPTOR descriptor = nullptr;
  if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(
          L"D:P(A;;FA;;;OW)(A;;FA;;;SY)", SDDL_REVISION_1, &descriptor,
          nullptr))
    return false;
  SECURITY_ATTRIBUTES attributes{sizeof(attributes), descriptor, FALSE};
  created_directory_ = CreateDirectoryW(directory_nt_.c_str(), &attributes);
  if (!created_directory_) {
    LocalFree(descriptor);
    return false;
  }
  raw = CreateFileW(
      directory_nt_.c_str(), FILE_LIST_DIRECTORY | FILE_READ_ATTRIBUTES,
      FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING,
      FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
  if (raw != INVALID_HANDLE_VALUE)
    directory_.reset(raw);
  if (!directory_ || !Identity(raw, directory_id_, true)) {
    LocalFree(descriptor);
    return false;
  }
  file_nt_ = directory_nt_ + L"\\" + std::to_wstring(item.token) + L".png";
  raw = CreateFileW(file_nt_.c_str(),
                    GENERIC_WRITE | FILE_READ_ATTRIBUTES | DELETE, 0,
                    &attributes, CREATE_NEW, FILE_ATTRIBUTE_TEMPORARY, nullptr);
  LocalFree(descriptor);
  if (raw == INVALID_HANDLE_VALUE)
    return false;
  file_.reset(raw);
  created_file_ = writable_file_ = true;
  identified_file_ = Identity(raw, file_id_, false);
  DWORD written = 0;
  if (!identified_file_ || canceled ||
      !WriteFile(raw, item.image.data(), static_cast<DWORD>(item.image.size()),
                 &written, nullptr) ||
      written != item.image.size())
    return false;
  file_.reset();
  writable_file_ = false;
  raw = CreateFileW(file_nt_.c_str(), FILE_READ_DATA | FILE_READ_ATTRIBUTES,
                    FILE_SHARE_READ, nullptr, OPEN_EXISTING,
                    FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
  if (raw == INVALID_HANDLE_VALUE)
    return false;
  file_.reset(raw);
  FILE_ID_INFO observed{};
  if (!Identity(raw, observed, false) || !Same(observed, file_id_) ||
      canceled || !validate())
    return false;
  path_ = profile / leaf / (std::to_wstring(item.token) + L".png");
  return true;
}

inline bool PrivateMediaImage::Retire() {
  if (!created_directory_ && !created_file_) {
    root_.reset();
    root_proof_ = {};
    return true;
  }
  FILE_ID_INFO observed{};
  if (root_ &&
      (!Identity(root_.get(), observed, true) || !Same(observed, root_id_)))
    return false;
  if (created_file_) {
    if (!writable_file_) {
      file_.reset();
      auto raw =
          CreateFileW(file_nt_.c_str(), DELETE | FILE_READ_ATTRIBUTES,
                      FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                      OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
      if (raw == INVALID_HANDLE_VALUE) {
        const auto error = GetLastError();
        if (error != ERROR_FILE_NOT_FOUND && error != ERROR_PATH_NOT_FOUND)
          return false;
        created_file_ = false;
      } else {
        file_.reset(raw);
        if (!identified_file_ || !Identity(raw, observed, false) ||
            !Same(observed, file_id_)) {
          file_.reset();
          return false;
        }
        writable_file_ = true;
      }
    }
    if (created_file_) {
      FILE_DISPOSITION_INFO disposition{TRUE};
      if (!SetFileInformationByHandle(file_.get(), FileDispositionInfo,
                                      &disposition, sizeof(disposition)))
        return false;
      file_.reset();
      created_file_ = false;
    }
  }
  if (created_directory_) {
    if (!retiring_directory_) {
      directory_.reset();
      const auto raw = CreateFileW(
          directory_nt_.c_str(),
          DELETE | FILE_READ_ATTRIBUTES | FILE_LIST_DIRECTORY,
          FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING,
          FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
      if (raw == INVALID_HANDLE_VALUE) {
        const auto error = GetLastError();
        if (error != ERROR_FILE_NOT_FOUND && error != ERROR_PATH_NOT_FOUND)
          return false;
        created_directory_ = false;
      } else {
        directory_.reset(raw);
        if (!Identity(raw, observed, true) || !Same(observed, directory_id_)) {
          directory_.reset();
          return false;
        }
        retiring_directory_ = true;
      }
    }
    if (created_directory_) {
      FILE_DISPOSITION_INFO disposition{TRUE};
      if (!SetFileInformationByHandle(directory_.get(), FileDispositionInfo,
                                      &disposition, sizeof(disposition)))
        return false;
      directory_.reset();
      created_directory_ = false;
    }
  }
  root_.reset();
  root_proof_ = {};
  return true;
}

class MediaExports : private MediaExportIdentity {
 public:
  MediaExports();
  ~MediaExports();
  void Cleanup(const std::vector<MediaRecord>& entries, double now);
  void Finish(uint64_t token, bool delivered);
  std::filesystem::path Image(const MediaRecord& item, double now);

 private:
  struct Export {
    uint64_t token;
    std::filesystem::path path;
    double deadline;
    FILE_ID_INFO identity;
    DownloadFileHandle reader;
    bool delivered = false;
  };
  static bool Retire(const std::filesystem::path& path,
                     const FILE_ID_INFO& identity,
                     bool directory);
  InspectedDownloadPath directory_;
  FILE_ID_INFO directory_id_{};
  std::vector<Export> files_;
};

class MediaDataObject final
    : public Microsoft::WRL::RuntimeClass<
          Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>,
          IDataObject> {
 public:
  MediaDataObject();
  ~MediaDataObject() override;
  std::function<bool()> available;
  std::shared_ptr<MediaExports> exports;
  // Release the payload handle before the last export owner retires it.
  InspectedDownloadPath file;
  std::shared_ptr<PreparedPrivateMediaFile> private_file;
  std::shared_ptr<PrivateMediaConsumer> private_consumer;

  bool Add(CLIPFORMAT format, const void* bytes, size_t size);
  bool AddFile(const std::filesystem::path& path);
  HRESULT STDMETHODCALLTYPE GetData(FORMATETC* format,
                                    STGMEDIUM* medium) override;
  HRESULT STDMETHODCALLTYPE GetDataHere(FORMATETC*, STGMEDIUM*) override;
  HRESULT STDMETHODCALLTYPE QueryGetData(FORMATETC* format) override;
  HRESULT STDMETHODCALLTYPE GetCanonicalFormatEtc(FORMATETC*,
                                                  FORMATETC* output) override;
  HRESULT STDMETHODCALLTYPE SetData(FORMATETC*, STGMEDIUM*, BOOL) override;
  HRESULT STDMETHODCALLTYPE EnumFormatEtc(DWORD direction,
                                          IEnumFORMATETC** output) override;
  HRESULT STDMETHODCALLTYPE DAdvise(FORMATETC*,
                                    DWORD,
                                    IAdviseSink*,
                                    DWORD*) override;
  HRESULT STDMETHODCALLTYPE DUnadvise(DWORD) override;
  HRESULT STDMETHODCALLTYPE EnumDAdvise(IEnumSTATDATA**) override;

 private:
  struct Format {
    FORMATETC format;
    STGMEDIUM medium;
  };
  std::vector<Format> data_;
};

class PrivateMediaMedium final
    : public Microsoft::WRL::RuntimeClass<
          Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>,
          IUnknown> {
 public:
  PrivateMediaMedium();
  ~PrivateMediaMedium() override;
  HGLOBAL global = nullptr;
  std::shared_ptr<PrivateMediaConsumer> consumer;
};

inline PrivateMediaMedium::PrivateMediaMedium() = default;

inline PrivateMediaMedium::~PrivateMediaMedium() {
  GlobalFree(global);
}

class MediaDropSource final
    : public Microsoft::WRL::RuntimeClass<
          Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>,
          IDropSource> {
 public:
  MediaDropSource();
  ~MediaDropSource() override;
  std::function<bool()> available;
  HRESULT STDMETHODCALLTYPE QueryContinueDrag(BOOL escape, DWORD keys) override;
  HRESULT STDMETHODCALLTYPE GiveFeedback(DWORD) override;
};

// Delete through the verified handle. A different file at the old path is
// never part of this export. Retry sharing violations on the next sweep.
inline bool MediaExports::Retire(const std::filesystem::path& path,
                                 const FILE_ID_INFO& identity,
                                 bool directory) {
  auto raw = CreateFileW(
      path.c_str(), DELETE | FILE_READ_ATTRIBUTES,
      FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING,
      FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_BACKUP_SEMANTICS, nullptr);
  if (raw == INVALID_HANDLE_VALUE) {
    const auto error = GetLastError();
    return error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND;
  }
  DownloadFileHandle handle(raw);
  FILE_ID_INFO observed{};
  if (!Identity(raw, observed, directory))
    return false;
  if (!Same(observed, identity))
    return true;
  FILE_DISPOSITION_INFO disposition{TRUE};
  return SetFileInformationByHandle(raw, FileDispositionInfo, &disposition,
                                    sizeof(disposition));
}

inline MediaExports::~MediaExports() {
  Cleanup({}, 0);
  if (directory_.state == DownloadFileState::kPresent) {
    directory_.handles.pop_back();
    Retire(directory_.canonical_path, directory_id_, true);
  }
}

inline void MediaExports::Finish(uint64_t token, bool delivered) {
  auto item = std::ranges::find(files_, token, &Export::token);
  if (item == files_.end())
    return;
  // A canceled retry must not invalidate an earlier successful drop while
  // the receiver can still be opening the same PNG.
  item->delivered |= delivered;
  if (!item->delivered) {
    item->reader.reset();
    if (Retire(item->path, item->identity, false))
      files_.erase(item);
  }
}

inline void MediaExports::Cleanup(const std::vector<MediaRecord>& entries,
                                  double now) {
  for (auto item = files_.begin(); item != files_.end();) {
    const bool retained = std::ranges::any_of(entries, [&](const auto& entry) {
      return entry.token == item->token &&
             (!entry.expires || entry.expires > now);
    });
    if (!retained || item->deadline <= now)
      item->reader.reset();
    if (!item->reader && Retire(item->path, item->identity, false))
      item = files_.erase(item);
    else
      ++item;
  }
}

inline std::filesystem::path MediaExports::Image(const MediaRecord& item,
                                                 double now) {
  if (item.image.empty() || item.image.size() > MAXDWORD ||
      (item.expires && item.expires <= now))
    return {};
  for (const auto& file : files_) {
    if (file.token == item.token) {
      if (file.reader && file.deadline > now)
        return file.path;
      return {};
    }
  }
  PSECURITY_DESCRIPTOR descriptor = nullptr;
  if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(
          L"D:P(A;;FA;;;OW)(A;;FA;;;SY)", SDDL_REVISION_1, &descriptor,
          nullptr))
    return {};
  SECURITY_ATTRIBUTES attributes{sizeof(attributes), descriptor, FALSE};
  if (directory_.state != DownloadFileState::kPresent) {
    std::wstring temporary(32768, L'\0');
    const DWORD count =
        GetTempPathW(static_cast<DWORD>(temporary.size()), temporary.data());
    GUID id{};
    wchar_t name[40]{};
    if (!count || count >= temporary.size() || FAILED(CoCreateGuid(&id)) ||
        !StringFromGUID2(id, name, static_cast<int>(std::size(name)))) {
      LocalFree(descriptor);
      return {};
    }
    temporary.resize(count);
    const auto directory = std::filesystem::path(temporary) /
                           (std::wstring(L"aven-media-") + name);
    // Reject redirected or unidentifiable temp roots before creating
    // anything, and keep the checked ancestors pinned during creation.
    const auto parent = InspectDownloadPath(directory.parent_path(), true);
    FILE_ID_INFO parent_id{};
    if (parent.state != DownloadFileState::kPresent ||
        !Identity(parent.handles.back().get(), parent_id, true) ||
        !CreateDirectoryW(directory.c_str(), &attributes)) {
      LocalFree(descriptor);
      return {};
    }
    auto checked = InspectDownloadPath(directory, true);
    if (checked.state != DownloadFileState::kPresent ||
        !Identity(checked.handles.back().get(), directory_id_, true)) {
      LocalFree(descriptor);
      return {};
    }
    directory_ = std::move(checked);
  }
  const auto path =
      directory_.canonical_path / (std::to_wstring(item.token) + L".png");
  HANDLE file = CreateFileW(
      path.c_str(), GENERIC_WRITE | FILE_READ_ATTRIBUTES | DELETE, 0,
      &attributes, CREATE_NEW, FILE_ATTRIBUTE_TEMPORARY, nullptr);
  LocalFree(descriptor);
  if (file == INVALID_HANDLE_VALUE)
    return {};
  DownloadFileHandle writer(file);
  FILE_ID_INFO id{};
  DWORD written = 0;
  if (!Identity(file, id, false) ||
      !WriteFile(file, item.image.data(), static_cast<DWORD>(item.image.size()),
                 &written, nullptr) ||
      written != item.image.size()) {
    FILE_DISPOSITION_INFO disposition{TRUE};
    SetFileInformationByHandle(file, FileDispositionInfo, &disposition,
                               sizeof(disposition));
    return {};
  }
  writer.reset();
  // Pin the verified file between drags without requiring receivers to
  // share write or delete access. The directory proof pins every ancestor.
  auto raw = CreateFileW(path.c_str(), FILE_READ_DATA | FILE_READ_ATTRIBUTES,
                         FILE_SHARE_READ, nullptr, OPEN_EXISTING,
                         FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
  DownloadFileHandle reader(raw == INVALID_HANDLE_VALUE ? nullptr : raw);
  FILE_ID_INFO observed{};
  if (!reader || !Identity(raw, observed, false) || !Same(id, observed)) {
    reader.reset();
    if (!Retire(path, id, false))
      files_.push_back({item.token, path, 0, id, {}});
    return {};
  }
  files_.push_back(
      {item.token, path,
       item.expires ? std::min(now + 120, item.expires) : now + 120, id,
       std::move(reader)});
  return path;
}

inline MediaExports::MediaExports() = default;

inline MediaDataObject::~MediaDataObject() {
  for (auto& item : data_)
    ReleaseStgMedium(&item.medium);
}

inline bool MediaDataObject::Add(CLIPFORMAT format,
                                 const void* bytes,
                                 size_t size) {
  if (!bytes || !size)
    return false;
  HGLOBAL global = GlobalAlloc(GMEM_MOVEABLE, size);
  if (!global)
    return false;
  void* target = GlobalLock(global);
  if (!target) {
    GlobalFree(global);
    return false;
  }
  // SAFETY: callers supply an owned buffer of size bytes; GlobalAlloc
  // allocated the same size and GlobalLock returned its writable address.
#if defined(UNSAFE_BUFFERS_BUILD)
  UNSAFE_BUFFERS(memcpy(target, bytes, size));
#else
  memcpy(target, bytes, size);
#endif
  GlobalUnlock(global);
  STGMEDIUM medium{};
  medium.tymed = TYMED_HGLOBAL;
  medium.hGlobal = global;
  data_.push_back(
      {{format, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL}, medium});
  return true;
}

inline HRESULT STDMETHODCALLTYPE MediaDataObject::GetData(FORMATETC* format,
                                                          STGMEDIUM* medium) {
  if (!medium)
    return E_POINTER;
  *medium = {};
  const HRESULT supported = QueryGetData(format);
  if (FAILED(supported))
    return supported;
  for (const auto& item : data_) {
    if (item.format.cfFormat != format->cfFormat)
      continue;
    const auto copy =
        OleDuplicateData(item.medium.hGlobal, item.format.cfFormat, 0);
    if (!copy)
      return E_OUTOFMEMORY;
    medium->tymed = TYMED_HGLOBAL;
    medium->hGlobal = static_cast<HGLOBAL>(copy);
    if (private_file) {
      auto release = Microsoft::WRL::Make<PrivateMediaMedium>();
      release->global = medium->hGlobal;
      release->consumer = private_consumer;
      medium->pUnkForRelease = release.Detach();
    }
    return S_OK;
  }
  return DV_E_FORMATETC;
}

inline HRESULT STDMETHODCALLTYPE MediaDataObject::GetDataHere(FORMATETC*,
                                                              STGMEDIUM*) {
  return DATA_E_FORMATETC;
}

inline HRESULT STDMETHODCALLTYPE
MediaDataObject::QueryGetData(FORMATETC* format) {
  if (!format)
    return E_POINTER;
  if (available && !available())
    return E_ACCESSDENIED;
  if (format->dwAspect != DVASPECT_CONTENT || format->lindex != -1 ||
      !(format->tymed & TYMED_HGLOBAL))
    return DV_E_FORMATETC;
  return std::ranges::any_of(data_,
                             [&](const auto& item) {
                               return item.format.cfFormat == format->cfFormat;
                             })
             ? S_OK
             : DV_E_FORMATETC;
}

inline HRESULT STDMETHODCALLTYPE
MediaDataObject::GetCanonicalFormatEtc(FORMATETC*, FORMATETC* output) {
  if (output)
    output->ptd = nullptr;
  return E_NOTIMPL;
}

inline HRESULT STDMETHODCALLTYPE MediaDataObject::SetData(FORMATETC*,
                                                          STGMEDIUM*,
                                                          BOOL) {
  return E_NOTIMPL;
}

inline HRESULT STDMETHODCALLTYPE
MediaDataObject::EnumFormatEtc(DWORD direction, IEnumFORMATETC** output) {
  if (!output)
    return E_POINTER;
  *output = nullptr;
  if (direction != DATADIR_GET)
    return E_NOTIMPL;
  std::vector<FORMATETC> formats;
  for (const auto& item : data_)
    formats.push_back(item.format);
  return SHCreateStdEnumFmtEtc(static_cast<UINT>(formats.size()),
                               formats.data(), output);
}

inline HRESULT STDMETHODCALLTYPE MediaDataObject::DAdvise(FORMATETC*,
                                                          DWORD,
                                                          IAdviseSink*,
                                                          DWORD*) {
  return OLE_E_ADVISENOTSUPPORTED;
}

inline HRESULT STDMETHODCALLTYPE MediaDataObject::DUnadvise(DWORD) {
  return OLE_E_ADVISENOTSUPPORTED;
}

inline HRESULT STDMETHODCALLTYPE MediaDataObject::EnumDAdvise(IEnumSTATDATA**) {
  return OLE_E_ADVISENOTSUPPORTED;
}

inline MediaDataObject::MediaDataObject() = default;

inline HRESULT STDMETHODCALLTYPE
MediaDropSource::QueryContinueDrag(BOOL escape, DWORD keys) {
  if (escape || (available && !available()))
    return DRAGDROP_S_CANCEL;
  return keys & MK_LBUTTON ? S_OK : DRAGDROP_S_DROP;
}

inline HRESULT STDMETHODCALLTYPE MediaDropSource::GiveFeedback(DWORD) {
  return DRAGDROP_S_USEDEFAULTCURSORS;
}

inline MediaDropSource::MediaDropSource() = default;

inline MediaDropSource::~MediaDropSource() = default;

inline Microsoft::WRL::ComPtr<MediaDataObject> CreateMediaDrag(
    const MediaRecord& record,
    std::function<bool()> available,
    std::shared_ptr<MediaExports> exports,
    std::shared_ptr<PreparedPrivateMediaFile> private_file = {}) {
  auto object = Microsoft::WRL::Make<MediaDataObject>();
  object->available = std::move(available);
  object->exports = std::move(exports);
  object->private_file = std::move(private_file);
  if (!object->available())
    return {};
  if (!record.text.empty()) {
    if (!object->Add(CF_UNICODETEXT, record.text.c_str(),
                     (record.text.size() + 1) * sizeof(wchar_t)))
      return {};
    return object;
  }
  std::filesystem::path path;
  if (object->private_file) {
    if (object->private_file->path.empty() || !object->private_file->signal ||
        object->private_file->signal->canceled)
      return {};
    object->private_consumer =
        PrivateMediaConsumer::Acquire(object->private_file);
    if (!object->private_consumer)
      return {};
    path = object->private_file->path;
  } else {
    path = record.image.empty() ? record.path
                                : object->exports->Image(record, MediaNow());
    auto inspected = InspectDownloadPath(path, false);
    if (inspected.state != DownloadFileState::kPresent ||
        (record.image.empty() && inspected.identity != record.identity))
      return {};
    object->file = std::move(inspected);
    path = object->file.canonical_path;
  }
  if (!object->AddFile(path))
    return {};
  return object;
}

inline bool MediaDataObject::AddFile(const std::filesystem::path& path) {
  const auto& value = path.native();
  std::vector<uint8_t> bytes(sizeof(DROPFILES) +
                             (value.size() + 2) * sizeof(wchar_t));
  DROPFILES drop{};
  drop.pFiles = sizeof(DROPFILES);
  drop.fWide = TRUE;
  const auto header =
      std::bit_cast<std::array<uint8_t, sizeof(DROPFILES)>>(drop);
  std::ranges::copy(header, bytes.begin());
  std::ranges::transform(
      std::as_bytes(std::span(value)), bytes.begin() + sizeof(DROPFILES),
      [](std::byte byte) { return std::to_integer<uint8_t>(byte); });
  return Add(CF_HDROP, bytes.data(), bytes.size());
}

}  // namespace aven::windows

#endif  // AVEN_WINDOWS_CHROMIUM_MEDIA_DRAG_H_
