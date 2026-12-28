#ifndef AVEN_WINDOWS_WINUI_BROWSER_IMPORT_H_
#define AVEN_WINDOWS_WINUI_BROWSER_IMPORT_H_

#include <map>

#include "BrowserProfileSources.h"
#include "ChromiumTabSources.h"
#include "FirefoxProfileSources.h"
#include "SettingsStyle.h"

namespace aven::winui {

class BrowserImport : public std::enable_shared_from_this<BrowserImport> {
 public:
  enum class Scope { kAll, kSetup };

  BrowserImport(HWND settings,
                void* context,
                BookmarkImportCallbacks callbacks,
                std::weak_ptr<int> owner,
                Scope scope = Scope::kAll)
      : settings_(settings),
        context_(context),
        callbacks_(callbacks),
        owner_(std::move(owner)),
        setup_(scope == Scope::kSetup) {}

  ~BrowserImport() {
    if (history_timer_)
      history_timer_.Stop();
    if (cancelled_)
      cancelled_->store(true);
  }

  void Mount(const StackPanel& section) {
    const bool setup_dia = setup_ && dia_ && callbacks_.profiles();
    section.Spacing(10);
    section.Children().Append(SettingsText(L"Workspace data", 15, true));
    launch_.Content(box_value(L"Import Browser Data\u2026"));
    Name(launch_, L"Import Browser Data");
    landing_ = SettingsCard(SettingsRow(
        setup_ && !firefox_
            ? (setup_dia ? L"Bookmarks and Dia Spaces" : L"Bookmarks")
            : L"Bookmarks and browser profiles",
        launch_));
    section.Children().Append(landing_);
    StackPanel body;
    body.Spacing(12);
    // Automation focus can move without requesting a keyboard scroll.
    const auto reveal = [](auto&&, const RoutedEventArgs& event) {
      if (auto field = event.OriginalSource().try_as<Control>();
          field && field.FocusState() != FocusState::Pointer) {
        BringIntoViewOptions options;
        options.AnimationDesired(false);
        field.StartBringIntoView(options);
      }
    };
    launch_.GotFocus(reveal);
    body.GotFocus(reveal);
    body.RenderTransform(offset_);
    body_ = body;
    body.Children().Append(SettingsText(L"Import Browser Data", 14, true));
    body.Children().Append(SettingsText(
        setup_ && firefox_
            ? L"Add bookmarks to an existing Space or import supported tabs "
              L"into new profiles. Close the source browser first."
        : setup_ && !setup_dia
            ? L"Add bookmarks to an existing Space. Close the source browser "
              L"first. Your original bookmarks stay in place. Extensions and "
              L"their settings are excluded."
        : setup_dia
            ? L"Add bookmarks to an existing Space or import a Dia export as "
              L"new Spaces. Close the source browser first. Your original data "
              L"stays in place. Extensions and their settings are excluded."
            : L"Import bookmarks, supported Spaces and available site icons. "
              L"Close the source browser first. Source files and existing work "
              L"stay intact.",
        13, false, true));
    body.Children().Append(SettingsText(
        L"Windows import skips saved passwords and cookies. Existing passwords "
        L"stay unchanged. You may need to sign in again on websites.",
        13));
    source_.Items().Append(box_value(L"Bookmark file"));
    if (setup_) {
      if (callbacks_.candidate) {
        source_.Items().Append(box_value(L"Chromium profile folder"));
        source_.Items().Append(box_value(L"Installed browsers"));
        if (setup_dia)
          source_.Items().Append(box_value(L"Dia Markdown export"));
      }
    } else if (callbacks_.profiles()) {
      for (const auto* name : {L"Chromium profile folder",
                               L"Opera profile folder", L"Zen profile folder",
                               L"Arc sidebar export", L"Dia Markdown export",
                               L"Zen session export", L"Installed browsers"})
        source_.Items().Append(box_value(name));
      if (archive_reader_ && layout_reader_)
        source_.Items().Append(box_value(L"Arc archived links"));
    }
    if (firefox_) {
      firefox_index_ = static_cast<int32_t>(source_.Items().Size());
      source_.Items().Append(box_value(L"Firefox profile folder"));
      source_.Items().Append(box_value(L"Firefox recovery folder"));
    }
    if (!setup_ && callbacks_.profiles() && snapshot_time_) {
      snapshot_index_ = static_cast<int32_t>(source_.Items().Size());
      source_.Items().Append(box_value(L"Chrome or Brave saved tabs"));
      source_.Items().Append(box_value(L"Chrome or Brave previous tabs"));
    }
    for (auto combo : {source_, spaces_}) {
      combo.HorizontalAlignment(HorizontalAlignment::Stretch);
      combo.MinWidth(0);
    }
    Configure(source_, L"Import from");
    Configure(spaces_, L"Destination Space and profile");
    spaces_.PlaceholderText(L"Choose a Space");
    existing_.Content(box_value(L"Add these bookmarks to an existing Space"));
    Name(existing_, L"Add these bookmarks to an existing Space");
    inputs_.Spacing(10);
    inputs_.Children().Append(source_);
    inputs_.Children().Append(file_);
    inputs_.Children().Append(pick_);
    profile_actions_.Spacing(6);
    profile_actions_.Children().Append(profile_status_);
    for (bool include : {true, false}) {
      Button button;
      const auto label = include ? L"Select all profiles" : L"Clear profiles";
      button.Content(box_value(label));
      Name(button, label);
      button.Click([weak = weak_from_this(), include](auto&&, auto&&) {
        if (auto self = weak.lock())
          self->SelectProfiles(include);
      });
      profile_actions_.Children().Append(button);
    }
    inputs_.Children().Append(profile_actions_);
    inputs_.Children().Append(tiles_);
    if (dia_ && dia_reader_)
      MountDiaFolder();
    inputs_.Children().Append(existing_);
    history_.Content(box_value(L"Include browsing history for new profiles"));
    Name(history_, L"Include browsing history for new profiles");
    Automation::AutomationProperties::SetHelpText(history_, kHistoryLimit);
    inputs_.Children().Append(history_);
    inputs_.Children().Append(history_hint_);
    review_links_.Content(
        SettingsText(L"Review extension links for new profiles"));
    Name(review_links_, L"Review extension links for new profiles");
    Automation::AutomationProperties::SetHelpText(review_links_, kListingHint);
    inputs_.Children().Append(review_links_);
    inputs_.Children().Append(listing_hint_);
    inputs_.Children().Append(spaces_);
    result_heading_.Visibility(Visibility::Collapsed);
    result_heading_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    result_heading_.IsTabStop(true);
    result_heading_.UseSystemFocusVisuals(true);
    result_heading_.KeyDown(
        [weak = weak_from_this()](auto&&,
                                  const Input::KeyRoutedEventArgs& event) {
          if (event.Key() == Windows::System::VirtualKey::Enter) {
            if (auto self = weak.lock(); self && self->step_ == Step::kDone) {
              event.Handled(true);
              self->Advance();
            }
          }
        });
    body.Children().Append(result_heading_);
    warning_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    warning_.IsTabStop(true);
    warning_.UseSystemFocusVisuals(true);
    warning_.Visibility(Visibility::Collapsed);
    body.Children().Append(warning_);
    warnings_.HorizontalAlignment(HorizontalAlignment::Stretch);
    warnings_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    warnings_.Content(warning_rows_);
    warning_rows_.Spacing(8);
    warnings_.Visibility(Visibility::Collapsed);
    body.Children().Append(warnings_);
    body.Children().Append(inputs_);
    disclosure_.HorizontalAlignment(HorizontalAlignment::Stretch);
    disclosure_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    disclosure_.Header(box_value(L"Review Spaces"));
    Name(disclosure_, L"Review Spaces");
    disclosure_.Content(details_);
    details_.Spacing(8);
    disclosure_.Visibility(Visibility::Collapsed);
    Automation::AutomationProperties::SetLiveSetting(
        message_, Automation::Peers::AutomationLiveSetting::Polite);
    body.Children().Append(message_);
    body.Children().Append(disclosure_);
    links_.HorizontalAlignment(HorizontalAlignment::Stretch);
    links_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    links_.Content(link_rows_);
    link_rows_.Spacing(8);
    links_.Visibility(Visibility::Collapsed);
    body.Children().Append(links_);
    if (dia_ && dia_reader_)
      MountDiaProfiles(body);
    if (dia_)
      MountPins(body);
    StackPanel actions;
    actions.Spacing(8);
    actions.Orientation(Orientation::Horizontal);
    actions.HorizontalAlignment(HorizontalAlignment::Right);
    back_.Content(box_value(L"Back"));
    back_.Visibility(Visibility::Collapsed);
    actions.Children().Append(back_);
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
    const auto update = [weak](auto&&, auto&&) {
      if (auto self = weak.lock(); self && self->Editing())
        self->UpdateAction();
    };
    spaces_.SelectionChanged(update);
    existing_.Checked(update);
    existing_.Unchecked(update);
    review_links_.Unchecked([weak](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->saved_links_.clear();
    });
    source_.Loaded([weak](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->FocusSource();
    });
    tiles_.SizeChanged([weak](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->LayoutTiles();
    });
    back_.Click([weak](auto&&, auto&&) {
      if (auto self = weak.lock();
          self && !self->applying_ && self->step_ == Step::kReview) {
        if (self->SelectingSpaces() || self->Choice() == Source::kArcArchive ||
            (self->dia_ && self->Choice() == Source::kDia)) {
          self->saved_export_ = self->draft_;
          self->saved_extras_ = self->extras_;
        }
        self->saved_links_.clear();
        for (size_t i = 0; i < self->link_checks_.size(); ++i) {
          if (self->link_checks_[i].IsChecked().Value())
            self->saved_links_.push_back(self->extras_->listings.rows[i]);
        }
        self->Retry(L"");
      }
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

  bool busy() const {
    return picker_pending_ || step_ == Step::kReading || applying_;
  }
  bool Open() const { return step_ != Step::kClosed; }

  bool Dismiss(bool focus = true) {
    if (step_ == Step::kClosed)
      return false;
    if (applying_ && focus)
      return true;
    if (focus) {
      for (auto combo : {source_, spaces_}) {
        if (combo.IsDropDownOpen()) {
          combo.IsDropDownOpen(false);
          return true;
        }
      }
      for (const auto& row : dia_controls_) {
        auto menu = row.menu;
        if (menu && menu.IsDropDownOpen()) {
          menu.IsDropDownOpen(false);
          return true;
        }
      }
    }
    ++operation_;
    if (cancelled_)
      cancelled_->store(true);
    if (motion_)
      motion_.Stop();
    applying_ = false;
    ResetReview();
    step_ = Step::kClosed;
    ClearSources();
    targets_.clear();
    selected_ = {};
    origin_.clear();
    spaces_.Items().Clear();
    source_.SelectedIndex(-1);
    file_.Text(L"");
    editor_.Visibility(Visibility::Collapsed);
    landing_.Visibility(Visibility::Visible);
    if (focus)
      launch_.Focus(FocusState::Programmatic);
    return true;
  }

  bool CanResumeDia() const {
    return !busy() && Choice() == Source::kDia &&
           (saved_export_ || Reviewing(""));
  }

  void SuspendDia(bool paused) {
    disclosure_.IsEnabled(!paused);
    pins_.IsEnabled(!paused);
    EnableDiaProfiles(!paused);
  }

  bool SavingHistory(const char* profile) const {
    return profile && applying_ && include_history_ && Reviewing("") &&
           extras_ && history_index_ < extras_->history.size() &&
           extras_->history[history_index_].profile == profile;
  }

  bool Reviewing(const char* space) const {
    return !owner_.expired() && step_ == Step::kReview && space &&
           selected_.id == space && draft_ != nullptr;
  }

 private:
  friend struct SidebarSpacesTest;
  enum class Step { kClosed, kChoose, kReading, kReview, kDone };
  struct Target {
    std::string id, profile;
    std::wstring space_name, profile_name;
    bool disambiguate = false;
    bool operator==(const Target&) const = default;
    std::wstring Label() const {
      auto label = space_name + L"  \u2014  " + profile_name;
      if (disambiguate)
        label += L"\n" + std::wstring(to_hstring(id));
      return label;
    }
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
    std::wstring Summary(std::optional<int32_t> unsupported,
                         bool commit = false) const {
      auto count = ImportNumber(pins, L"pin");
      if (commit)
        count = std::to_wstring(pins) + L" of " + count + L" imported";
      auto text = count + L"  ·  " + ImportNumber(folders, L"new folder") +
                  L"\n" + ImportNumber(duplicates, L"duplicate") + L"  ·  ";
      if (!unsupported)
        return text + std::to_wstring(skipped) + L" skipped";
      text += std::to_wstring(*unsupported) + L" unsupported";
      if (skipped > *unsupported)
        text +=
            L"  ·  " + std::to_wstring(skipped - *unsupported) + L" skipped";
      return text;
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
    if (text.empty())
      return;
    using namespace Automation::Peers;
    try {
      auto peer = FrameworkElementAutomationPeer::FromElement(message_);
      if (!peer)
        peer = FrameworkElementAutomationPeer::CreatePeerForElement(message_);
      if (peer)
        peer.RaiseAutomationEvent(AutomationEvents::LiveRegionChanged);
    } catch (const hresult_error&) {
      // A disconnected accessibility client must not interrupt the import.
    }
  }

  // A first-run handoff may select Advanced before the editor is loaded.
  // Only the original presentation gets to request focus once.
  void FocusSource() {
    if (!Editing() || focus_operation_ != operation_ || !source_.IsLoaded())
      return;
    focus_operation_ = 0;
    if (GetForegroundWindow() != settings_ || !IsWindowEnabled(settings_))
      return;
    source_.Focus(FocusState::Programmatic);
    BringIntoViewOptions options;
    options.AnimationDesired(false);
    source_.StartBringIntoView(options);
  }

  std::vector<Target> ReadTargets() const {
    std::vector<Target> targets;
    const bool read = callbacks_.targets(
        context_, settings_, &targets,
        [](void* sink, const char* id, const char* profile, const char* name,
           const char* profile_name) {
          auto& rows = *static_cast<std::vector<Target>*>(sink);
          rows.push_back({id, profile, std::wstring(to_hstring(name)),
                          std::wstring(to_hstring(profile_name))});
        });
    if (!read)
      return {};
    std::map<std::wstring, size_t> counts;
    for (const auto& row : targets)
      ++counts[row.Label()];
    for (auto& row : targets)
      row.disambiguate = counts.at(row.Label()) > 1;
    return targets;
  }

 public:
  bool Begin() {
    if (owner_.expired() || step_ != Step::kClosed)
      return false;
    targets_ = ReadTargets();
    if (owner_.expired())
      return false;
    for (const auto& row : targets_) {
      const auto label = row.Label();
      if (!row.disambiguate) {
        spaces_.Items().Append(box_value(hstring(label)));
        continue;
      }
      ComboBoxItem item;
      item.Content(SettingsText(label.c_str()));
      Name(item, hstring(label));
      spaces_.Items().Append(item);
    }
    if (targets_.size() == 1)
      spaces_.SelectedIndex(0);
    landing_.Visibility(Visibility::Collapsed);
    editor_.Visibility(Visibility::Visible);
    source_.SelectedIndex(0);
    applying_ = false;
    cancel_.IsEnabled(true);
    back_.IsEnabled(true);
    step_ = Step::kChoose;
    inputs_.Visibility(Visibility::Visible);
    EnableInputs(true);
    action_.Content(box_value(L"Review"));
    cancel_.Content(box_value(L"Cancel"));
    cancel_.Visibility(Visibility::Visible);
    ChangeSource();
    focus_operation_ = operation_;
    FocusSource();
    Animate(false);
    return Editing();
  }

 private:
  enum class Source {
    kBookmarks,
    kChromium,
    kOpera,
    kZen,
    kArc,
    kDia,
    kSession,
    kInstalled,
    kArcArchive,
    kFirefox,
    kFirefoxRecovery,
    kSavedTabs,
    kPreviousTabs
  };
  Source Choice() const {
    const auto index = source_.SelectedIndex();
    if (snapshot_index_ >= 0 &&
        (index == snapshot_index_ || index == snapshot_index_ + 1))
      return index == snapshot_index_ ? Source::kSavedTabs
                                      : Source::kPreviousTabs;
    if (firefox_ && firefox_index_ >= 0 &&
        (index == firefox_index_ || index == firefox_index_ + 1))
      return index == firefox_index_ ? Source::kFirefox
                                     : Source::kFirefoxRecovery;
    if (setup_ && index == 2)
      return Source::kInstalled;
    if (setup_ && index == 3)
      return Source::kDia;
    return static_cast<Source>(index);
  }
  bool Firefox() const {
    return Choice() == Source::kFirefox || Choice() == Source::kFirefoxRecovery;
  }
  bool SavedTabs() const {
    return Choice() == Source::kSavedTabs || Choice() == Source::kPreviousTabs;
  }
  bool Folder() const {
    return Firefox() || SavedTabs() ||
           (Choice() >= Source::kChromium && Choice() <= Source::kZen);
  }

  void EnableInputs(bool enabled) {
    source_.IsEnabled(enabled);
    spaces_.IsEnabled(enabled && !targets_.empty());
    pick_.IsEnabled(enabled &&
                    (Choice() != Source::kBookmarks || !targets_.empty()));
    dia_choose_.IsEnabled(enabled);
    dia_remove_.IsEnabled(enabled);
    existing_.IsEnabled(enabled);
    history_.IsEnabled(enabled);
    review_links_.IsEnabled(enabled);
    for (const auto& child : profile_actions_.Children())
      if (auto button = child.try_as<Button>())
        button.IsEnabled(enabled);
    for (const auto& check : checks_)
      check.IsEnabled(enabled);
  }

  void ClearSources() {
    saved_export_.reset();
    saved_extras_.reset();
    saved_links_.clear();
    discovery_warning_.clear();
    dia_folder_.Visibility(Visibility::Collapsed);
    bookmark_ = {};
    rows_.clear();
    profile_actions_.Visibility(Visibility::Collapsed);
    checks_.clear();
    review_links_.IsChecked(false);
    tiles_.Children().Clear();
    history_.IsChecked(false);
    existing_.IsChecked(false);
  }

  void ChangeSource() {
    ++operation_;
    ClearSources();
    const bool installed = Choice() == Source::kInstalled;
    const auto destination =
        Firefox() ? L"Use the selected Space’s profile for the new Spaces"
                  : L"Add these bookmarks to an existing Space";
    existing_.Content(SettingsText(destination));
    Name(existing_, destination);
    Name(spaces_, Firefox() ? L"Use profile from Space"
                            : L"Destination Space and profile");
    const bool standalone = Choice() == Source::kBookmarks;
    EnableInputs(true);
    const wchar_t* title = installed  ? L"Find browsers"
                           : Folder() ? L"Choose Folder\u2026"
                                      : L"Choose File\u2026";
    pick_.Content(box_value(title));
    Name(pick_, standalone ? L"Choose bookmark file" : title);
    file_.Text(
        standalone ? L"Bookmark HTML, Markdown links or Chromium bookmark JSON"
        : installed && setup_
            ? L"Find bookmarks in Chrome, Edge, Brave or Vivaldi."
        : installed ? L"Look for available local bookmark and Zen session "
                      L"files. Select which profiles to read."
        : Choice() == Source::kFirefox
            ? L"Choose Firefox, Profiles or one profile to read the saved "
              L"tabs. "
              L"For a recovery copy, choose Firefox recovery folder instead."
        : Choice() == Source::kFirefoxRecovery
            ? L"Choose Firefox, Profiles or one profile. Read only the "
              L"recovery copy of open tabs. "
              L"It may be older than the last saved tabs."
        : Choice() == Source::kChromium ? L"Choose User Data or one profile "
                                          L"for Chrome, Edge, Brave or Vivaldi."
        : Choice() == Source::kOpera ? L"Choose Opera Stable or one profile. "
                                       L"Speed Dial and Trash are excluded."
        : Choice() == Source::kZen
            ? L"Choose Zen, Profiles or one profile. "
              L"Import sessions, bookmarks and available site icons."
        : Choice() == Source::kSavedTabs
            ? L"Close Chrome or Brave and choose User Data, Default or Profile "
              L"N. "
              L"Read the latest unencrypted regular snapshot. Bookmarks and "
              L"history stay separate."
        : Choice() == Source::kPreviousTabs
            ? L"Choose User Data, Default or Profile N to recover the previous "
              L"unencrypted regular snapshot. It may contain older pages."
        : Choice() == Source::kArcArchive
            ? L"Choose an HTML, Markdown or Chromium bookmark file containing "
              L"only archived links. The first 500 distinct eligible links go "
              L"to Archived Tabs in a new profile. No history or native Arc "
              L"archive files are read."
        : Choice() == Source::kArc ? L"Choose a sidebar JSON export. Missing "
                                     L"profile links use separate profiles."
        : Choice() == Source::kDia
            ? L"Aven can’t read Spaces directly from a Dia folder. Export "
              L"your tabs, profiles and groups as Markdown in Dia, then choose "
              L"the file here. Each Space starts with its own new profile."
            : L"Choose a Zen JSON or JSONLZ4 session. No adjacent files are "
              L"read.");
    Message(standalone && targets_.empty()
                ? L"Create a regular Space before importing a bookmark file."
                : L"");
    UpdateAction();
  }

  void LayoutTiles() {
    const int columns = tiles_.ActualWidth() >= 660   ? 3
                        : tiles_.ActualWidth() >= 420 ? 2
                                                      : 1;
    const int count = static_cast<int>(checks_.size());
    const int lines = (count + columns - 1) / columns;
    if (static_cast<int>(tiles_.ColumnDefinitions().Size()) == columns &&
        static_cast<int>(tiles_.RowDefinitions().Size()) == lines &&
        layout_current_)
      return;
    layout_current_ = true;
    tiles_.ColumnDefinitions().Clear();
    tiles_.RowDefinitions().Clear();
    for (int i = 0; i < columns; ++i)
      tiles_.ColumnDefinitions().Append(ColumnDefinition());
    for (int i = 0; i < lines; ++i) {
      RowDefinition line;
      line.Height({0, GridUnitType::Auto});
      tiles_.RowDefinitions().Append(line);
    }
    for (int i = 0; i < count; ++i) {
      const auto tile = tiles_.Children()
                            .GetAt(static_cast<uint32_t>(i))
                            .as<FrameworkElement>();
      Grid::SetRow(tile, i / columns);
      Grid::SetColumn(tile, i % columns);
    }
  }

  void SelectProfiles(bool include) {
    if (!Editing() || setup_ || checks_.size() < 2)
      return;
    updating_profiles_ = true;
    for (const auto& check : checks_)
      check.IsChecked(include);
    updating_profiles_ = false;
    UpdateAction();
  }

  void ShowSources(BrowserSources result) {
    ClearSources();
    if (setup_ && Choice() != Source::kDia && !Firefox()) {
      std::erase_if(result.rows, [](const auto& row) {
        return row.format != AVEN_BROWSER_CHROMIUM || !row.has_bookmarks;
      });
    }
    discovery_warning_ = result.error;
    rows_ = std::move(result.rows);
    for (const auto& row : rows_) {
      CheckBox check;
      check.MinWidth(0);
      check.HorizontalAlignment(HorizontalAlignment::Stretch);
      check.HorizontalContentAlignment(HorizontalAlignment::Stretch);
      check.FlowDirection(FlowDirection::RightToLeft);
      auto title = row.name;
      if (row.chrome_stores & AVEN_CHROME_ACCOUNT)
        title += (row.chrome_stores & AVEN_CHROME_LOCAL)
                     ? L" — Local and account bookmarks"
                     : L" — Account bookmarks";
      auto label = SettingsText(title.c_str());
      label.FlowDirection(FlowDirection::LeftToRight);
      check.Content(label);
      check.IsChecked(!Firefox() && rows_.size() == 1);
      Name(check, hstring(title));
      const auto update = [weak = weak_from_this()](auto&&, auto&&) {
        if (auto self = weak.lock(); self && self->Editing()) {
          self->review_links_.IsChecked(false);
          if (!self->updating_profiles_)
            self->UpdateAction();
        }
      };
      check.Checked(update);
      check.Unchecked(update);
      checks_.push_back(check);
      auto tile = SettingsCard(check, {10, 6, 10, 6});
      tile.Margin({2, 2, 2, 2});
      tiles_.Children().Append(tile);
    }
    if (!setup_ && checks_.size() > 1)
      profile_actions_.Visibility(Visibility::Visible);
    layout_current_ = false;
    LayoutTiles();
    if (!result.error.empty())
      Message(result.error);
    else if (SavedTabs())
      Message(
          L"Select the profiles to review. Each gets a new Aven profile. "
          L"Private and recently closed tabs are excluded.");
    else if (Choice() == Source::kDia && dia_reader_ && !rows_.empty())
      SetDiaFolder({});
    else if (Firefox())
      Message(rows_.empty() ? (Choice() == Source::kFirefoxRecovery
                                   ? L"No recovery copy found. Try Firefox "
                                     L"profile folder for saved tabs."
                                   : L"No saved tabs found. Try Firefox "
                                     L"recovery folder for a recovery copy.")
                            : L"Select the profiles to review. Each profile "
                              L"and container starts separately. "
                              L"Windows and groups become Spaces. Only regular "
                              L"web tabs and pins are included. "
                              L"Private tabs, sign-ins, history, bookmarks and "
                              L"extensions are excluded.");
    else if (setup_ && Choice() != Source::kDia)
      Message(rows_.empty() ? L"No supported bookmarks found. Choose a file "
                              L"or another folder."
                            : L"Select one profile and a destination Space.");
    else
      Message(rows_.empty() ? L"No supported local data found. Choose a "
                              L"readable profile or export."
                            : L"Selected profiles and Spaces are added "
                              L"separately. Existing work stays in place.");
    UpdateAction();
  }

  void MountDiaFolder() {
    dia_folder_.Spacing(6);
    dia_folder_.Visibility(Visibility::Collapsed);
    dia_folder_.Children().Append(SettingsText(
        L"Optional. Choose a Dia data folder or one profile to link Spaces. "
        L"Only profile names are used. No site data is copied.",
        13, false, true));
    dia_choose_.Content(box_value(L"Choose Dia folder…"));
    Name(dia_choose_, L"Choose Dia folder");
    dia_choose_.Click([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock(); self && self->Editing())
        self->QueuePicker(true);
    });
    dia_folder_.Children().Append(dia_choose_);
    dia_path_.TextWrapping(TextWrapping::Wrap);
    dia_folder_.Children().Append(dia_path_);
    dia_remove_.Content(box_value(L"Remove folder"));
    Name(dia_remove_, L"Remove Dia folder from this import");
    dia_remove_.Click([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock(); self && self->Editing() &&
                                   self->Choice() == Source::kDia &&
                                   !self->picker_pending_) {
        self->SetDiaFolder({});
        self->dia_choose_.Focus(FocusState::Programmatic);
      }
    });
    dia_folder_.Children().Append(dia_remove_);
    inputs_.Children().Append(dia_folder_);
  }

  void SetDiaFolder(const std::wstring& path) {
    if (!dia_reader_ || rows_.size() != 1 ||
        rows_.front().format != AVEN_BROWSER_DIA)
      return;
    saved_export_.reset();
    saved_extras_.reset();
    rows_.front().directory = path;
    dia_path_.Text(path);
    dia_remove_.Visibility(path.empty() ? Visibility::Collapsed
                                        : Visibility::Visible);
    dia_folder_.Visibility(Visibility::Visible);
    Message(path.empty() ? L"Each Space will get a separate new profile."
                         : L"Review this selection to choose which Spaces "
                           L"share a new profile.");
  }

  // A modal file dialog must not block the button's UI Automation Invoke.
  void QueuePicker(bool dia_folder = false) {
    if (picker_pending_ || !pick_.IsEnabled())
      return;
    picker_pending_ = true;
    if (!pick_.DispatcherQueue().TryEnqueue(
            [weak = weak_from_this(), token = operation_, dia_folder] {
              auto self = weak.lock();
              if (!self)
                return;
              if (self->Editing() && self->operation_ == token &&
                  GetForegroundWindow() == self->settings_)
                self->Pick(dia_folder);
              self->picker_pending_ = false;
            })) {
      picker_pending_ = false;
      Message(L"Could not open the picker. Try again.");
    }
  }

  void Pick(bool dia_folder = false) {
    const auto token = operation_;
    const auto choice = Choice();
    if (dia_folder) {
      if (choice != Source::kDia)
        return;
      std::wstring folder;
      const auto result = PickImportPath(settings_, folder, true, false);
      if (!Editing() || token != operation_ ||
          result == HRESULT_FROM_WIN32(ERROR_CANCELLED))
        return;
      if (FAILED(result))
        Message(L"Could not open the Dia folder. Try another local folder.");
      else
        SetDiaFolder(folder);
      return;
    }
    if (choice == Source::kBookmarks || choice == Source::kArcArchive) {
      BookmarkSource file;
      const auto result = PickBookmarkFile(settings_, file);
      if (!Editing() || token != operation_ ||
          result == HRESULT_FROM_WIN32(ERROR_CANCELLED))
        return;
      ClearSources();
      if (SUCCEEDED(result)) {
        bookmark_ = std::move(file);
        file_.Text(bookmark_.name);
        Message(L"");
      } else {
        file_.Text(L"");
        Message(L"Choose a local HTML, Markdown or Chromium bookmark file.");
      }
      UpdateAction();
      return;
    }
    std::wstring path;
    if (choice != Source::kInstalled) {
      const auto result = PickImportPath(settings_, path, Folder(), !Folder(),
                                         choice == Source::kDia);
      if (!Editing() || token != operation_ ||
          result == HRESULT_FROM_WIN32(ERROR_CANCELLED))
        return;
      if (FAILED(result)) {
        ClearSources();
        Retry(
            L"Could not open that selection. Try another local folder or "
            L"export.");
        return;
      }
      if (!Folder()) {
        const auto format = choice == Source::kArc   ? AVEN_BROWSER_ARC
                            : choice == Source::kDia ? AVEN_BROWSER_DIA
                                                     : AVEN_BROWSER_ZEN;
        ShowSources(
            {{{path.substr(path.find_last_of(L'\\') + 1), path, format, {}}},
             {}});
        return;
      }
    }
    ClearSources();
    StartReading(L"Looking for supported profiles\u2026");
    Discover(weak_from_this(), action_.DispatcherQueue(), operation_, choice,
             path, callbacks_, cancelled_, setup_);
  }

  static fire_and_forget Discover(
      std::weak_ptr<BrowserImport> weak,
      Microsoft::UI::Dispatching::DispatcherQueue queue,
      uint64_t token,
      Source choice,
      std::wstring path,
      BookmarkImportCallbacks callbacks,
      std::shared_ptr<std::atomic_bool> cancelled,
      bool bookmarks_only) {
    BrowserSources found;
    try {
      co_await resume_background();
      if (choice == Source::kInstalled) {
        found = AvailableBrowserProfiles(callbacks, cancelled, bookmarks_only);
      } else if (choice == Source::kFirefox ||
                 choice == Source::kFirefoxRecovery) {
        found = FindFirefoxProfiles(path, choice == Source::kFirefoxRecovery,
                                    callbacks, cancelled);
      } else if (!bookmarks_only && (choice == Source::kSavedTabs ||
                                     choice == Source::kPreviousTabs)) {
        found = FindChromiumTabProfiles(path, choice == Source::kPreviousTabs,
                                        callbacks, cancelled);
      } else {
        const bool opera = choice == Source::kOpera;
        const bool zen = choice == Source::kZen;
        found = FindBrowserProfiles(path,
                                    opera ? L"Opera"
                                    : zen ? L"Zen"
                                          : L"Chromium",
                                    opera ? AVEN_BROWSER_OPERA
                                    : zen ? AVEN_BROWSER_ZEN
                                          : AVEN_BROWSER_CHROMIUM,
                                    true, callbacks, cancelled);
      }
    } catch (...) {
      found = {{}, L"Could not list these profiles. Try a local export."};
    }
    if (cancelled->load())
      co_return;
    queue.TryEnqueue([weak, token, found = std::move(found)]() mutable {
      auto self = weak.lock();
      if (!self || self->owner_.expired() || self->operation_ != token)
        return;
      self->step_ = Step::kChoose;
      self->EnableInputs(true);
      self->ShowSources(std::move(found));
      if (self->checks_.empty())
        self->pick_.Focus(FocusState::Programmatic);
      else
        self->checks_.front().Focus(FocusState::Programmatic);
    });
  }

  std::vector<BrowserProfileSource> Chosen() const {
    std::vector<BrowserProfileSource> selected;
    for (size_t i = 0; i < checks_.size(); ++i)
      if (checks_[i].IsChecked() && checks_[i].IsChecked().Value())
        selected.push_back(rows_[i]);
    return selected;
  }

  bool Existing() const {
    if (Firefox())
      return false;
    return (setup_ && Choice() != Source::kDia) ||
           Choice() == Source::kBookmarks ||
           (existing_.IsChecked() && existing_.IsChecked().Value());
  }

  bool ReuseFirefoxProfile() const {
    return Firefox() && !setup_ && existing_.IsChecked() &&
           existing_.IsChecked().Value();
  }

  bool CanAppend(const std::vector<BrowserProfileSource>& rows) const {
    if (Firefox())
      return !setup_ && rows.size() == 1 &&
             rows.front().format == AVEN_BROWSER_FIREFOX && !targets_.empty();
    return rows.size() == 1 && rows.front().format == AVEN_BROWSER_CHROMIUM &&
           rows.front().has_bookmarks && !targets_.empty();
  }

  bool Ready(const std::vector<BrowserProfileSource>& rows) const {
    if (!Editing())
      return false;
    if (ReuseFirefoxProfile() && !CanAppend(rows))
      return false;
    if ((Existing() || ReuseFirefoxProfile()) &&
        static_cast<size_t>(spaces_.SelectedIndex()) >= targets_.size())
      return false;
    if (Choice() == Source::kBookmarks || Choice() == Source::kArcArchive)
      return !bookmark_.path.empty() && rows.empty();
    return Existing() ? CanAppend(rows) : !rows.empty();
  }

  void UpdateAction() {
    const auto selected = Chosen();
    if (!setup_ && checks_.size() > 1)
      profile_status_.Text(std::to_wstring(selected.size()) + L" of " +
                           std::to_wstring(checks_.size()) +
                           L" profiles selected");
    const bool can_append = !setup_ && CanAppend(selected);
    existing_.Visibility(can_append ? Visibility::Visible
                                    : Visibility::Collapsed);
    if (!can_append && existing_.IsChecked() && existing_.IsChecked().Value())
      existing_.IsChecked(false);
    spaces_.Visibility(Existing() || ReuseFirefoxProfile()
                           ? Visibility::Visible
                           : Visibility::Collapsed);
    const bool history =
        !Existing() && callbacks_.history() &&
        std::any_of(selected.begin(), selected.end(),
                    [](const auto& row) { return row.has_history; });
    if (!history && history_.IsChecked() && history_.IsChecked().Value())
      history_.IsChecked(false);
    history_.Visibility(history ? Visibility::Visible : Visibility::Collapsed);
    const bool no_database =
        !Existing() && callbacks_.history() && !history &&
        std::any_of(selected.begin(), selected.end(), HistoryProfileFolder);
    history_hint_.Text(no_database
                           ? L"History needs a local Chromium History file or "
                             L"Zen places.sqlite in the selected profile."
                           : kHistoryLimit);
    history_hint_.Visibility(history || no_database ? Visibility::Visible
                                                    : Visibility::Collapsed);
    const bool listings = !setup_ && !Existing() && listing_reader_ &&
                          std::any_of(selected.begin(), selected.end(),
                                      SupportsExtensionListings);
    if (!listings && review_links_.IsChecked() &&
        review_links_.IsChecked().Value())
      review_links_.IsChecked(false);
    review_links_.Visibility(listings ? Visibility::Visible
                                      : Visibility::Collapsed);
    listing_hint_.Text(
        listings ? kListingHint
        : setup_ && listing_reader_
            ? L"To review extension links for new profiles, use Settings → "
              L"Advanced after setup."
            : L"Extensions and their settings are skipped for this selection.");
    action_.IsEnabled(Ready(selected));
  }

  void StartReading(const wchar_t* message) {
    ++operation_;
    cancelled_ = std::make_shared<std::atomic_bool>(false);
    step_ = Step::kReading;
    EnableInputs(false);
    action_.IsEnabled(false);
    Message(message);
    cancel_.Focus(FocusState::Programmatic);
  }

  void Advance() {
    if (owner_.expired() || applying_ || editing_links_)
      return;
    if (step_ == Step::kDone) {
      Dismiss();
    } else if (step_ == Step::kReview) {
      if (!SelectingSpaces() || !selected_counts_.details.empty())
        Apply(true);
    } else if (Editing()) {
      auto rows = Chosen();
      if (!Ready(rows))
        return;
      BookmarkSource file;
      selected_ = {};
      firefox_target_ =
          ReuseFirefoxProfile() ? targets_[spaces_.SelectedIndex()] : Target{};
      auto readers = callbacks_;
      const bool archive = Choice() == Source::kArcArchive;
      if (archive) {
        // The same bounded picker and worker read one explicitly chosen file.
        // The optional parser returns a browser draft, never a bookmark draft.
        if (!archive_reader_ || !layout_reader_ || !rows.empty())
          return;
        readers.parse = archive_reader_;
        readers.close = callbacks_.release;
        file = bookmark_;
      } else if (Existing()) {
        selected_ = targets_[spaces_.SelectedIndex()];
        file = rows.empty()
                   ? bookmark_
                   : BookmarkSource{rows.front().name, rows.front().path,
                                    AVEN_BOOKMARK_CHROMIUM};
        origin_ = file.name;
        if (rows.empty() || !rows.front().chrome_stores)
          rows.clear();
      }
      StartReading(archive ? L"Reading archived links…"
                   : rows.empty()
                       ? L"Reading bookmarks\u2026"
                       : L"Reading selected profiles and Spaces\u2026");
      if (saved_export_) {
        draft_ = std::move(saved_export_);
        extras_ = std::move(saved_extras_);
        Apply(false);
        return;
      }
      Read(weak_from_this(), action_.DispatcherQueue(), operation_,
           std::move(file), std::move(rows), readers, cancelled_,
           history_.IsChecked() && history_.IsChecked().Value(),
           review_links_.Visibility() == Visibility::Visible &&
               review_links_.IsChecked() && review_links_.IsChecked().Value(),
           Choice() == Source::kPreviousTabs);
    }
  }

  static fire_and_forget Read(std::weak_ptr<BrowserImport> weak,
                              Microsoft::UI::Dispatching::DispatcherQueue queue,
                              uint64_t token,
                              BookmarkSource file,
                              std::vector<BrowserProfileSource> rows,
                              BookmarkImportCallbacks callbacks,
                              std::shared_ptr<std::atomic_bool> cancelled,
                              bool history,
                              bool review_links,
                              bool previous) {
    BookmarkRead result;
    auto extras = std::make_shared<BrowserExtras>();
    extras->review_listings = review_links;
    try {
      co_await resume_background();
      if (cancelled->load())
        co_return;
      if (rows.empty()) {
        result = ReadBookmarks(file, callbacks);
      } else if (rows.front().format == AVEN_BROWSER_FIREFOX) {
        result = ReadFirefoxProfiles(*extras, rows, callbacks, cancelled);
      } else if (rows.front().format == AVEN_BROWSER_CHROMIUM_TABS) {
        result =
            ReadChromiumTabs(*extras, rows, previous, callbacks, cancelled);
      } else if (!file.path.empty()) {
        const auto& row = rows.front();
        result = ReadChromeBookmarks(row.directory, row.chrome_stores,
                                     callbacks, extras->chrome_files, cancelled,
                                     row.generic_local);
        if (result.draft) {
          if (!result.omissions)
            extras->bookmark_summary = L"\n" + result.message;
          else
            extras->warnings.push_back(row.name + L" — " + result.message);
        }
      } else {
        result =
            ReadBrowserProfiles(*extras, history, rows, callbacks, cancelled);
      }
    } catch (...) {
      result = {{}, L"Could not read this selection. Try another export."};
    }
    queue.TryEnqueue(
        [weak, token, extras, history, result = std::move(result)] {
          auto self = weak.lock();
          if (!self || self->owner_.expired() || self->operation_ != token)
            return;
          self->draft_ = result.draft;
          if (!self->draft_) {
            self->Retry(self->Choice() == Source::kArcArchive
                            ? L"No eligible archived links. Choose a readable "
                              L"local bookmark export up to 16 MiB with public "
                              L"web links."
                            : result.message);
            return;
          }
          self->extras_ = extras;
          self->include_history_ = history;
          if (!self->discovery_warning_.empty())
            extras->warnings.push_back(self->discovery_warning_);
          self->Apply(false);
        });
  }

  void ResetReview() {
    if (history_timer_)
      history_timer_.Stop();
    history_timer_ = nullptr;
    history_job_.reset();
    history_index_ = 0;
    saved_visits_ = 0;
    links_.Visibility(Visibility::Collapsed);
    links_.IsExpanded(false);
    link_rows_.Children().Clear();
    link_checks_.clear();
    selected_links_ = 0;
    extras_.reset();
    draft_.reset();
    result_heading_.Visibility(Visibility::Collapsed);
    warning_.Visibility(Visibility::Collapsed);
    warning_.Content(nullptr);
    Name(warning_, L"");
    warnings_.Visibility(Visibility::Collapsed);
    warnings_.IsExpanded(false);
    warning_rows_.Children().Clear();
    ClearPins();
    ClearDiaProfiles();
    ClearSpaceChoices();
    layout_counts_ = {};
    profile_counts_ = {};
    details_.Children().Clear();
    disclosure_.IsExpanded(false);
    disclosure_.Visibility(Visibility::Collapsed);
    back_.Visibility(Visibility::Collapsed);
  }

  void Retry(const std::wstring& message) {
    ResetReview();
    step_ = Step::kChoose;
    inputs_.Visibility(Visibility::Visible);
    EnableInputs(true);
    action_.Content(box_value(L"Review"));
    UpdateAction();
    Message(message);
    focus_operation_ = operation_;
    FocusSource();
    Animate(true);
  }

  struct ProfileCounts {
    Counts counts;
    int32_t profiles = 0, essentials = 0, tabs = 0;
    std::vector<std::wstring> details, space_names, options;
    std::vector<int32_t> assignments;
    std::vector<bool> included;
    static void Choice(void* sink, int32_t, int32_t included) {
      static_cast<ProfileCounts*>(sink)->included.push_back(included != 0);
    }
    static void DiaOption(void* sink,
                          int32_t space,
                          int32_t option,
                          const char* name) {
      auto& self = *static_cast<ProfileCounts*>(sink);
      if (space == 0 && name)
        self.options.emplace_back(to_hstring(name));
      else
        self.assignments.push_back(option);
    }
    static void Copy(void* sink,
                     const char* space,
                     const char* profile,
                     int32_t essentials,
                     int32_t pins,
                     int32_t tabs,
                     int32_t folders,
                     int32_t profiles,
                     int32_t duplicates,
                     int32_t skipped) {
      auto& self = *static_cast<ProfileCounts*>(sink);
      self.space_names.emplace_back(to_hstring(space));
      self.profiles = profiles;
      self.essentials += essentials;
      self.tabs += tabs;
      self.counts.pins += pins;
      self.counts.folders += folders;
      self.counts.duplicates = duplicates;
      self.counts.skipped = skipped;
      self.details.push_back(std::wstring(to_hstring(space)) + L"  ·  " +
                             std::wstring(to_hstring(profile)) + L"\n" +
                             ImportNumber(essentials, L"Essential") + L"  ·  " +
                             ImportNumber(pins, L"pin") + L"  ·  " +
                             ImportNumber(tabs, L"tab") + L"  ·  " +
                             ImportNumber(folders, L"folder"));
    }

    std::wstring Summary(std::optional<int32_t> unsupported) const {
      return ImportNumber(profiles, L"new profile") + L"  ·  " +
             ImportNumber(static_cast<int32_t>(details.size()), L"Space") +
             L"\n" + ImportNumber(essentials, L"Essential") + L"  ·  " +
             ImportNumber(tabs, L"tab") + L"\n" + counts.Summary(unsupported);
    }
  };

  struct LayoutCounts {
    int32_t splits = 0, separate = 0, archived = 0, excess = 0;

    std::wstring Summary() const {
      std::wstring text;
      if (splits)
        text += L"\n" + ImportNumber(splits, L"Split View");
      if (separate)
        text += L"\n" +
                ImportNumber(separate, L"incomplete or unsupported group") +
                L" — eligible pages stay in separate tabs.";
      return text;
    }
  };

  using SpaceReader = decltype(&aven_core_browser_import_spaces);

  bool SelectingSpaces() const {
    return space_reader_ &&
           (Choice() == Source::kArc || Choice() == Source::kSession ||
            Choice() == Source::kDia);
  }

  void ClearSpaceChoices() {
    ++space_generation_;
    space_checks_.clear();
    selected_counts_ = {};
    disclosure_.IsEnabled(true);
    disclosure_.Header(box_value(L"Review Spaces"));
    Name(disclosure_, L"Review Spaces");
  }

  void EditSpaces(uint64_t generation, int32_t position, bool include) {
    if (generation != space_generation_ || refreshing_spaces_ ||
        !Reviewing("") || busy() || !SelectingSpaces() ||
        !disclosure_.IsEnabled())
      return;
    if (ShowProfileCounts(false, position, include) && dia_ &&
        Choice() == Source::kDia)
      ShowPins(0);
  }

  void AppendProfileReports(bool commit) {
    if (!extras_)
      return;
    for (const auto& report : extras_->reports) {
      const auto text = report.Summary(commit);
      if (!text.empty())
        details_.Children().Append(SettingsText(text.c_str(), 13));
    }
  }

  void MountSpaceChoices() {
    details_.Children().Clear();
    for (bool include : {true, false}) {
      Button button;
      const auto label = include ? L"Select all Spaces" : L"Clear Spaces";
      button.Content(box_value(label));
      Name(button, label);
      button.Click([weak = weak_from_this(), generation = space_generation_,
                    include](auto&&, auto&&) {
        if (auto self = weak.lock())
          self->EditSpaces(generation, -1, include);
      });
      details_.Children().Append(button);
    }
    for (size_t i = 0; i < profile_counts_.details.size(); ++i) {
      CheckBox check;
      check.MinWidth(0);
      check.HorizontalAlignment(HorizontalAlignment::Stretch);
      check.HorizontalContentAlignment(HorizontalAlignment::Stretch);
      check.Content(SettingsText(L"", 13));
      const auto update =
          [weak = weak_from_this(), generation = space_generation_,
           position = static_cast<int32_t>(i + 1)](
              const Windows::Foundation::IInspectable& sender, auto&&) {
            if (auto self = weak.lock())
              self->EditSpaces(generation, position,
                               sender.as<CheckBox>().IsChecked().Value());
          };
      check.Checked(update);
      check.Unchecked(update);
      space_checks_.push_back(check);
      details_.Children().Append(check);
    }
    AppendProfileReports(false);
    disclosure_.Visibility(Visibility::Visible);
  }

  bool RefreshSpaceChoices(int32_t position, bool include) {
    ProfileCounts selected;
    if (!space_reader_(draft_.get(), position, include, &selected,
                       ProfileCounts::Choice, ProfileCounts::Copy) ||
        selected.included.size() != profile_counts_.details.size() ||
        selected.included.empty() ||
        (!space_checks_.empty() &&
         space_checks_.size() != selected.included.size())) {
      Retry(L"Could not review Spaces. Select the export again.");
      return false;
    }
    // Core repeats the scan totals on each selected Space. An empty
    // selection emits no summary rows but still has the same source scan.
    if (selected.details.empty()) {
      selected.counts.skipped = profile_counts_.counts.skipped;
      selected.counts.duplicates = profile_counts_.counts.duplicates;
    }
    selected_counts_ = std::move(selected);
    if (space_checks_.empty())
      MountSpaceChoices();
    refreshing_spaces_ = true;
    for (size_t i = 0; i < space_checks_.size(); ++i) {
      const auto& check = space_checks_[i];
      const auto label =
          std::to_wstring(i + 1) + L". " + profile_counts_.details[i];
      check.Content().as<TextBlock>().Text(label);
      Name(check, hstring(label));
      check.IsChecked(Included(i));
    }
    refreshing_spaces_ = false;
    const auto title = L"Choose Spaces (" +
                       std::to_wstring(selected_counts_.details.size()) +
                       L" of " + std::to_wstring(space_checks_.size()) + L")";
    disclosure_.Header(box_value(hstring(title)));
    Name(disclosure_, hstring(title));
    action_.IsEnabled(!selected_counts_.details.empty());
    return true;
  }

  bool Included(size_t i) const {
    return selected_counts_.included.empty() || selected_counts_.included[i];
  }

  void MountDiaProfiles(const StackPanel& body) {
    dia_panel_.Spacing(8);
    dia_panel_.Visibility(Visibility::Collapsed);
    dia_panel_.Children().Append(
        SettingsText(L"Profiles for your Spaces", 14, true));
    dia_panel_.Children().Append(dia_notice_);
    dia_rows_.Spacing(10);
    dia_panel_.Children().Append(dia_rows_);
    dia_paging_.Spacing(6);
    dia_paging_.Orientation(Orientation::Horizontal);
    dia_previous_.Content(box_value(L"Previous"));
    dia_next_.Content(box_value(L"Next"));
    Name(dia_previous_, L"Previous Spaces");
    Name(dia_next_, L"Next Spaces");
    dia_paging_.Children().Append(dia_previous_);
    dia_paging_.Children().Append(dia_next_);
    dia_previous_.Click([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock();
          self && self->CanEditProfiles() && self->dia_offset_ >= 6)
        self->ShowDiaPage(self->dia_offset_ - 6);
    });
    dia_next_.Click([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock();
          self && self->CanEditProfiles() &&
          self->dia_offset_ + 6 < self->profile_counts_.assignments.size())
        self->ShowDiaPage(self->dia_offset_ + 6);
    });
    dia_panel_.Children().Append(dia_paging_);
    dia_reset_.Content(box_value(L"Reset profiles"));
    Name(dia_reset_, L"Reset all Dia Spaces to separate profiles");
    dia_reset_.Click([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock(); self && self->CanEditProfiles())
        self->UpdateDiaProfiles(-1, 0);
    });
    dia_panel_.Children().Append(dia_reset_);
    body.Children().Append(dia_panel_);
  }

