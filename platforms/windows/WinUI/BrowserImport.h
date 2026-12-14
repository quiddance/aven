#ifndef AVEN_WINDOWS_WINUI_BROWSER_IMPORT_H_
#define AVEN_WINDOWS_WINUI_BROWSER_IMPORT_H_

#include "BookmarkSources.h"
#include "SettingsStyle.h"

namespace aven::winui {

class BrowserImport : public std::enable_shared_from_this<BrowserImport> {
 public:
  BrowserImport(HWND settings,
                void* context,
                BookmarkImportCallbacks callbacks,
                std::weak_ptr<int> owner)
      : settings_(settings),
        context_(context),
        callbacks_(callbacks),
        owner_(std::move(owner)) {}

  void Mount(const StackPanel& section) {
    section.Spacing(10);
    section.Children().Append(SettingsText(L"Workspace data", 15, true));
    launch_.Content(box_value(L"Import Browser Data\u2026"));
    Name(launch_, L"Import Browser Data");
    landing_ = SettingsCard(SettingsRow(L"Import bookmarks as pins", launch_));
    section.Children().Append(landing_);
    StackPanel body;
    body.Spacing(12);
    body.Children().Append(SettingsText(L"Import bookmarks", 14, true));
    body.Children().Append(
        SettingsText(L"Add pins and folders to one Space. Existing pins and "
                     L"source files stay unchanged.",
                     13, false, true));
    source_.Items().Append(box_value(L"From a file"));
    for (const auto& browser : kImportBrowsers)
      source_.Items().Append(box_value(browser.name));
    for (auto combo : {source_, profiles_, spaces_}) {
      combo.HorizontalAlignment(HorizontalAlignment::Stretch);
      combo.MinWidth(0);
    }
    Configure(source_, L"Import from");
    Configure(profiles_, L"Source profile");
    Configure(spaces_, L"Destination Space and profile");
    spaces_.PlaceholderText(L"Choose a Space");
    pick_.Content(box_value(L"Choose File\u2026"));
    Name(pick_, L"Choose bookmark file");
    inputs_.Spacing(10);
    inputs_.Children().Append(source_);
    inputs_.Children().Append(profiles_);
    inputs_.Children().Append(pick_);
    inputs_.Children().Append(file_);
    inputs_.Children().Append(spaces_);
    body.Children().Append(inputs_);
    Automation::AutomationProperties::SetLiveSetting(
        message_, Automation::Peers::AutomationLiveSetting::Polite);
    body.Children().Append(message_);
    StackPanel actions;
    actions.Spacing(8);
    actions.Orientation(Orientation::Horizontal);
    actions.HorizontalAlignment(HorizontalAlignment::Right);
    actions.Children().Append(cancel_);
    actions.Children().Append(action_);
    body.Children().Append(actions);
    editor_ = SettingsCard(body, {16, 14, 16, 14});
    editor_.Visibility(Visibility::Collapsed);
    section.Children().Append(editor_);
    auto weak = weak_from_this();
    launch_.Click([weak](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->Begin();
    });
    source_.SelectionChanged([weak](auto&&, auto&&) {
      if (auto self = weak.lock(); self && self->Editing())
        self->ChangeSource();
    });
    for (auto combo : {spaces_, profiles_})
      combo.SelectionChanged([weak](auto&&, auto&&) {
        if (auto self = weak.lock(); self && self->Editing())
          self->UpdateAction();
      });
    pick_.Click([weak](auto&&, auto&&) {
      if (auto self = weak.lock(); self && self->Editing())
        self->QueuePicker();
    });
    cancel_.Click([weak](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->Dismiss();
    });
    action_.Click([weak](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->Advance();
    });
  }

  bool Dismiss(bool focus = true) {
    if (step_ == Step::kClosed)
      return false;
    if (focus) {
      for (auto combo : {source_, profiles_, spaces_}) {
        if (combo.IsDropDownOpen()) {
          combo.IsDropDownOpen(false);
          return true;
        }
      }
    }
    ++operation_;
    step_ = Step::kClosed;
    draft_.reset();
    files_.clear();
    targets_.clear();
    selected_ = {};
    origin_.clear();
    spaces_.Items().Clear();
    profiles_.Items().Clear();
    source_.SelectedIndex(-1);
    file_.Text(L"");
    editor_.Visibility(Visibility::Collapsed);
    landing_.Visibility(Visibility::Visible);
    if (focus)
      launch_.Focus(FocusState::Programmatic);
    return true;
  }

  bool Reviewing(const char* space) const {
    return !owner_.expired() && step_ == Step::kReview && space &&
           selected_.id == space && draft_ != nullptr;
  }

