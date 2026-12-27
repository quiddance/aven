#ifndef AVEN_WINDOWS_WINUI_WORKSPACE_EXPORT_H_
#define AVEN_WINDOWS_WINUI_WORKSPACE_EXPORT_H_

#include <shobjidl.h>

#include <memory>
#include <string>

#include "../chromium/settings_profiles_bridge.h"
#include "SettingsStyle.h"
#include "WorkspaceRestore.h"

namespace aven::winui {

class WorkspaceExport : public std::enable_shared_from_this<WorkspaceExport> {
 public:
  WorkspaceExport(HWND settings,
                  void* context,
                  WorkspaceExportCallbacks callbacks,
                  std::weak_ptr<int> owner)
      : settings_(settings),
        context_(context),
        callbacks_(callbacks),
        owner_(std::move(owner)) {}

  void Mount(const StackPanel& section) {
    button_.Content(box_value(L"Export Aven Data\u2026"));
    Name(button_, L"Export Aven Data");
    section.Children().Append(
        SettingsCard(SettingsRow(L"Save a workspace backup", button_)));
    section.Children().Append(
        SettingsText(L"Private Spaces and their profiles are excluded. The "
                     L"JSON file contains your regular tabs and settings.",
                     13, false, true));
    Automation::AutomationProperties::SetLiveSetting(
        status_, Automation::Peers::AutomationLiveSetting::Polite);
    status_.Visibility(Visibility::Collapsed);
    section.Children().Append(status_);
    button_.Click([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock();
          self && !self->owner_.expired() && !self->Picking())
        self->QueuePicker();
    });
    restore_ = std::make_shared<WorkspaceRestore>(settings_, context_,
                                                  callbacks_, owner_, button_);
    if (!restore_->Mount(section))
      restore_.reset();
  }

  bool Picking() const {
    return (pending_ || Restoring()) && !owner_.expired();
  }
  bool HasRestore() const { return restore_ != nullptr; }
  bool Restoring() const { return restore_ && restore_->Busy(); }
  bool DismissRestore() { return restore_ && restore_->Dismiss(); }
  void ShowRestore(bool visible) {
    if (restore_)
      restore_->Show(visible);
  }

 private:
  static HRESULT Destination(HWND owner, std::wstring& path) {
    winrt::com_ptr<IFileSaveDialog> dialog;
    HRESULT result = CoCreateInstance(
        __uuidof(FileSaveDialog), nullptr, CLSCTX_INPROC_SERVER,
        __uuidof(IFileSaveDialog), dialog.put_void());
    if (FAILED(result))
      return result;
    const COMDLG_FILTERSPEC filter = {L"Aven workspace", L"*.json"};
    if (FAILED(result = dialog->SetTitle(L"Export Aven Data")) ||
        FAILED(result = dialog->SetFileTypes(1, &filter)) ||
        FAILED(result = dialog->SetDefaultExtension(L"json")) ||
        FAILED(result = dialog->SetFileName(L"Aven Workspace.json")) ||
        FAILED(result = dialog->SetOptions(
                   FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST |
                   FOS_OVERWRITEPROMPT | FOS_STRICTFILETYPES |
                   FOS_DONTADDTORECENT | FOS_NOCHANGEDIR |
                   FOS_NODEREFERENCELINKS)) ||
        FAILED(result = dialog->Show(owner)))
      return result;
    winrt::com_ptr<IShellItem> item;
    if (FAILED(result = dialog->GetResult(item.put())))
      return result;
    wchar_t* raw = nullptr;
    if (FAILED(result = item->GetDisplayName(SIGDN_FILESYSPATH, &raw)))
      return result;
    path = raw;
    CoTaskMemFree(raw);
    return S_OK;
  }

  // Compare the resolved directories so a junction or short-name alias
  // cannot turn an export into a write to the active browser profile.
  static std::wstring Directory(const std::wstring& path) {
    winrt::handle dir(CreateFileW(
        path.c_str(), FILE_READ_ATTRIBUTES,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
        OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, nullptr));
    if (!dir)
      return {};
    std::wstring name(32768, L'\0');
    auto length = GetFinalPathNameByHandleW(dir.get(), name.data(),
                                            static_cast<DWORD>(name.size()),
                                            VOLUME_NAME_GUID);
    if (!length || length >= name.size())
      return {};
    name.resize(length);
    if (name.back() != L'\\')
      name += L'\\';
    return name;
  }

  enum class Result { kSaved, kInvalid, kFailed };

