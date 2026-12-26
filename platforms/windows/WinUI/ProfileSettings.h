#ifndef AVEN_WINDOWS_WINUI_PROFILE_SETTINGS_H_
#define AVEN_WINDOWS_WINUI_PROFILE_SETTINGS_H_

#include <array>
#include <functional>
#include <memory>
#include <utility>
#include "AvenPrompt.h"
#include "IconPicker.h"
#include "ProfileSettingsSnapshot.h"
#include "SettingsStyle.h"

namespace aven::winui {
class ProfileSettings {
 public:
  ProfileSettings(void* context,
                  HWND settings,
                  ProfilesSettingsCallbacks callbacks,
                  const ComboBox& picker,
                  std::weak_ptr<int> owner,
                  std::function<bool(const std::string&)> can_edit,
                  std::function<void(const std::string&, int32_t)> changed)
      : context_(context),
        settings_(settings),
        callbacks_(callbacks),
        owner_(std::move(owner)),
        can_edit_(std::move(can_edit)),
        changed_(std::move(changed)) {
    header_.Spacing(8);
    manage_.Content(box_value(L"Manage Profiles"));
    Name(manage_, L"Manage profiles");
    MenuFlyout menu;
    create_.Text(L"New Profile\u2026");
    edit_.Text(L"Edit Profile\u2026");
    remove_.Text(L"Remove Profile\u2026");
    menu.Items().Append(create_);
    menu.Items().Append(edit_);
    menu.Items().Append(MenuFlyoutSeparator());
    menu.Items().Append(remove_);
    menu.Opening([this, life = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
      if (!life.expired())
        menu_profile_ = snapshot_.selected;
    });
    menu.Closed([this, life = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
      if (life.expired())
        return;
      const auto kind = std::exchange(menu_kind_, -1);
      if (kind >= 0 && menu_profile_ == snapshot_.selected)
        OpenDraft(kind);
    });
    manage_.Flyout(menu);
    Grid row;
    for (int index = 0; index < 3; ++index) {
      ColumnDefinition column;
      column.Width({index == 1 ? 1.0 : 0.0,
                    index == 1 ? GridUnitType::Star : GridUnitType::Auto});
      row.ColumnDefinitions().Append(column);
    }
    for (int index = 0; index < 2; ++index) {
      RowDefinition line;
      line.Height({0, GridUnitType::Auto});
      row.RowDefinitions().Append(line);
    }
    row.ColumnSpacing(12);
    row.RowSpacing(8);
    const auto label = SettingsText(L"Browsing profile");
    label.FontWeight(Windows::UI::Text::FontWeights::SemiBold());
    label.VerticalAlignment(VerticalAlignment::Center);
    picker.Header(nullptr);
    picker.VerticalAlignment(VerticalAlignment::Center);
    manage_.VerticalAlignment(VerticalAlignment::Center);
    Grid::SetColumn(picker, 1);
    Grid::SetColumn(manage_, 2);
    row.Children().Append(label);
    row.Children().Append(picker);
    row.Children().Append(manage_);
    row.SizeChanged([](const auto& sender, const SizeChangedEventArgs& event) {
      const auto children = sender.template as<Grid>().Children();
      const bool narrow = event.NewSize().Width < 480;
      Grid::SetColumnSpan(children.GetAt(0).as<FrameworkElement>(),
                          narrow ? 3 : 1);
      Grid::SetColumn(children.GetAt(1).as<FrameworkElement>(), narrow ? 0 : 1);
      Grid::SetColumnSpan(children.GetAt(1).as<FrameworkElement>(),
                          narrow ? 2 : 1);
      for (uint32_t index = 1; index < 3; ++index)
        Grid::SetRow(children.GetAt(index).as<FrameworkElement>(),
                     narrow ? 1 : 0);
    });
    header_.Children().Append(row);
    count_ = SettingsText(L"", 12, false, true);
    header_.Children().Append(count_);
    data_.Spacing(12);
    data_.Children().Append(SettingsText(L"Browsing data", 15, true));
    StackPanel pages;
    const std::array<std::pair<const wchar_t*, int32_t>, 6> destinations{
        {{L"Privacy and Security", AVEN_PROFILE_PAGE_PRIVACY},
         {L"Third-Party Cookies", AVEN_PROFILE_PAGE_COOKIES},
         {L"Passwords", AVEN_PROFILE_PAGE_PASSWORDS},
         {L"Credit Cards", AVEN_PROFILE_PAGE_PAYMENTS},
         {L"Notifications", AVEN_PROFILE_PAGE_NOTIFICATIONS},
         {L"Clear Chromium Browsing Data", AVEN_PROFILE_PAGE_CLEAR_DATA}}};
    const auto life = std::weak_ptr<int>(lifetime_);
    for (const auto& [label, destination] : destinations) {
      Button button;
      button.Content(box_value(L"Open"));
      Name(button, label);
      button.Click([this, life, destination](auto&&, auto&&) {
        if (!life.expired())
          OpenPage(destination);
      });
      destinations_.push_back(button);
      AppendSettingsRow(pages, label, button);
    }
    data_.Children().Append(SettingsCard(pages));
    BuildStreaming();
    status_ = ProfileSettingsLabel(L"");
    error_ = ProfileSettingsLabel(L"");
    for (const auto& label : {status_, error_}) {
      Automation::AutomationProperties::SetLiveSetting(
          label, Automation::Peers::AutomationLiveSetting::Polite);
      header_.Children().Append(label);
    }
    locked_.Spacing(12);
    locked_.Children().Append(
        ProfileSettingsLabel(L"Private Profile Locked", 18, true));
    locked_.Children().Append(
        ProfileSettingsLabel(L"Unlock its private Space to view or change this "
                             L"profile's settings."));
    open_space_.Content(box_value(L"Open This Profile's Space"));
    locked_.Children().Append(open_space_);
    create_.Click([this, life](auto&&, auto&&) {
      if (!life.expired() && menu_profile_ == snapshot_.selected)
        menu_kind_ = AVEN_PROFILE_CREATE;
    });
    edit_.Click([this, life](auto&&, auto&&) {
      if (!life.expired() && menu_profile_ == snapshot_.selected)
        menu_kind_ = AVEN_PROFILE_EDIT;
    });
    remove_.Click([this, life](auto&&, auto&&) {
      if (!life.expired() && menu_profile_ == snapshot_.selected)
        menu_kind_ = AVEN_PROFILE_REMOVE;
    });
    open_space_.Click([this, life](auto&&, auto&&) {
      if (life.expired() || !CanAct() || dialog_ ||
          !callbacks_.open_locked_space)
        return;
      calling_ = true;
      const bool opened = callbacks_.open_locked_space(
          context_, settings_, ProfileSettingsArea::kProfiles,
          snapshot_.selected.c_str());
      if (life.expired())
        return;
      calling_ = false;
      if (!opened)
        error_.Text(L"The profile's Space changed. Select the profile again.");
    });
  }
  ~ProfileSettings() {
    Close();
    lifetime_.reset();
  }
  StackPanel header() const { return header_; }
  StackPanel data() const { return data_; }
  StackPanel locked() const { return locked_; }
  const std::string& selected() const { return snapshot_.selected; }
  const std::vector<SettingsProfileRow>& profiles() const {
    return snapshot_.profiles;
  }
  bool readable() const { return readable_; }
  bool accessible() const { return readable_ && snapshot_.accessible; }
  bool dialog_open() const { return !!dialog_; }
  FrameworkElement editing_root() const {
    return dialog_ && !composing() &&
                   (!icon_picker_ || !icon_picker_->EmojiPopupOpen())
               ? dialog_.Content().try_as<FrameworkElement>()
               : nullptr;
  }
  bool has_draft() const { return draft_ != nullptr; }
  bool calling() const { return calling_; }
  bool composing() const { return composing_name_ || composing_icon_; }
  void Dismiss() {
    if (!dialog_ || composing() ||
        (icon_picker_ && icon_picker_->DismissEmojiPopup()))
      return;
    dialog_.Hide();
  }
  void Close() {
    dialog_lifetime_.reset();
    if (dialog_) {
      dialog_.Closed(closed_token_);
      dialog_.Hide();
    }
    DisposeDraft();
  }
  bool Refresh(const std::string& profile) {
    if (calling_ || owner_.expired())
      return false;
    const auto life = std::weak_ptr<int>(lifetime_);
    ProfileSettingsSnapshot next;
    calling_ = true;
    const bool read =
        callbacks_.read(context_, settings_, ProfileSettingsArea::kProfiles,
                        profile.c_str(), &next, ProfileSettingsSnapshot::Copy);
    if (life.expired() || owner_.expired())
      return false;
    calling_ = false;
    const bool valid =
        read && next.calls == 1 && next.valid && next.selected == profile;
    if (!valid || !next.accessible || !readable_ ||
        snapshot_.selected != profile)
      candidates_.IsExpanded(false);
    if (valid) {
      if (!readable_ || snapshot_.selected != profile) {
        Close();
        local_error_.clear();
      }
      const bool unchanged = readable_ && snapshot_ == next;
      snapshot_ = std::move(next);
      readable_ = true;
      if (!snapshot_.accessible && dialog_ &&
          draft_kind_ != AVEN_PROFILE_CREATE)
        Close();
      if (!unchanged)
        Render();
    } else {
      readable_ = false;
      Close();
      snapshot_ = {};
      snapshot_.selected = profile;
      local_error_ =
          L"Could not read this profile's settings. Reopen Settings and try "
          L"again.";
      Render();
    }
    return valid;
  }

