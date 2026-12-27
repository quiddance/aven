#ifndef AVEN_WINDOWS_WINUI_WORKSPACE_RESTORE_H_
#define AVEN_WINDOWS_WINUI_WORKSPACE_RESTORE_H_

#include "AvenPrompt.h"
#include "BookmarkSources.h"
#include "SettingsStyle.h"

namespace aven::winui {

class WorkspaceRestore : public std::enable_shared_from_this<WorkspaceRestore> {
 public:
  WorkspaceRestore(HWND settings,
                   void* context,
                   WorkspaceExportCallbacks callbacks,
                   std::weak_ptr<int> owner,
                   Button export_button)
      : settings_(settings),
        context_(context),
        callbacks_(callbacks),
        owner_(std::move(owner)),
        export_(export_button) {}

  bool Mount(const StackPanel& section) {
    if (!reader_.preview || !reader_.apply || !reader_.close)
      return false;
    Label(false);
    section.Children().Append(
        SettingsCard(SettingsRow(L"Restore a workspace backup", action_)));
    Automation::AutomationProperties::SetLiveSetting(
        status_, Automation::Peers::AutomationLiveSetting::Polite);
    status_.Visibility(Visibility::Collapsed);
    section.Children().Append(status_);
    action_.Click([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock(); self && self->action_.IsEnabled())
        self->Start(self->staged_ ? AVEN_RESTORE_CANCEL : kReview);
    });
    return true;
  }

  bool Busy() const { return busy_; }

  void Show(bool visible) {
    visible_ = visible;
    if (!visible_)
      Dismiss();
    else if (action_.IsEnabled())
      Start(AVEN_RESTORE_QUERY);
  }

  void Enable(bool enabled) { action_.IsEnabled(enabled && !busy_); }

  bool Dismiss() {
    if (!dialog_)
      return false;
    dialog_.Hide();
    return true;
  }

 private:
  static constexpr int32_t kReview = -1;

  struct Reader {
    // Use only the loaded Core and preserve the Settings callback layout.
    HMODULE module = GetModuleHandleW(L"AvenCoreDesktopBridge.dll");
    decltype(&aven_core_workspace_restore_preview) preview =
        module
            ? reinterpret_cast<decltype(preview)>(
                  GetProcAddress(module, "aven_core_workspace_restore_preview"))
            : nullptr;
    decltype(&aven_core_workspace_restore) apply =
        module ? reinterpret_cast<decltype(apply)>(
                     GetProcAddress(module, "aven_core_workspace_restore"))
               : nullptr;
    decltype(&aven_core_workspace_restore_close) close =
        module
            ? reinterpret_cast<decltype(close)>(
                  GetProcAddress(module, "aven_core_workspace_restore_close"))
            : nullptr;
  };

  static HRESULT Choose(HWND parent, std::wstring& path) {
    winrt::com_ptr<IFileOpenDialog> dialog;
    HRESULT result = CoCreateInstance(
        __uuidof(FileOpenDialog), nullptr, CLSCTX_INPROC_SERVER,
        __uuidof(IFileOpenDialog), dialog.put_void());
    if (FAILED(result))
      return result;
    const COMDLG_FILTERSPEC filter = {L"Aven workspace", L"*.json"};
    if (FAILED(result = dialog->SetTitle(L"Restore Aven Backup")) ||
        FAILED(result = dialog->SetFileTypes(1, &filter)) ||
        FAILED(result = dialog->SetOptions(
                   FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST | FOS_FILEMUSTEXIST |
                   FOS_DONTADDTORECENT | FOS_NOCHANGEDIR |
                   FOS_NODEREFERENCELINKS)) ||
        FAILED(result = dialog->Show(parent)))
      return result;
    winrt::com_ptr<IShellItem> file;
    if (FAILED(result = dialog->GetResult(file.put())))
      return result;
    wchar_t* selected = nullptr;
    if (FAILED(result = file->GetDisplayName(SIGDN_FILESYSPATH, &selected)))
      return result;
    path = selected;
    CoTaskMemFree(selected);
    return S_OK;
  }

  void Label(bool staged) {
    staged_ = staged;
    action_.Content(
        box_value(staged ? L"Cancel Restore" : L"Restore Aven Backup…"));
    Name(action_, staged ? L"Cancel Restore" : L"Restore Aven Backup");
  }