  void EnableDiaProfiles(bool enabled) {
    dia_enabled_ = enabled;
    dia_reset_.IsEnabled(enabled);
    dia_previous_.IsEnabled(enabled && dia_offset_ > 0);
    dia_next_.IsEnabled(enabled &&
                        dia_offset_ + 6 < profile_counts_.assignments.size());
    for (size_t n = 0; n < dia_controls_.size(); ++n) {
      const auto& row = dia_controls_[n];
      if (row.menu)
        row.menu.IsEnabled(enabled && Included(dia_offset_ + n));
    }
  }

  bool CanEditProfiles() const {
    return dia_reader_ && Reviewing("") && !busy() && !dia_refreshing_ &&
           Choice() == Source::kDia && dia_enabled_;
  }

  void ClearDiaProfiles() {
    ++dia_generation_;
    dia_controls_.clear();
    dia_rows_.Children().Clear();
    dia_panel_.Visibility(Visibility::Collapsed);
  }

  bool UpdateDiaProfiles(int32_t position, int32_t option) {
    ProfileCounts summary;
    if (!dia_reader_.profiles(draft_.get(), position, option, &summary,
                              ProfileCounts::DiaOption, ProfileCounts::Copy) ||
        summary.assignments.size() != summary.details.size() ||
        summary.assignments.empty() ||
        std::any_of(summary.assignments.begin(), summary.assignments.end(),
                    [&](int32_t index) {
                      return index < 0 || static_cast<size_t>(index) >
                                              summary.options.size();
                    })) {
      Retry(
          L"Could not review Dia profiles. Check your selection and try "
          L"again.");
      return false;
    }
    profile_counts_ = std::move(summary);
    if (position != 0) {
      ShowProfileCounts(false);
      return true;
    }
    const bool folders = !profile_counts_.options.empty();
    dia_notice_.Text(
        folders ? L"Dia’s export omits profile links. Choose the same profile "
                  L"to share a new Aven profile. No site data is imported."
                : L"Each Space gets its own new profile. Go Back and choose a "
                  L"Dia folder to link Spaces.");
    dia_reset_.Visibility(folders ? Visibility::Visible
                                  : Visibility::Collapsed);
    dia_panel_.Visibility(Visibility::Visible);
    ShowDiaPage(0);
    return true;
  }