 private:
  friend struct SidebarSpacesTest;
  void BuildStreaming() {
    data_.Children().Append(SettingsText(L"Streaming playback", 15, true));
    data_.Children().Append(SettingsText(
        L"This profile uses Chromium. This build doesn’t include "
        L"Widevine, so videos that require it won’t play. Playback suggestions "
        L"and automatic switching are unavailable.",
        13, false, true));
    const auto module = GetModuleHandleW(L"AvenCoreDesktopBridge.dll");
    const auto visit =
        module ? reinterpret_cast<decltype(&aven_core_streaming_sites_visit)>(
                     GetProcAddress(module, "aven_core_streaming_sites_visit"))
               : nullptr;
    std::vector<std::string> hosts;
    if (!visit ||
        !visit(&hosts,
               [](void* context, const char* host) {
                 static_cast<std::vector<std::string>*>(context)->emplace_back(
                     host);
               }) ||
        hosts.empty())
      return;
    StackPanel list;
    list.Spacing(6);
    list.Children().Append(SettingsText(
        L"These exact sites may use protected video. Listing a site doesn’t "
        L"confirm support or change how it opens.",
        12, false, true));
    for (const auto& host : hosts)
      list.Children().Append(SettingsText(to_hstring(host).c_str(), 13));
    candidates_.HorizontalAlignment(HorizontalAlignment::Stretch);
    candidates_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    candidates_.Header(box_value(L"Candidate sites"));
    Name(candidates_, L"Candidate sites");
    candidates_.Content(list);
    data_.Children().Append(candidates_);
  }