  void Message(const std::wstring& text) {
    status_.Text(text);
    status_.Visibility(text.empty() ? Visibility::Collapsed
                                    : Visibility::Visible);
    if (text.empty())
      return;
    using namespace Automation::Peers;
    try {
      auto peer = FrameworkElementAutomationPeer::FromElement(status_);
      if (!peer)
        peer = FrameworkElementAutomationPeer::CreatePeerForElement(status_);
      if (peer)
        peer.RaiseAutomationEvent(AutomationEvents::LiveRegionChanged);
    } catch (const hresult_error&) {
      // The result must survive a disconnected accessibility client.
    }
  }

  void Finish(const std::wstring& text, bool focus = true) {
    if (owner_.expired())
      return;
    busy_ = false;
    export_.IsEnabled(true);
    action_.IsEnabled(true);
    Message(text);
    if (focus && visible_ && !owner_.expired() && action_.IsLoaded() &&
        GetForegroundWindow() == settings_)
      action_.Focus(FocusState::Programmatic);
  }

  void Start(int32_t operation) {
    if (owner_.expired() || !visible_ || busy_)
      return;
    busy_ = true;
    if (!action_.DispatcherQueue().TryEnqueue(
            [weak = weak_from_this(), operation] {
              auto self = weak.lock();
              if (!self || self->owner_.expired())
                return;
              if (!self->visible_)
                return self->Finish(L"", false);
              std::wstring path;
              if (operation == kReview) {
                if (GetForegroundWindow() != self->settings_ ||
                    !self->action_.IsLoaded())
                  return self->Finish(L"", false);
                const auto result = Choose(self->settings_, path);
                if (result == HRESULT_FROM_WIN32(ERROR_CANCELLED))
                  return self->Finish(L"");
                if (FAILED(result))
                  return self->Finish(
                      L"Could not choose a file. Try a local backup.");
              }
              self->Run(operation, std::move(path), {});
            }))
      Finish(L"Could not start the restore. Try again.");
  }

  void Run(int32_t operation, std::wstring path, std::shared_ptr<void> plan) {
    if (owner_.expired())
      return;
    if (!visible_)
      return Finish(L"", false);
    // Confirm the foreground Settings owner again after each modal UI.
    std::wstring root;
    std::shared_ptr<void> snapshot(
        callbacks_.capture(context_, settings_, &root,
                           [](void* sink, const wchar_t* value) {
                             *static_cast<std::wstring*>(sink) = value;
                           }),
        callbacks_.close);
    if (!snapshot || root.empty())
      return Finish(
          operation == AVEN_RESTORE_QUERY
              ? L""
              : L"Workspace unavailable. Close other edits and try again.",
          false);
    if (owner_.expired())
      return;
    action_.IsEnabled(false);
    export_.IsEnabled(false);
    if (operation != AVEN_RESTORE_QUERY)
      Message(operation == kReview               ? L"Reading workspace backup…"
              : operation == AVEN_RESTORE_CANCEL ? L"Cancelling restore…"
                                                 : L"Scheduling restore…");
    if (!owner_.expired())
      Work(weak_from_this(), action_.DispatcherQueue(), reader_, operation,
           std::move(snapshot), std::move(path), std::move(plan), generation_);
  }

  static void Summary(void* sink,
                      int32_t spaces,
                      int32_t profiles,
                      int32_t tabs,
                      int32_t archived,
                      int32_t matching,
                      const char* names) {
    *static_cast<std::wstring*>(sink) =
        L"Spaces: " + std::to_wstring(spaces) + L" (" +
        std::wstring(to_hstring(names)) + L")\nProfiles: " +
        std::to_wstring(profiles) + L" · Matching local profiles: " +
        std::to_wstring(matching) + L"\nTabs: " + std::to_wstring(tabs) +
        L" · Archived links: " + std::to_wstring(archived) +
        L"\n\nAfter saving a recovery copy, Aven will replace your workspace "
        L"when you next launch it. Matching profiles reuse local browsing "
        L"data. Tabs stay unloaded and saved Glances move to Archived Tabs.";
  }