 private:
  enum class Step { kClosed, kChoose, kReading, kReview, kDone };
  struct Target {
    std::string id, profile;
    std::wstring label;
  };
  struct Counts {
    int32_t pins = 0, folders = 0, duplicates = 0, skipped = 0;
    static void Copy(void* sink,
                     int32_t pins,
                     int32_t folders,
                     int32_t duplicates,
                     int32_t skipped) {
      *static_cast<Counts*>(sink) = {pins, folders, duplicates, skipped};
    }
    std::wstring Summary() const {
      return Number(pins, L"pin") + L"  \u00b7  " +
             Number(folders, L"new folder") + L"\n" +
             Number(duplicates, L"duplicate") + L"  \u00b7  " +
             std::to_wstring(skipped) + L" skipped";
    }
    static std::wstring Number(int32_t n, const wchar_t* noun) {
      return std::to_wstring(n) + L" " + noun + (n == 1 ? L"" : L"s");
    }
  };
  static void Configure(const ComboBox& box, const wchar_t* name) {
    box.Header(box_value(name));
    Name(box, name);
  }
  bool Editing() const { return !owner_.expired() && step_ == Step::kChoose; }

  void Message(const std::wstring& text) {
    message_.Text(text);
    message_.Visibility(text.empty() ? Visibility::Collapsed
                                     : Visibility::Visible);
  }
  void Begin() {
    if (owner_.expired() || step_ != Step::kClosed)
      return;
    const bool read = callbacks_.targets(
        context_, settings_, &targets_,
        [](void* sink, const char* id, const char* profile, const char* name,
           const char* profile_name) {
          auto& rows = *static_cast<std::vector<Target>*>(sink);
          rows.push_back({id, profile,
                          std::wstring(to_hstring(name)) + L"  \u2014  " +
                              std::wstring(to_hstring(profile_name))});
        });
    if (owner_.expired())
      return;
    if (!read)
      targets_.clear();
    for (const auto& row : targets_)
      spaces_.Items().Append(box_value(hstring(row.label)));
    if (targets_.size() == 1)
      spaces_.SelectedIndex(0);
    landing_.Visibility(Visibility::Collapsed);
    editor_.Visibility(Visibility::Visible);
    source_.SelectedIndex(0);
    step_ = Step::kChoose;
    inputs_.Visibility(Visibility::Visible);
    EnableInputs(!targets_.empty());
    action_.Content(box_value(L"Review"));
    cancel_.Content(box_value(L"Cancel"));
    cancel_.Visibility(Visibility::Visible);
    ChangeSource();
    if (targets_.empty()) {
      Message(
          L"No regular Space is available. Create a regular Space before "
          L"importing.");
      cancel_.Focus(FocusState::Programmatic);
    } else {
      source_.Focus(FocusState::Programmatic);
    }
  }
  void EnableInputs(bool enabled) {
    source_.IsEnabled(enabled);
    spaces_.IsEnabled(enabled);
    pick_.IsEnabled(enabled);
    profiles_.IsEnabled(enabled && !files_.empty());
  }

  void ChangeSource() {
    files_.clear();
    profiles_.Items().Clear();
    const int index = source_.SelectedIndex();
    const bool direct =
        index > 0 && static_cast<size_t>(index) <= std::size(kImportBrowsers);
    pick_.Visibility(direct ? Visibility::Collapsed : Visibility::Visible);
    profiles_.Visibility(direct ? Visibility::Visible : Visibility::Collapsed);
    file_.Visibility(direct ? Visibility::Collapsed : Visibility::Visible);
    if (direct) {
      files_ = BrowserBookmarkFiles(kImportBrowsers[index - 1]);
      for (const auto& file : files_)
        profiles_.Items().Append(box_value(hstring(file.name)));
      profiles_.IsEnabled(!files_.empty());
      profiles_.SelectedIndex(files_.empty() ? -1 : 0);
      Message(files_.empty()
                  ? L"No local bookmark files found. Try a file export instead."
                  : L"");
    } else {
      file_.Text(L"Bookmark HTML, Markdown links or Chromium bookmark JSON");
      Message(L"");
    }
    UpdateAction();
  }

  // A modal file dialog must not block the button's UI Automation Invoke.
  void QueuePicker() {
    if (picker_pending_)
      return;
    picker_pending_ = true;
    if (!pick_.DispatcherQueue().TryEnqueue(
            [weak = weak_from_this(), token = operation_] {
              auto self = weak.lock();
              if (!self)
                return;
              if (self->Editing() && self->operation_ == token &&
                  self->source_.SelectedIndex() == 0 &&
                  GetForegroundWindow() == self->settings_)
                self->Pick();
              self->picker_pending_ = false;
            })) {
      picker_pending_ = false;
      Message(L"Could not open the picker. Try again.");
    }
  }