  static Result Save(const std::wstring& path,
                     const std::wstring& root,
                     void* snapshot,
                     WorkspaceExportCallbacks callbacks) {
    const auto slash = path.find_last_of(L'\\');
    if (root.empty() || slash == std::wstring::npos || slash < 2 ||
        path[1] != L':' || path[2] != L'\\' ||
        path.find(L':', 2) != std::wstring::npos || path.size() <= slash + 6 ||
        _wcsicmp(path.c_str() + path.size() - 5, L".json"))
      return Result::kInvalid;
    const auto data = Directory(root);
    const auto folder = Directory(path.substr(0, slash == 2 ? 3 : slash));
    if (data.empty() || folder.empty() ||
        !_wcsnicmp(folder.c_str(), data.c_str(), data.size()))
      return Result::kInvalid;
    const auto target = folder + path.substr(slash + 1);
    const auto attrs = GetFileAttributesW(target.c_str());
    const bool replace = attrs != INVALID_FILE_ATTRIBUTES;
    if (replace &&
        (attrs & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT |
                  FILE_ATTRIBUTE_READONLY | FILE_ATTRIBUTE_SYSTEM)))
      return Result::kInvalid;
    if (!replace && GetLastError() != ERROR_FILE_NOT_FOUND)
      return Result::kFailed;
    GUID id{};
    wchar_t guid[40]{};
    if (FAILED(CoCreateGuid(&id)) || !StringFromGUID2(id, guid, 40))
      return Result::kFailed;
    const auto temporary = folder + L".aven-" + guid + L".tmp";
    winrt::handle file(CreateFileW(temporary.c_str(), GENERIC_WRITE, 0, nullptr,
                                   CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr));
    if (!file)
      return Result::kFailed;
    const bool written = callbacks.write(
        snapshot, file.get(),
        [](void* sink, const uint8_t* bytes, int32_t count) -> int32_t {
          DWORD length = 0;
          return count > 0 &&
                 WriteFile(sink, bytes, static_cast<DWORD>(count), &length,
                           nullptr) &&
                 length == static_cast<DWORD>(count) && FlushFileBuffers(sink);
        });
    file.close();
    if (written && MoveFileExW(temporary.c_str(), target.c_str(),
                               MOVEFILE_WRITE_THROUGH |
                                   (replace ? MOVEFILE_REPLACE_EXISTING : 0)))
      return Result::kSaved;
    DeleteFileW(temporary.c_str());
    return Result::kFailed;
  }

  static fire_and_forget Write(
      std::weak_ptr<WorkspaceExport> weak,
      Microsoft::UI::Dispatching::DispatcherQueue queue,
      WorkspaceExportCallbacks callbacks,
      std::shared_ptr<void> snapshot,
      std::wstring path,
      std::wstring root) {
    Result result = Result::kFailed;
    try {
      co_await resume_background();
      result = Save(path, root, snapshot.get(), callbacks);
    } catch (...) {
      result = Result::kFailed;
    }
    queue.TryEnqueue([weak, result, path = std::move(path)] {
      auto self = weak.lock();
      if (!self || self->owner_.expired())
        return;
      if (result == Result::kSaved)
        self->Finish(L"Saved to " + path);
      else if (result == Result::kInvalid)
        self->Finish(
            L"Choose a local JSON file outside Aven\u2019s browser data "
            L"folder.");
      else
        self->Finish(L"Could not save the workspace. Try a different folder.");
    });
  }

  void Finish(const std::wstring& text) {
    pending_ = false;
    if (owner_.expired())
      return;
    const bool picker = button_.IsEnabled();
    button_.IsEnabled(true);
    if (restore_)
      restore_->Enable(true);
    status_.Text(text);
    status_.Visibility(text.empty() ? Visibility::Collapsed
                                    : Visibility::Visible);
    if (picker && GetForegroundWindow() == settings_ && button_.IsLoaded())
      button_.Focus(FocusState::Programmatic);
  }

  void QueuePicker() {
    pending_ = true;
    if (restore_)
      restore_->Enable(false);
    status_.Visibility(Visibility::Collapsed);
    if (!button_.DispatcherQueue().TryEnqueue([weak = weak_from_this()] {
          auto self = weak.lock();
          if (self && !self->owner_.expired())
            self->Pick();
        }))
      Finish(L"Could not open the Save dialog. Try again.");
  }

  void Pick() {
    if (GetForegroundWindow() != settings_ || !button_.IsLoaded()) {
      Finish(L"");
      return;
    }
    std::wstring path, root;
    const HRESULT result = Destination(settings_, path);
    if (owner_.expired())
      return;
    if (result == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
      Finish(L"");
      return;
    }
    if (FAILED(result)) {
      Finish(L"Could not select a file. Try a local folder.");
      return;
    }
    std::shared_ptr<void> snapshot(
        callbacks_.capture(context_, settings_, &root,
                           [](void* sink, const wchar_t* value) {
                             *static_cast<std::wstring*>(sink) = value;
                           }),
        callbacks_.close);
    if (!snapshot || root.empty()) {
      Finish(L"Workspace unavailable. Reopen Settings and try again.");
      return;
    }
    button_.IsEnabled(false);
    status_.Text(L"Saving workspace\u2026");
    status_.Visibility(Visibility::Visible);
    Write(weak_from_this(), button_.DispatcherQueue(), callbacks_,
          std::move(snapshot), std::move(path), std::move(root));
  }

  HWND settings_;
  void* context_;
  WorkspaceExportCallbacks callbacks_;
  std::weak_ptr<int> owner_;
  bool pending_ = false;
  Button button_;
  std::shared_ptr<WorkspaceRestore> restore_;
  TextBlock status_ = SettingsText(L"", 13, false, true);
};

}  // namespace aven::winui
#endif