  static fire_and_forget Work(std::weak_ptr<WorkspaceRestore> weak,
                              Microsoft::UI::Dispatching::DispatcherQueue queue,
                              Reader reader,
                              int32_t operation,
                              std::shared_ptr<void> snapshot,
                              std::wstring path,
                              std::shared_ptr<void> plan,
                              uint64_t generation) {
    int32_t result = AVEN_RESTORE_UNAVAILABLE;
    std::wstring summary;
    bool stale = false;
    try {
      co_await resume_background();
      if (operation == kReview) {
        result = reader.apply(snapshot.get(), AVEN_RESTORE_QUERY, nullptr,
                              &generation);
        if (result == AVEN_RESTORE_IDLE && path.size() > 5 &&
            !_wcsicmp(path.c_str() + path.size() - 5, L".json")) {
          bool oversized = false;
          const auto bytes = ReadLocalImport(path, 64 * 1024 * 1024, oversized);
          if (!bytes.empty()) {
            if (auto handle = reader.preview(snapshot.get(), bytes.data(),
                                             static_cast<int32_t>(bytes.size()),
                                             &summary, Summary))
              plan.reset(handle, reader.close);
          }
        }
      } else {
        result =
            reader.apply(snapshot.get(), operation, plan.get(), &generation);
        if (result == AVEN_RESTORE_STALE) {
          stale = true;
          result = reader.apply(snapshot.get(), AVEN_RESTORE_QUERY, nullptr,
                                &generation);
        }
      }
    } catch (...) {
      result = AVEN_RESTORE_UNAVAILABLE;
    }
    queue.TryEnqueue([weak, result, operation, generation, stale,
                      summary = std::move(summary), plan = std::move(plan)] {
      auto self = weak.lock();
      if (!self || self->owner_.expired())
        return;
      const bool replaced = operation == AVEN_RESTORE_QUERY && self->staged_ &&
                            self->generation_ != generation;
      self->generation_ = generation;
      if ((stale || replaced) && result == AVEN_RESTORE_SCHEDULED) {
        self->Label(true);
        return self->Finish(
            L"Another window scheduled a different restore. "
            L"It will apply on next launch.",
            stale);
      }
      if (stale && result == AVEN_RESTORE_IDLE) {
        self->Label(false);
        return self->Finish(
            L"No restore is scheduled. Review the backup again.");
      }
      if (operation == kReview && result == AVEN_RESTORE_IDLE) {
        if (!plan)
          return self->Finish(
              L"Choose a readable local Aven JSON export of "
              L"64 MB or less without private Spaces.");
        self->Confirm(summary, plan);
        return;
      }
      self->Complete(operation, result);
    });
  }

  void Complete(int32_t operation, int32_t result) {
    const bool focus = operation != AVEN_RESTORE_QUERY;
    switch (result) {
      case AVEN_RESTORE_IDLE:
        Label(false);
        return Finish(
            operation == AVEN_RESTORE_CANCEL ? L"Restore cancelled." : L"",
            focus);
      case AVEN_RESTORE_SCHEDULED:
        Label(true);
        return Finish(
            L"Restore scheduled. Quit and reopen Aven when you’re ready.",
            focus);
      case AVEN_RESTORE_FAILED:
        Label(true);
        return Finish(
            L"Restore failed. Your workspace is unchanged. Cancel "
            L"the restore or reopen Aven to retry.",
            focus);
      case AVEN_RESTORE_PROTECTED:
        return Finish(L"Aven can’t replace a workspace with private Spaces.",
                      focus);
      default:
        return Finish(
            L"Could not access the scheduled restore. Check the "
            L"workspace folder and try again.",
            focus);
    }
  }

  void Confirm(const std::wstring& summary, std::shared_ptr<void> plan) {
    if (!visible_ || !action_.XamlRoot() || GetForegroundWindow() != settings_)
      return Finish(L"Review the backup again to schedule a restore.", false);
    Message(L"");
    ContentDialog dialog;
    dialog.XamlRoot(action_.XamlRoot());
    dialog.Title(box_value(L"Replace your workspace on next launch?"));
    winui::AvenPrompt::Decorate(dialog, PromptKind::kDestructive);
    dialog.Content(SettingsText(summary.c_str()));
    dialog.PrimaryButtonText(L"Restore on Next Launch");
    dialog.CloseButtonText(L"Cancel");
    dialog.DefaultButton(ContentDialogButton::Close);
    dialog_ = dialog;
    dialog.Closed([weak = weak_from_this(), plan = std::move(plan)](
                      auto&&, const ContentDialogClosedEventArgs& args) {
      auto self = weak.lock();
      if (!self || self->owner_.expired())
        return;
      self->dialog_ = nullptr;
      if (args.Result() != ContentDialogResult::Primary)
        return self->Finish(L"");
      self->Run(AVEN_RESTORE_SCHEDULE, {}, plan);
    });
    try {
      dialog.ShowAsync();
    } catch (const hresult_error&) {
      dialog_ = nullptr;
      Finish(L"Could not review this backup. Try again.");
    }
  }

  HWND settings_;
  void* context_;
  WorkspaceExportCallbacks callbacks_;
  std::weak_ptr<int> owner_;
  Button export_, action_;
  TextBlock status_ = SettingsText(L"", 13, false, true);
  ContentDialog dialog_{nullptr};
  Reader reader_;
  uint64_t generation_ = 0;
  bool busy_ = false, staged_ = false, visible_ = false;
};

}  // namespace aven::winui
#endif