  bool CanAct() {
    return readable_ && !calling_ && !owner_.expired() && !snapshot_.pending &&
           can_edit_(snapshot_.selected);
  }
  void OpenPage(int32_t destination) {
    if (dialog_ || !CanAct() || !snapshot_.can_open_pages ||
        !callbacks_.open_page)
      return;
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto id = snapshot_.selected;
    std::wstring error;
    calling_ = true;
    const bool accepted = callbacks_.open_page(
        context_, settings_, ProfileSettingsArea::kProfiles, id.c_str(),
        destination, &error, CopyProfileSettingsError);
    if (life.expired() || owner_.expired())
      return;
    calling_ = false;
    local_error_ = accepted ? L""
                   : error.empty()
                       ? L"Could not open this profile's settings. Try again."
                       : error;
    if (IsWindowVisible(settings_))
      Refresh(id);
    Render();
  }
  struct DraftValues {
    std::string name, icon;
    bool valid = false;
    unsigned calls = 0;
  };
  static void CopyDraft(void* sink,
                        const char* name,
                        const char* icon,
                        int32_t valid) {
    auto& values = *static_cast<DraftValues*>(sink);
    ++values.calls;
    if (name)
      values.name = name;
    if (icon)
      values.icon = icon;
    values.valid = valid;
  }
  void OpenDraft(int32_t kind) {
    if (dialog_ || !CanAct() ||
        (kind != AVEN_PROFILE_CREATE && !snapshot_.accessible) ||
        (kind == AVEN_PROFILE_REMOVE && !snapshot_.can_remove) ||
        (kind == AVEN_PROFILE_CLEAR_ARCHIVE && !snapshot_.archived_count))
      return;
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto close = callbacks_.close_draft;
    auto* value = callbacks_.open_draft(context_, settings_,
                                        snapshot_.selected.c_str(), kind);
    if (life.expired()) {
      if (value)
        close(value);
      return;
    }
    if (!value) {
      local_error_ = L"The profile changed. Refresh it and try again.";
      Render();
      return;
    }
    draft_ = value;
    draft_kind_ = kind;
    DraftValues values;
    if (!callbacks_.read_draft(context_, settings_, draft_, &values,
                               CopyDraft) ||
        values.calls != 1) {
      DisposeDraft();
      local_error_ =
          L"Could not read this profile. Reopen the dialog to try again.";
      Render();
      return;
    }
    try {
      dialog_lifetime_ = std::make_shared<int>(0);
      const auto weak = std::weak_ptr<int>(dialog_lifetime_);
      dialog_ = ContentDialog();
      dialog_.XamlRoot(header_.XamlRoot());
      const bool editing =
          kind == AVEN_PROFILE_CREATE || kind == AVEN_PROFILE_EDIT;
      dialog_.Title(box_value(kind == AVEN_PROFILE_CREATE ? L"New Profile"
                              : kind == AVEN_PROFILE_EDIT ? L"Edit Profile"
                              : kind == AVEN_PROFILE_REMOVE
                                  ? L"Remove this profile from Aven?"
                                  : L"Clear archived tabs for this profile?"));
      winui::AvenPrompt::Decorate(
          dialog_, editing ? PromptKind::kNormal : PromptKind::kDestructive,
          editing);
      dialog_.PrimaryButtonText(kind == AVEN_PROFILE_CREATE ? L"Create Profile"
                                : editing                   ? L"Save"
                                : kind == AVEN_PROFILE_REMOVE
                                    ? L"Remove Profile"
                                    : L"Clear Archived Tabs");
      dialog_.CloseButtonText(L"Cancel");
      dialog_.DefaultButton(editing ? ContentDialogButton::Primary
                                    : ContentDialogButton::Close);
      StackPanel content;
      content.Spacing(12);
      content.MinWidth(300);
      if (editing) {
        name_ = TextBox();
        name_.Header(box_value(L"Name"));
        name_.MaxLength(4096);
        name_.Text(to_hstring(values.name));
        Name(name_, L"Profile name");
        icon_picker_ =
            IconPicker::Create(to_hstring(values.icon), L"Use Default");
        icon_picker_->emoji.MaxLength(64);
        content.Children().Append(name_);
        content.Children().Append(icon_picker_->view);
        icon_picker_->changed = [this, weak] {
          if (!weak.expired())
            ValidateDraft();
        };
        name_.TextChanged([this, weak](auto&&, auto&&) {
          if (!weak.expired())
            ValidateDraft();
        });
        for (const auto& field : {name_, icon_picker_->emoji}) {
          field.TextCompositionStarted(
              [this, weak](const auto& sender, auto&&) {
                if (weak.expired())
                  return;
                if (sender.template as<TextBox>() == name_)
                  composing_name_ = true;
                else
                  composing_icon_ = true;
                dialog_.IsPrimaryButtonEnabled(false);
              });
          field.TextCompositionEnded([this, weak](const auto& sender, auto&&) {
            if (weak.expired())
              return;
            if (sender.template as<TextBox>() == name_)
              composing_name_ = false;
            else
              composing_icon_ = false;
            ValidateDraft();
          });
        }
      } else {
        content.Children().Append(ProfileSettingsLabel(
            (L"Browsing profile: " + to_hstring(values.name)).c_str()));
        content.Children().Append(ProfileSettingsLabel(
            kind == AVEN_PROFILE_REMOVE
                ? L"The profile must have no Spaces, tabs, Glance windows or "
                  L"archived tabs. Its site data will stay on disk."
                : L"This removes closed tabs and their saved navigation from "
                  L"this profile's Aven archive. Open tabs and their session "
                  L"history stay separate."));
      }
      dialog_error_ = ProfileSettingsLabel(L"");
      dialog_error_.Visibility(Visibility::Collapsed);
      Automation::AutomationProperties::SetLiveSetting(
          dialog_error_, Automation::Peers::AutomationLiveSetting::Polite);
      content.Children().Append(dialog_error_);
      dialog_.Content(content);
      dialog_.PrimaryButtonClick([this, weak](auto&&, const auto& event) {
        if (!weak.expired())
          event.Cancel(!SaveDraft());
      });
      closed_token_ = dialog_.Closed([this, weak](auto&&, auto&&) {
        if (weak.expired())
          return;
        const auto saved = draft_saved_;
        const auto id = saved_id_;
        const auto kind = draft_kind_;
        DisposeDraft();
        header_.DispatcherQueue().TryEnqueue(
            [this, life = std::weak_ptr<int>(lifetime_), saved, id, kind] {
              if (life.expired() || owner_.expired())
                return;
              if (saved)
                changed_(id, kind);
              if (!life.expired() && !owner_.expired()) {
                manage_.Focus(FocusState::Programmatic);
              }
            });
      });
      if (editing) {
        dialog_.Opened([this, weak](auto&&, auto&&) {
          if (!weak.expired())
            name_.Focus(FocusState::Programmatic);
        });
        ValidateDraft();
      }
      dialog_.ShowAsync();
    } catch (const hresult_error&) {
      DisposeDraft();
      local_error_ = L"Could not open the profile dialog. Try again.";
      Render();
    }
  }
  bool ValidateDraft() {
    if (!draft_ || calling_ || draft_saved_ || composing() || owner_.expired())
      return false;
    DraftValues values;
    const auto name = to_string(name_.Text()),
               icon = to_string(icon_picker_->Value());
    const bool read =
        name.find('\0') == std::string::npos &&
        icon.find('\0') == std::string::npos &&
        callbacks_.edit_draft(context_, settings_, draft_, name.c_str(),
                              icon.c_str(), &values, CopyDraft);
    const bool valid = read && values.calls == 1 && values.valid;
    dialog_.IsPrimaryButtonEnabled(valid);
    dialog_error_.Visibility(valid ? Visibility::Collapsed
                                   : Visibility::Visible);
    dialog_error_.Text(
        valid
            ? L""
            : L"Enter a name. The optional icon can be a preset or one emoji.");
    return valid;
  }
  bool SaveDraft() {
    if (!CanAct() || !draft_ || draft_saved_ || composing() ||
        (icon_picker_ && icon_picker_->EmojiPopupOpen()) ||
        ((draft_kind_ == AVEN_PROFILE_CREATE ||
          draft_kind_ == AVEN_PROFILE_EDIT) &&
         !ValidateDraft()))
      return false;
    const auto weak = std::weak_ptr<int>(dialog_lifetime_);
    struct Result {
      std::string id;
      std::wstring error;
      unsigned calls = 0;
    } result;
    calling_ = true;
    dialog_.IsPrimaryButtonEnabled(false);
    dialog_error_.Text(L"Saving changes\u2026");
    dialog_error_.Visibility(Visibility::Visible);
    const bool accepted = callbacks_.save_draft(
        context_, settings_, draft_, &result,
        [](void* sink, const char* id) {
          auto& result = *static_cast<Result*>(sink);
          ++result.calls;
          if (id)
            result.id = id;
        },
        [](void* sink, const wchar_t* text) {
          if (text)
            static_cast<Result*>(sink)->error = text;
        });
    if (weak.expired() || owner_.expired())
      return accepted;
    calling_ = false;
    draft_saved_ = accepted && result.calls == 1 && !result.id.empty();
    saved_id_ = result.id;
    if (!draft_saved_) {
      dialog_.IsPrimaryButtonEnabled(true);
      dialog_error_.Text(result.error.empty()
                             ? L"The profile changed or could not be saved. "
                               L"Cancel and reopen this dialog to try again."
                             : result.error);
    }
    return draft_saved_;
  }
  void DisposeDraft() {
    dialog_lifetime_.reset();
    dialog_ = nullptr;
    closed_token_ = {};
    if (draft_)
      callbacks_.close_draft(std::exchange(draft_, nullptr));
    name_ = nullptr;
    icon_picker_.reset();
    dialog_error_ = nullptr;
    composing_name_ = false;
    composing_icon_ = false;
    draft_saved_ = false;
    saved_id_.clear();
  }
  void Render() {
    updating_ = true;
    const bool ready = readable_ && snapshot_.accessible && !snapshot_.pending;
    const auto row = std::ranges::find(snapshot_.profiles, snapshot_.selected,
                                       &SettingsProfileRow::id);
    count_.Text(!readable_ || row == snapshot_.profiles.end()
                    ? L""
                    : L"Spaces using this profile: " + to_hstring(row->spaces));
    manage_.IsEnabled(readable_ && !snapshot_.pending);
    create_.IsEnabled(readable_ && !snapshot_.pending);
    edit_.IsEnabled(ready);
    remove_.IsEnabled(ready && snapshot_.can_remove);
    for (const auto& button : destinations_)
      button.IsEnabled(ready && snapshot_.can_open_pages);
    status_.Text(readable_ ? snapshot_.status : L"");
    error_.Text(local_error_);
    status_.Visibility(status_.Text().empty() ? Visibility::Collapsed
                                              : Visibility::Visible);
    error_.Visibility(local_error_.empty() ? Visibility::Collapsed
                                           : Visibility::Visible);
    open_space_.Visibility(callbacks_.open_locked_space &&
                                   !snapshot_.locked_space_name.empty()
                               ? Visibility::Visible
                               : Visibility::Collapsed);
    if (!snapshot_.locked_space_name.empty())
      open_space_.Content(box_value(
          hstring(L"Open \u201c" + snapshot_.locked_space_name + L"\u201d")));
    updating_ = false;
  }
  void* context_;
  HWND settings_;
  ProfilesSettingsCallbacks callbacks_;
  std::weak_ptr<int> owner_;
  std::function<bool(const std::string&)> can_edit_;
  std::function<void(const std::string&, int32_t)> changed_;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0), dialog_lifetime_;
  ProfileSettingsSnapshot snapshot_;
  bool readable_ = false, calling_ = false, updating_ = false;
  std::wstring local_error_;
  StackPanel header_, data_, locked_;
  Expander candidates_;
  DropDownButton manage_;
  Button open_space_;
  MenuFlyoutItem create_, edit_, remove_;
  TextBlock count_{nullptr}, status_{nullptr}, error_{nullptr};
  std::vector<Button> destinations_;
  void* draft_ = nullptr;
  int32_t draft_kind_ = AVEN_PROFILE_CREATE, menu_kind_ = -1;
  bool draft_saved_ = false, composing_name_ = false, composing_icon_ = false;
  std::string saved_id_, menu_profile_;
  ContentDialog dialog_{nullptr};
  event_token closed_token_{};
  TextBox name_{nullptr};
  std::shared_ptr<IconPicker> icon_picker_;
  TextBlock dialog_error_{nullptr};
};
}  // namespace aven::winui
#endif