  void ShowDiaPage(size_t offset) {
    ++dia_generation_;
    dia_controls_.clear();
    dia_rows_.Children().Clear();
    dia_offset_ = offset;
    const auto count = profile_counts_.assignments.size();
    for (size_t i = offset; i < count && i < offset + 6; ++i) {
      DiaRow row{SettingsText(L"", 13), nullptr};
      // The Markdown export omits icons. Use AvenSpace's default symbol.
      Grid heading;
      auto icon = NamedGlyph(L"circle.fill", 12);
      icon.HorizontalAlignment(HorizontalAlignment::Left);
      icon.VerticalAlignment(VerticalAlignment::Top);
      icon.Margin({0, 3, 0, 0});
      row.label.Margin({20, 0, 0, 0});
      heading.Children().Append(icon);
      heading.Children().Append(row.label);
      dia_rows_.Children().Append(heading);
      if (!profile_counts_.options.empty()) {
        row.menu = ComboBox();
        row.menu.MinWidth(0);
        row.menu.HorizontalAlignment(HorizontalAlignment::Stretch);
        row.menu.Items().Append(box_value(L"Separate profile"));
        for (const auto& option : profile_counts_.options)
          row.menu.Items().Append(box_value(hstring(option)));
        row.menu.SelectionChanged(
            [weak = weak_from_this(), generation = dia_generation_,
             position = static_cast<int32_t>(i + 1)](
                const Windows::Foundation::IInspectable& sender, auto&&) {
              auto self = weak.lock();
              if (!self || self->dia_generation_ != generation ||
                  !self->CanEditProfiles() || !self->Included(position - 1))
                return;
              const auto selected = sender.as<ComboBox>().SelectedIndex();
              if (selected >= 0 &&
                  selected != self->profile_counts_.assignments[position - 1])
                self->UpdateDiaProfiles(position, selected);
            });
        dia_rows_.Children().Append(row.menu);
      }
      dia_controls_.push_back(row);
    }
    dia_paging_.Visibility(count > 6 ? Visibility::Visible
                                     : Visibility::Collapsed);
    const bool focus_next =
        !offset && dia_previous_.FocusState() != FocusState::Unfocused;
    const bool focus_previous =
        offset + 6 >= count && dia_next_.FocusState() != FocusState::Unfocused;
    EnableDiaProfiles(true);
    RefreshDiaRows();
    if (focus_next || focus_previous)
      (focus_next ? dia_next_ : dia_previous_).Focus(FocusState::Programmatic);
  }