  void Pick() {
    BookmarkSource file;
    const auto token = operation_;
    const HRESULT result = PickBookmarkFile(settings_, file);
    if (!Editing() || token != operation_ ||
        result == HRESULT_FROM_WIN32(ERROR_CANCELLED))
      return;
    files_.clear();
    if (SUCCEEDED(result)) {
      files_.push_back(std::move(file));
      file_.Text(files_.front().name);
      Message(L"");
    } else {
      file_.Text(L"");
      Message(L"Choose a local HTML, Markdown or Chromium bookmark file.");
    }
    UpdateAction();
  }
  size_t SourceIndex() const {
    return source_.SelectedIndex() == 0
               ? 0
               : static_cast<size_t>(profiles_.SelectedIndex());
  }
  bool Ready() const {
    return Editing() && SourceIndex() < files_.size() &&
           static_cast<size_t>(spaces_.SelectedIndex()) < targets_.size();
  }
  void UpdateAction() { action_.IsEnabled(Ready()); }

  void Advance() {
    if (owner_.expired())
      return;
    if (step_ == Step::kDone) {
      Dismiss();
    } else if (step_ == Step::kReview) {
      Apply(true);
    } else if (Ready()) {
      selected_ = targets_[spaces_.SelectedIndex()];
      const auto& file = files_[SourceIndex()];
      origin_ = source_.SelectedIndex() == 0
                    ? file.name
                    : std::wstring(
                          kImportBrowsers[source_.SelectedIndex() - 1].name) +
                          L" \u00b7 " + file.name;
      step_ = Step::kReading;
      EnableInputs(false);
      action_.IsEnabled(false);
      Message(L"Reading bookmarks\u2026");
      Read(weak_from_this(), action_.DispatcherQueue(), ++operation_, file,
           callbacks_);
    }
  }

  static fire_and_forget Read(std::weak_ptr<BrowserImport> weak,
                              Microsoft::UI::Dispatching::DispatcherQueue queue,
                              uint64_t token,
                              BookmarkSource file,
                              BookmarkImportCallbacks callbacks) {
    try {
      co_await resume_background();
      auto result = ReadBookmarks(file, callbacks);
      queue.TryEnqueue([weak, token, result = std::move(result)] {
        auto self = weak.lock();
        if (!self || self->owner_.expired() || self->operation_ != token)
          return;
        self->draft_ = result.draft;
        if (self->draft_)
          self->Apply(false);
        else
          self->Retry(result.error);
      });
    } catch (...) {
      queue.TryEnqueue([weak, token] {
        if (auto self = weak.lock();
            self && !self->owner_.expired() && self->operation_ == token)
          self->Retry(L"Could not read this file. Try another export.");
      });
    }
  }

  void Retry(const std::wstring& message) {
    draft_.reset();
    step_ = Step::kChoose;
    inputs_.Visibility(Visibility::Visible);
    EnableInputs(true);
    action_.Content(box_value(L"Review"));
    UpdateAction();
    Message(message);
    source_.Focus(FocusState::Programmatic);
  }

  void Apply(bool commit) {
    Counts counts;
    const auto data = draft_;
    const auto token = operation_;
    const bool ok = callbacks_.apply(
        context_, settings_, data.get(), selected_.id.c_str(),
        selected_.profile.c_str(), commit, &counts, Counts::Copy);
    if (owner_.expired() || token != operation_)
      return;
    if (!ok) {
      Retry(
          L"Could not apply this import. Check the Space and review again, or "
          L"reopen Import Browser Data.");
      return;
    }
    const bool done = commit || !counts.pins;
    step_ = done ? Step::kDone : Step::kReview;
    inputs_.Visibility(Visibility::Collapsed);
    if (done) {
      draft_.reset();
      cancel_.Visibility(Visibility::Collapsed);
    }
    std::wstring title = commit        ? L"Imported into "
                         : counts.pins ? L"Import into "
                                       : L"No new pins for ";
    Message(title + selected_.label + L"\n" + origin_ + L"\n\n" +
            counts.Summary());
    action_.Content(box_value(done ? L"Done" : L"Import"));
    action_.IsEnabled(true);
    action_.Focus(FocusState::Programmatic);
  }

  HWND settings_;
  void* context_;
  BookmarkImportCallbacks callbacks_;
  std::weak_ptr<int> owner_;
  Step step_ = Step::kClosed;
  uint64_t operation_ = 0;
  bool picker_pending_ = false;
  std::vector<Target> targets_;
  std::vector<BookmarkSource> files_;
  Target selected_;
  std::wstring origin_;
  std::shared_ptr<void> draft_;
  Border editor_{nullptr}, landing_{nullptr};
  StackPanel inputs_;
  ComboBox source_, profiles_, spaces_;
  Button launch_, pick_, action_, cancel_;
  TextBlock file_ = SettingsText(L"", 13, false, true);
  TextBlock message_ = SettingsText(L"");
};

}  // namespace aven::winui
#endif