  void RefreshDiaRows() {
    dia_refreshing_ = true;
    for (size_t n = 0; n < dia_controls_.size(); ++n) {
      const auto& row = dia_controls_[n];
      const size_t i = dia_offset_ + n;
      const auto prefix = std::to_wstring(i + 1) + L". ";
      row.label.Text(prefix + (Included(i) ? L"" : L"Excluded · ") +
                     profile_counts_.details[i]);
      if (!row.menu)
        continue;
      row.menu.IsEnabled(dia_enabled_ && Included(i));
      const auto selected = profile_counts_.assignments[i];
      const auto name = L"Profile for Space " + prefix +
                        profile_counts_.space_names[i] + L", " +
                        (selected ? profile_counts_.options[selected - 1]
                                  : L"Separate profile");
      Name(row.menu, hstring(name));
      ToolTipService::SetToolTip(row.menu, box_value(hstring(name)));
      row.menu.SelectedIndex(selected);
    }
    dia_refreshing_ = false;
  }

  using DiaPins = decltype(&aven_core_browser_import_dia_pins);
  using FirefoxTarget = decltype(&aven_core_browser_import_firefox_target);

  struct PinRow {
    int32_t position;
    std::wstring address, space;
    bool checked;
    static void Copy(void* sink,
                     int32_t position,
                     const char* address,
                     const char* space,
                     int32_t checked) {
      static_cast<std::vector<PinRow>*>(sink)->push_back(
          {position, std::wstring(to_hstring(address)),
           std::wstring(to_hstring(space)), checked != 0});
    }
  };

  void MountPins(const StackPanel& body) {
    StackPanel content;
    content.Spacing(8);
    content.Children().Append(SettingsText(
        L"Dia’s Markdown export doesn’t say which tabs were pinned. "
        L"Choose any to pin here. The rest will stay as regular tabs.",
        13, false, true));
    pin_rows_.Spacing(6);
    content.Children().Append(pin_rows_);
    paging_.Spacing(6);
    paging_.Orientation(Orientation::Horizontal);
    previous_.Content(box_value(L"Previous"));
    next_.Content(box_value(L"Next"));
    paging_.Children().Append(previous_);
    paging_.Children().Append(next_);
    content.Children().Append(paging_);
    previous_.Click([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock();
          self && self->CanEditPins() && self->pin_offset_ >= 10)
        self->ShowPins(self->pin_offset_ - 10);
    });
    next_.Click([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock(); self && self->CanEditPins() &&
                                   self->pin_offset_ + 10 < self->pin_total_)
        self->ShowPins(self->pin_offset_ + 10);
    });
    pins_.HorizontalAlignment(HorizontalAlignment::Stretch);
    pins_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    pins_.Content(content);
    pins_.Visibility(Visibility::Collapsed);
    body.Children().Append(pins_);
  }

  bool CanEditPins() const {
    return dia_ && Reviewing("") && !busy() && pin_total_ > 0 &&
           pins_.IsExpanded() && pins_.IsEnabled();
  }

  void PinHeader(int32_t count) {
    const hstring label(L"Choose tabs to pin (" + std::to_wstring(count) +
                        L")");
    pins_.Header(box_value(label));
    Name(pins_, label);
  }

  void ClearPins() {
    ++pin_generation_;
    pins_.IsExpanded(false);
    pins_.Visibility(Visibility::Collapsed);
    pin_rows_.Children().Clear();
    pin_total_ = pin_offset_ = 0;
  }

  void ShowPins(int32_t offset) {
    std::vector<PinRow> rows;
    int32_t count = 0;
    const auto total =
        dia_(draft_.get(), offset, 0, 0, &count, &rows, PinRow::Copy, nullptr);
    if (total <= 0) {
      ClearPins();
      return;
    }
    ++pin_generation_;
    pin_offset_ = offset;
    pin_total_ = total;
    PinHeader(count);
    pin_rows_.Children().Clear();
    for (const auto& row : rows)
      AppendPin(row);
    paging_.Visibility(total > 10 ? Visibility::Visible
                                  : Visibility::Collapsed);
    const bool focus_next =
        previous_.FocusState() != FocusState::Unfocused && !offset;
    const bool focus_previous =
        next_.FocusState() != FocusState::Unfocused && offset + 10 >= total;
    previous_.IsEnabled(offset > 0);
    next_.IsEnabled(offset + 10 < total);
    pins_.IsEnabled(true);
    pins_.Visibility(Visibility::Visible);
    if (focus_next || focus_previous)
      (focus_next ? next_ : previous_).Focus(FocusState::Programmatic);
  }

  void AppendPin(const PinRow& row) {
    const auto title = std::to_wstring(row.position) + L". " + row.address;
    const hstring label(title + L", " + row.space);
    StackPanel lines;
    lines.FlowDirection(FlowDirection::LeftToRight);
    for (auto line : {SettingsText(title.c_str()),
                      SettingsText(row.space.c_str(), 13, false, true)}) {
      line.TextWrapping(TextWrapping::NoWrap);
      line.TextTrimming(TextTrimming::CharacterEllipsis);
      lines.Children().Append(line);
    }
    CheckBox check;
    check.MinWidth(0);
    check.HorizontalAlignment(HorizontalAlignment::Stretch);
    check.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    check.FlowDirection(FlowDirection::RightToLeft);
    check.Content(lines);
    check.IsChecked(row.checked);
    Name(check, label);
    ToolTipService::SetToolTip(check, box_value(label));
    Grid tile;
    tile.Children().Append(SettingsCard(check, {8, 4, 8, 4}));
    auto outline =
        Markup::XamlReader::Load(
            LR"(<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" BorderBrush="{ThemeResource AccentFillColorDefaultBrush}" BorderThickness="2" CornerRadius="8" IsHitTestVisible="False"/>)")
            .as<Border>();
    outline.Visibility(row.checked ? Visibility::Visible
                                   : Visibility::Collapsed);
    tile.Children().Append(outline);
    pin_rows_.Children().Append(tile);
    // Keep the decorative sibling alive with its checkbox. XAML can release
    // the projected Border wrapper while its native visual is still mounted.
    const auto update = [weak = weak_from_this(), generation = pin_generation_,
                         position = row.position, outline](
                            const Windows::Foundation::IInspectable& sender,
                            auto&&) {
      auto self = weak.lock();
      if (!self || generation != self->pin_generation_ || !self->CanEditPins())
        return;
      const auto checked = sender.as<CheckBox>().IsChecked().Value();
      ProfileCounts summary;
      int32_t count = 0;
      if (self->dia_(self->draft_.get(), self->pin_offset_, position, checked,
                     &count, &summary, nullptr, ProfileCounts::Copy) < 0) {
        self->Retry(L"Could not update pin choices. Review this export again.");
        return;
      }
      outline.Visibility(checked ? Visibility::Visible : Visibility::Collapsed);
      self->PinHeader(count);
      summary.options = std::move(self->profile_counts_.options);
      summary.assignments = std::move(self->profile_counts_.assignments);
      self->profile_counts_ = std::move(summary);
      self->ShowProfileCounts(false);
    };
    check.Checked(update);
    check.Unchecked(update);
  }

  static fire_and_forget RecheckChrome(
      std::weak_ptr<BrowserImport> weak,
      Microsoft::UI::Dispatching::DispatcherQueue queue,
      uint64_t token,
      std::shared_ptr<BrowserExtras> extras,
      std::shared_ptr<std::atomic_bool> cancelled) {
    bool current = false;
    try {
      co_await resume_background();
      current = std::all_of(extras->chrome_files.begin(),
                            extras->chrome_files.end(), [&](const auto& file) {
                              return !cancelled->load() && file.Current();
                            });
    } catch (...) {
      current = false;
    }
    queue.TryEnqueue([weak, token, current] {
      auto self = weak.lock();
      if (!self || self->owner_.expired() || self->operation_ != token)
        return;
      if (!current) {
        self->applying_ = false;
        self->back_.IsEnabled(true);
        self->cancel_.IsEnabled(true);
        self->Retry(
            L"Bookmarks changed or became unavailable. Review "
            L"the selection again.");
        return;
      }
      self->Apply(true, true);
    });
  }

  void Apply(bool commit, bool checked = false) {
    Counts counts;
    const auto data = draft_;
    const auto token = operation_;
    const bool profiles = selected_.id.empty();
    if (commit && !checked) {
      applying_ = true;
      disclosure_.IsEnabled(false);
      pins_.IsEnabled(false);
      links_.IsEnabled(false);
      EnableDiaProfiles(false);
      action_.IsEnabled(false);
      back_.IsEnabled(false);
      cancel_.IsEnabled(false);
      Message(profiles ? L"Saving profiles and Spaces\u2026"
                       : L"Saving bookmarks\u2026");
      if (owner_.expired() || token != operation_)
        return;
      if (extras_ && !extras_->chrome_files.empty()) {
        RecheckChrome(weak_from_this(), action_.DispatcherQueue(), token,
                      extras_, cancelled_);
        return;
      }
    }
    if (owner_.expired() || token != operation_)
      return;
    const bool reuse = Firefox() && !firefox_target_.id.empty();
    if (!profiles || reuse) {
      // Recheck both identities and both rendered names after the worker
      // returns, and again immediately before consuming the reviewed draft.
      const auto current = ReadTargets();
      if (owner_.expired() || token != operation_)
        return;
      const auto& destination = reuse ? firefox_target_ : selected_;
      if (std::find(current.begin(), current.end(), destination) ==
          current.end()) {
        Dismiss(false);
        if (Begin() && !targets_.empty())
          Message(
              L"The destination changed. Choose a file or profile and review "
              L"again.");
        return;
      }
    }
    if (reuse && !commit &&
        (!firefox_ || !firefox_(data.get(), firefox_target_.id.c_str(),
                                firefox_target_.profile.c_str()))) {
      Retry(
          L"An existing profile can only receive tabs from one Firefox profile "
          L"without containers. "
          L"Clear the profile option to create separate profiles.");
      return;
    }
    const bool ok =
        profiles
            ? callbacks_.apply_profiles(context_, settings_, data.get(), commit,
                                        &profile_counts_, ProfileCounts::Copy)
            : callbacks_.apply(context_, settings_, data.get(),
                               selected_.id.c_str(), selected_.profile.c_str(),
                               commit, &counts, Counts::Copy);
    if (owner_.expired() || token != operation_)
      return;
    applying_ = false;
    back_.IsEnabled(true);
    cancel_.IsEnabled(true);
    if (!ok) {
      Retry(
          L"Could not apply this import. Review the selection again, or reopen "
          L"Import Browser Data.");
      return;
    }
    // The draft only reports skipped items for profiles with a destination.
    if (!commit && profiles && extras_)
      profile_counts_.counts.skipped += extras_->skipped_bookmarks;
    if (commit && profiles && extras_ && !extras_->history.empty()) {
      applying_ = true;
      back_.IsEnabled(false);
      cancel_.IsEnabled(false);
      BeginHistory();
      return;
    }
    ShowResult(commit, counts);
  }

  void BeginHistory() {
    const auto token = operation_;
    try {
      history_timer_ = action_.DispatcherQueue().CreateTimer();
      history_timer_.Interval(std::chrono::milliseconds(100));
      history_timer_.IsRepeating(true);
      history_timer_.Tick([weak = weak_from_this(), token](auto&&, auto&&) {
        if (auto self = weak.lock();
            self && !self->owner_.expired() && self->operation_ == token)
          self->AdvanceHistory();
      });
      history_timer_.Start();
      AdvanceHistory();
    } catch (const hresult_error&) {
      if (!owner_.expired() && operation_ == token) {
        extras_->warnings.push_back(
            L"Could not confirm history. Check History before retrying.");
        FinishHistory();
      }
    }
  }

  void AdvanceHistory() {
    auto data = extras_;
    if (!data || !applying_ || history_index_ >= data->history.size())
      return;
    const auto token = operation_;
    auto& source = data->history[history_index_];
    if (!history_job_) {
      Message(L"Saving history for " + source.source + L" (" +
              std::to_wstring(history_index_ + 1) + L" of " +
              std::to_wstring(data->history.size()) + L")");
      if (owner_.expired() || operation_ != token)
        return;
      auto draft = draft_;
      auto* job = callbacks_.save_history(context_, settings_, draft.get(),
                                          source.profile.c_str(), &source,
                                          SourceVisits::Emit);
      if (owner_.expired() || operation_ != token) {
        if (job)
          callbacks_.close_history(job);
        return;
      }
      history_started_ = GetTickCount64();
      if (job)
        history_job_.reset(job, callbacks_.close_history);
    }
    ImportHistoryStatus status;
    if (history_job_) {
      status = callbacks_.history_status(history_job_.get());
      if (!status.done && GetTickCount64() - history_started_ < 120000)
        return;
      history_job_.reset();
    }
    data->RecordSave(source, status);
    if (status.done)
      saved_visits_ += status.saved;
    if (++history_index_ == data->history.size())
      FinishHistory();
  }

  void FinishHistory() {
    if (history_timer_)
      history_timer_.Stop();
    applying_ = false;
    ShowResult(true, {});
  }

  void ShowWarnings() {
    if (!extras_ || extras_->warnings.empty())
      return;
    const auto& messages = extras_->warnings;
    // Opening an InfoBar can fail in the unpackaged setup window.
    constexpr auto title = L"Some data is unavailable";
    StackPanel summary;
    summary.Spacing(4);
    summary.Children().Append(SettingsText(title, 14, true));
    summary.Children().Append(SettingsText(messages.front().c_str()));
    warning_.Content(summary);
    Name(warning_, hstring(std::wstring(title) + L". " + messages.front()));
    warning_.Visibility(Visibility::Visible);
    if (messages.size() == 1)
      return;
    const auto header = ImportNumber(static_cast<int32_t>(messages.size() - 1),
                                     L"more warning");
    warnings_.Header(box_value(hstring(header)));
    Name(warnings_, hstring(header));
    warning_rows_.Children().Clear();
    for (size_t i = 1; i < messages.size(); ++i)
      warning_rows_.Children().Append(SettingsText(messages[i].c_str(), 13));
    warnings_.Visibility(Visibility::Visible);
  }

  void SetListingHeader() {
    const auto title =
        L"Extension links — " + std::to_wstring(selected_links_) + L" selected";
    links_.Header(box_value(hstring(title)));
    Name(links_, hstring(title));
    const bool all = eligible_links_ > 0 && selected_links_ == eligible_links_;
    const auto label = all ? L"Clear selection" : L"Select all";
    all_links_.Content(box_value(label));
    Name(all_links_, all ? L"Clear extension link selection"
                         : L"Select all available extension links");
  }

  void UpdateListings(uint64_t token, bool toggle_all) {
    if (operation_ != token || !Reviewing("") || busy() || editing_links_ ||
        !extras_ || !listing_reader_ ||
        link_checks_.size() != extras_->listings.rows.size())
      return;
    editing_links_ = true;
    const auto data = extras_;
    std::vector<int32_t> selected;
    for (size_t i = 0; i < link_checks_.size(); ++i) {
      const auto& row = data->listings.rows[i];
      if (!row.eligible)
        continue;
      if (toggle_all)
        link_checks_[i].IsChecked(selected_links_ != eligible_links_);
      if (link_checks_[i].IsChecked().Value())
        selected.push_back(row.index);
    }
    ProfileCounts counts;
    const bool ok = listing_reader_.choose(
        draft_.get(), selected.data(), static_cast<int32_t>(selected.size()),
        &counts, ProfileCounts::Copy);
    editing_links_ = false;
    if (!ok) {
      Retry(
          L"Could not add these links. Review fewer items or skip extension "
          L"links.");
      return;
    }
    counts.counts.skipped += data->skipped_bookmarks;
    selected_links_ = static_cast<int32_t>(selected.size());
    profile_counts_ = std::move(counts);
    SetListingHeader();
    ShowProfileCounts(false);
  }

  void ShowListings(bool commit) {
    links_.IsEnabled(true);
    if (commit) {
      link_rows_.Children().Clear();
      for (size_t i = 0; i < link_checks_.size(); ++i) {
        const auto& item = extras_->listings.rows[i];
        const auto text =
            item.source + L" — " + std::wstring(to_hstring(item.name)) +
            (!item.eligible                        ? L" · Unavailable"
             : link_checks_[i].IsChecked().Value() ? L" · Store tab added"
                                                   : L" · Skipped by choice");
        link_rows_.Children().Append(SettingsText(text.c_str(), 13));
      }
      const auto title =
          L"Extension links — " + std::to_wstring(selected_links_) + L" added";
      links_.Header(box_value(hstring(title)));
      Name(links_, hstring(title));
      return;
    }
    eligible_links_ = 0;
    link_rows_.Children().Append(
        SettingsText(L"Choose Web Store pages to add as unloaded tabs. Check "
                     L"the publisher and permissions in the store before "
                     L"installing. No extensions or settings are copied.",
                     13));
    all_links_ = Button();
    auto weak = weak_from_this();
    const auto token = operation_;
    all_links_.Click([weak, token](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->UpdateListings(token, true);
    });
    link_rows_.Children().Append(all_links_);
    for (const auto& row : extras_->listings.rows) {
      CheckBox check;
      check.HorizontalAlignment(HorizontalAlignment::Stretch);
      check.HorizontalContentAlignment(HorizontalAlignment::Stretch);
      auto label = row.source + L" — " + std::wstring(to_hstring(row.name)) +
                   (row.enabled < 0 ? L" · Source state unknown"
                    : row.enabled   ? L" · Enabled at source"
                                    : L" · Disabled at source");
      if (!row.eligible)
        label += L" · No supported Web Store listing";
      label += L"\n" + std::wstring(to_hstring(row.id));
      check.Content(SettingsText(label.c_str(), 13));
      Name(check, hstring(label));
      check.IsEnabled(row.eligible);
      check.IsChecked(row.eligible &&
                      std::find(saved_links_.begin(), saved_links_.end(),
                                row) != saved_links_.end());
      if (row.eligible)
        ++eligible_links_;
      const auto update = [weak, token](auto&&, auto&&) {
        if (auto self = weak.lock())
          self->UpdateListings(token, false);
      };
      check.Checked(update);
      check.Unchecked(update);
      link_checks_.push_back(check);
      link_rows_.Children().Append(check);
    }
    all_links_.IsEnabled(eligible_links_ > 0);
    SetListingHeader();
    links_.Visibility(Visibility::Visible);
    if (!saved_links_.empty()) {
      saved_links_.clear();
      UpdateListings(token, false);
    }
  }

  bool ShowProfileCounts(bool commit,
                         int32_t position = 0,
                         bool include = false) {
    if (SelectingSpaces()) {
      if (!commit) {
        if (!RefreshSpaceChoices(position, include))
          return false;
      } else {
        profile_counts_ = std::move(selected_counts_);
        ClearSpaceChoices();
      }
    }
    if (!commit) {
      RefreshDiaRows();
      if (layout_reader_ &&
          (Choice() == Source::kArc || Choice() == Source::kZen ||
           Choice() == Source::kSession || Choice() == Source::kInstalled ||
           Choice() == Source::kArcArchive)) {
        auto& counts = layout_counts_;
        if (!layout_reader_(draft_.get(), &counts.splits, &counts.separate,
                            &counts.archived, &counts.excess) ||
            (Choice() == Source::kArcArchive) != (counts.archived > 0)) {
          Retry(L"Could not review this selection. Choose the file again.");
          return false;
        }
      }
    }
    const bool choosing = !commit && SelectingSpaces();
    if (!choosing) {
      disclosure_.IsEnabled(true);
      details_.Children().Clear();
      for (const auto& line : profile_counts_.details)
        details_.Children().Append(SettingsText(line.c_str(), 13));
      AppendProfileReports(commit);
      const auto header = commit ? L"Results by profile" : L"Review Spaces";
      disclosure_.Header(box_value(header));
      Name(disclosure_, header);
      disclosure_.Visibility(Visibility::Visible);
    }
    const auto& visible = choosing ? selected_counts_ : profile_counts_;
    std::wstring title = commit ? L""
                         : visible.details.empty()
                             ? L"Select at least one Space to import.\n"
                             : L"Ready to import\n";
    if (Choice() == Source::kArcArchive) {
      if (!visible.space_names.empty())
        title +=
            L"New Space and profile — " + visible.space_names.front() + L"\n";
      title += ImportNumber(layout_counts_.archived, L"archived link") +
               L"  ·  " +
               ImportNumber(visible.counts.duplicates, L"duplicate") +
               L"  ·  " + std::to_wstring(visible.counts.skipped) + L" skipped";
      if (layout_counts_.excess)
        title += L"\n" + std::to_wstring(layout_counts_.excess) +
                 L" more beyond the 500-link limit.";
      title +=
          L"\nOpen Archived Tabs in the new Space. Links use the import "
          L"date. No open tabs, pins or history are added.";
    } else {
      title += visible.Summary(extras_ ? extras_->unsupported_bookmarks
                                       : std::nullopt);
      title += layout_counts_.Summary();
      if (SavedTabs()) {
        title += Choice() == Source::kPreviousTabs
                     ? L"\nFrom the previous snapshot."
                     : L"\nFrom the latest snapshot.";
        title +=
            L" Windows and tab groups become ordered Spaces. "
            L"Pages stay unloaded. No history or bookmarks are added.";
      }
    }
    if (Choice() == Source::kDia) {
      title +=
          L"\nAven uses host names for titles. Archived links, "
          L"original icons, group expansion and pin flags are unavailable. "
          L"Repeated tabs stay separate.";
      if (visible.counts.skipped)
        title +=
            L"\nSkipped items can include unsupported links and groups "
            L"named Pull Requests or GitHub Pull Requests, including "
            L"their contents. Rename any manual groups with those names "
            L"in a copy of the export, then review it again.";
    }
    if (extras_ && extras_->icons)
      title += L"\n" + ImportNumber(extras_->icons, L"site icon");
    if (extras_ && include_history_ && (extras_->visits || extras_->examined)) {
      title += L"\nHistory — ";
      if (commit)
        title += std::to_wstring(saved_visits_) + L" confirmed saved of ";
      title += ImportNumber(extras_->visits, L"visit") +
               (commit ? L" eligible, " : L" to check, ") +
               ImportNumber(extras_->duplicates, L"duplicate") + L", " +
               std::to_wstring(extras_->skipped) + L" filtered before import";
      if (commit && extras_->skipped_at_save)
        title += L", " + std::to_wstring(extras_->skipped_at_save) +
                 L" skipped at save";
    }
    if (extras_)
      title += extras_->bookmark_summary;
    if (extras_ && extras_->review_listings) {
      if (extras_->listings.rows.empty())
        title += L"\nNo extension listings available.";
      else if (!selected_links_)
        title += eligible_links_ ? L"\nNo extension links selected."
                                 : L"\nNo eligible Web Store links.";
      else
        title += L"\n" + ImportNumber(selected_links_, L"Web Store link") +
                 (commit ? L" added. Open each tab to review installation."
                         : L" selected.");
      title += L" No extensions installed or settings copied.";
    } else {
      title += L"\nExtensions and their settings skipped.";
    }
    if (Firefox()) {
      if (!firefox_target_.id.empty())
        title += L"\nNew Spaces use the existing profile from " +
                 firefox_target_.Label() + L".";
      title += Choice() == Source::kFirefoxRecovery
                   ? L"\nFrom the Firefox recovery copy."
                   : L"\nFrom saved Firefox tabs.";
      title +=
          L" Sign-ins are excluded. Repeating this import creates new Spaces.";
    } else {
      title +=
          L"\nPasswords and cookies skipped. You may need to sign in again. "
          L"Repeating this import creates new profiles.";
    }
    Message(title);
    return true;
  }

  void ShowResult(bool commit, const Counts& counts) {
    const bool profiles = selected_.id.empty();
    const bool done = commit || (!profiles && !counts.pins);
    ShowWarnings();
    step_ = done ? Step::kDone : Step::kReview;
    inputs_.Visibility(Visibility::Collapsed);
    if (done) {
      const auto heading = !commit ? L"No new pins"
                           : extras_ && !extras_->warnings.empty()
                               ? L"Imported with warnings"
                               : L"Imported";
      auto text = SettingsText(heading, 14, true);
      result_heading_.Content(text);
      Name(result_heading_, heading);
      result_heading_.Visibility(Visibility::Visible);
      draft_.reset();
      cancel_.Visibility(Visibility::Collapsed);
    }
    back_.Visibility(done ? Visibility::Collapsed : Visibility::Visible);
    if (profiles) {
      if (!commit && dia_ && Choice() == Source::kDia) {
        if (dia_reader_ && !UpdateDiaProfiles(0, 0))
          return;
        ShowPins(0);
      } else {
        ClearDiaProfiles();
        ClearPins();
      }
      if (extras_ && !extras_->listings.rows.empty()) {
        ShowListings(commit);
        if (step_ == Step::kChoose || step_ == Step::kClosed)
          return;
      }
      if (!ShowProfileCounts(commit))
        return;
    } else {
      std::wstring title = done ? L"Destination — " : L"Import into ";
      Message(title + selected_.Label() + L"\n" + origin_ + L"\n\n" +
              counts.Summary(counts.skipped, commit) +
              (extras_ ? extras_->bookmark_summary : L"") +
              L"\nOnly bookmarks are included. Passwords and cookies are "
              L"skipped. You may need to sign in again.");
    }
    action_.Content(box_value(done ? L"Done" : L"Import"));
    const bool empty =
        !done && SelectingSpaces() && selected_counts_.details.empty();
    action_.IsEnabled(!empty);
    if (empty)
      disclosure_.IsExpanded(true);
    bool focused = false;
    if (done)
      focused = result_heading_.Focus(FocusState::Programmatic);
    else if (warning_.Visibility() == Visibility::Visible)
      focused = warning_.Focus(FocusState::Programmatic);
    else if (links_.Visibility() == Visibility::Visible)
      focused = links_.Focus(FocusState::Programmatic);
    if (!focused) {
      if (empty)
        space_checks_.front().Focus(FocusState::Programmatic);
      else
        action_.Focus(FocusState::Programmatic);
    }
    Animate(false);
  }

  void Animate(bool back) {
    using namespace Microsoft::UI::Xaml::Media::Animation;
    if (motion_)
      motion_.Stop();
    motion_ = Storyboard();
    const bool move =
        Windows::UI::ViewManagement::UISettings().AnimationsEnabled();
    const auto add = [&](const DependencyObject& target,
                         const wchar_t* property, double from, double to) {
      DoubleAnimation animation;
      animation.From(
          box_value(from).as<Windows::Foundation::IReference<double>>());
      animation.To(box_value(to).as<Windows::Foundation::IReference<double>>());
      animation.Duration({std::chrono::milliseconds(move ? 220 : 100),
                          DurationType::TimeSpan});
      CubicEase ease;
      ease.EasingMode(EasingMode::EaseOut);
      animation.EasingFunction(ease);
      Storyboard::SetTarget(animation, target);
      Storyboard::SetTargetProperty(animation, property);
      motion_.Children().Append(animation);
    };
    add(body_, L"Opacity", 0, 1);
    if (move)
      add(offset_, L"X", back ? -24 : 24, 0);
    motion_.Begin();
  }

  HWND settings_;
  void* context_;
  BookmarkImportCallbacks callbacks_;
  std::weak_ptr<int> owner_;
  const bool setup_;
  Step step_ = Step::kClosed;
  uint64_t operation_ = 0, focus_operation_ = 0;
  bool picker_pending_ = false, layout_current_ = false, applying_ = false;
  std::vector<Target> targets_;
  BookmarkSource bookmark_;
  std::vector<BrowserProfileSource> rows_;
  std::vector<CheckBox> checks_, space_checks_;
  StackPanel profile_actions_;
  TextBlock profile_status_ = SettingsText(L"", 13);
  bool updating_profiles_ = false, refreshing_spaces_ = false;
  int32_t snapshot_index_ = -1;
  SnapshotTime snapshot_time_ = BrowserImportReader<SnapshotTime>(
      callbacks_,
      "aven_core_browser_import_snapshot_time");
  using ArchiveReader = decltype(&aven_core_browser_import_archive);
  using LayoutReader = decltype(&aven_core_browser_import_layout);
  ArchiveReader archive_reader_ =
      BrowserImportReader<ArchiveReader>(callbacks_,
                                         "aven_core_browser_import_archive");
  LayoutReader layout_reader_ =
      BrowserImportReader<LayoutReader>(callbacks_,
                                        "aven_core_browser_import_layout");
  LayoutCounts layout_counts_;
  SpaceReader space_reader_ =
      BrowserImportReader<SpaceReader>(callbacks_,
                                       "aven_core_browser_import_spaces");
  uint64_t space_generation_ = 0;
  ProfileCounts selected_counts_;
  std::shared_ptr<BrowserExtras> saved_extras_;
  Target selected_, firefox_target_;
  FirefoxTarget firefox_ = callbacks_.profiles()
                               ? BrowserImportReader<FirefoxTarget>(
                                     callbacks_,
                                     "aven_core_browser_import_firefox_target")
                               : nullptr;
  int32_t firefox_index_ = -1;
  std::wstring origin_, discovery_warning_;
  ProfileCounts profile_counts_;
  std::shared_ptr<void> draft_;
  std::shared_ptr<std::atomic_bool> cancelled_;
  Border editor_{nullptr}, landing_{nullptr};
  StackPanel body_{nullptr}, inputs_, details_;
  Grid tiles_;
  ComboBox source_, spaces_;
  CheckBox existing_, history_, review_links_;
  static constexpr auto kListingHint =
      L"Read extension names and status from Chromium and Opera preferences "
      L"only for profiles included with bookmarks or history. "
      L"Choose Web Store tabs before saving. Each installation requires "
      L"separate approval in the store.";
  TextBlock listing_hint_ = SettingsText(L"", 13, false, true);
  ExtensionListingReader listing_reader_{callbacks_};
  Expander links_;
  StackPanel link_rows_;
  Button all_links_;
  std::vector<CheckBox> link_checks_;
  std::vector<ExtensionListings::Row> saved_links_;
  int32_t selected_links_ = 0, eligible_links_ = 0;
  bool editing_links_ = false;
  bool include_history_ = false;
  std::shared_ptr<BrowserExtras> extras_;
  std::shared_ptr<void> history_job_;
  size_t history_index_ = 0;
  uint64_t history_started_ = 0;
  int32_t saved_visits_ = 0;
  Microsoft::UI::Dispatching::DispatcherQueueTimer history_timer_{nullptr};
  DiaProfileReader dia_reader_{callbacks_};
  StackPanel dia_folder_, dia_panel_, dia_rows_, dia_paging_;
  Button dia_choose_, dia_remove_, dia_reset_, dia_previous_, dia_next_;
  TextBlock dia_path_ = SettingsText(L"", 13);
  TextBlock dia_notice_ = SettingsText(L"", 13, false, true);
  size_t dia_offset_ = 0;
  uint64_t dia_generation_ = 0;
  bool dia_refreshing_ = false;
  bool dia_enabled_ = false;
  struct DiaRow {
    TextBlock label;
    ComboBox menu;
  };
  std::vector<DiaRow> dia_controls_;
  DiaPins dia_ =
      BrowserImportReader<DiaPins>(callbacks_,
                                   "aven_core_browser_import_dia_pins");
  std::shared_ptr<void> saved_export_;
  uint64_t pin_generation_ = 0;
  int32_t pin_total_ = 0, pin_offset_ = 0;
  ContentControl result_heading_, warning_;
  StackPanel warning_rows_;
  Expander disclosure_, pins_, warnings_;
  StackPanel pin_rows_, paging_;
  Button previous_, next_;
  Button launch_, pick_, action_, cancel_, back_;
  TranslateTransform offset_;
  Microsoft::UI::Xaml::Media::Animation::Storyboard motion_{nullptr};
  TextBlock file_ = SettingsText(L"", 13, false, true);
  static constexpr auto kHistoryLimit =
      L"Up to 100,000 visits or 64 MiB in total. Aven checks profiles in "
      L"display order, newest visits first within each profile.";
  TextBlock history_hint_ = SettingsText(kHistoryLimit, 13, false, true);
  TextBlock message_ = SettingsText(L"");
};

}  // namespace aven::winui
#endif
