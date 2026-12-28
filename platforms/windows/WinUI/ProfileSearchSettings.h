#ifndef AVEN_WINDOWS_WINUI_PROFILE_SEARCH_SETTINGS_H_
#define AVEN_WINDOWS_WINUI_PROFILE_SEARCH_SETTINGS_H_

#include <algorithm>
#include <functional>
#include <memory>
#include <set>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include "../chromium/ui_bridge.h"
#include "SidebarStyle.h"
#include "SettingsStyle.h"

namespace aven::winui {

// The parent owns the profile picker and the existing provider drafts.
class ProfileSearchSettings {
 public:
  ProfileSearchSettings(void* context,
                        NativeSearchSettingsCallbacks callbacks,
                        std::weak_ptr<int> owner,
                        std::function<bool(const std::string&)> can_edit,
                        std::function<void()> changed)
      : context_(context),
        callbacks_(callbacks),
        owner_(std::move(owner)),
        can_edit_(std::move(can_edit)),
        changed_(std::move(changed)) {
    Build();
  }

  ~ProfileSearchSettings() { lifetime_.reset(); }

  StackPanel root() const { return root_; }

  static bool Available(NativeSearchSettingsCallbacks callbacks) {
    return callbacks.read && callbacks.set_engine &&
           callbacks.set_suggestions && callbacks.retry_mirror &&
           callbacks.open_manage;
  }

  bool Refresh(const std::string& profile) {
    if (calling_ || owner_.expired())
      return false;
    if (profile.empty()) {
      snapshot_ = {};
      readable_ = false;
      local_error_ =
          L"Could not read these search settings. Select this "
          L"profile again.";
      Render();
      return false;
    }
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto owner = owner_;
    const std::string requested = profile;
    Snapshot next;
    calling_ = true;
    const bool read =
        callbacks_.read(context_, requested.c_str(), &next, &CopySnapshot);
    if (lifetime.expired() || owner.expired())
      return false;
    calling_ = false;
    const bool valid =
        read && next.received && next.valid && next.profile == requested;
    if (valid) {
      if (!readable_ || snapshot_.profile != requested)
        local_error_.clear();
      const bool unchanged = readable_ && snapshot_ == next;
      snapshot_ = std::move(next);
      readable_ = true;
      if (!unchanged)
        Render();
    } else {
      snapshot_ = {};
      readable_ = false;
      local_error_ =
          L"Could not read these search settings. Select this "
          L"profile again.";
      Render();
    }
    return valid;
  }

 private:
  friend struct SidebarSpacesTest;
  struct Engine {
    std::wstring keyword;
    std::wstring name;
    bool selectable;
    bool operator==(const Engine&) const = default;
  };

  struct Snapshot {
    std::string profile;
    uint64_t revision = 0;
    NativeSearchAvailability availability = NativeSearchAvailability::kLoading;
    bool engine_controlled = false;
    bool suggestions_controlled = false;
    bool can_set_engine = false;
    bool can_set_suggestions = false;
    bool can_open_manage = false;
    bool operation_pending = false;
    bool suggestions = false;
    std::wstring keyword;
    std::wstring name;
    std::wstring status;
    NativeSearchMirrorStatus mirror_status = NativeSearchMirrorStatus::kSynced;
    std::wstring mirror_error;
    std::vector<Engine> engines;
    bool received = false;
    bool valid = true;
    bool operator==(const Snapshot&) const = default;
  };

  static void CopySnapshot(void* sink,
                           const WebsiteProfileOption* profiles,
                           size_t profile_count,
                           const char* selected,
                           const NativeSearchSettingsDisplay& settings,
                           const NativeSearchEngineDisplay* engines,
                           size_t engine_count) {
    auto& data = *static_cast<Snapshot*>(sink);
    if (data.received || !selected || !*selected ||
        (profile_count && !profiles) || (engine_count && !engines) ||
        !settings.keyword || !settings.name || !settings.status ||
        !settings.mirror_error ||
        (settings.availability != NativeSearchAvailability::kLoading &&
         settings.availability != NativeSearchAvailability::kReady &&
         settings.availability != NativeSearchAvailability::kUnavailable) ||
        (settings.mirror_status != NativeSearchMirrorStatus::kSynced &&
         settings.mirror_status != NativeSearchMirrorStatus::kPending &&
         settings.mirror_status != NativeSearchMirrorStatus::kFailed)) {
      data.valid = false;
      return;
    }
    data.received = true;
    std::set<std::string> profile_ids;
    for (size_t i = 0; i < profile_count; ++i) {
      if (!profiles[i].id || !*profiles[i].id || !profiles[i].name ||
          !profile_ids.insert(profiles[i].id).second) {
        data.valid = false;
        return;
      }
    }
    if (!profile_ids.contains(selected)) {
      data.valid = false;
      return;
    }
    data.profile = selected;
    data.revision = settings.revision;
    data.availability = settings.availability;
    data.engine_controlled = settings.engine_controlled;
    data.suggestions_controlled = settings.suggestions_controlled;
    data.can_set_engine = settings.can_set_engine;
    data.can_set_suggestions = settings.can_set_suggestions;
    data.can_open_manage = settings.can_open_manage;
    data.operation_pending = settings.operation_pending;
    data.suggestions = settings.suggestions;
    data.keyword = settings.keyword;
    data.name = settings.name;
    data.status = settings.status;
    data.mirror_status = settings.mirror_status;
    data.mirror_error = settings.mirror_error;
    std::set<std::wstring> keywords;
    for (size_t i = 0; i < engine_count; ++i) {
      const auto& row = engines[i];
      if (!row.keyword || !*row.keyword || !row.name ||
          !keywords.insert(row.keyword).second) {
        data.valid = false;
        return;
      }
      data.engines.push_back({row.keyword, row.name, row.selectable});
    }
  }

  enum class Action { kEngine, kSuggestions, kRetry, kManage };

  void Invoke(Action action,
              const std::wstring& keyword = L"",
              bool suggestions = false) {
    if (updating_ || calling_ || !readable_ || snapshot_.operation_pending ||
        owner_.expired())
      return;
    const bool ready =
        snapshot_.availability == NativeSearchAvailability::kReady;
    if ((action == Action::kEngine &&
         (!ready || snapshot_.engine_controlled || !snapshot_.can_set_engine ||
          keyword == snapshot_.keyword ||
          !std::ranges::any_of(snapshot_.engines,
                               [&](const Engine& row) {
                                 return row.keyword == keyword &&
                                        row.selectable;
                               }))) ||
        (action == Action::kSuggestions &&
         (!ready || snapshot_.suggestions_controlled ||
          !snapshot_.can_set_suggestions ||
          suggestions == snapshot_.suggestions)) ||
        (action == Action::kRetry &&
         (!ready ||
          snapshot_.mirror_status != NativeSearchMirrorStatus::kFailed)) ||
        (action == Action::kManage && (!ready || !snapshot_.can_open_manage))) {
      Render();
      return;
    }
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto owner = owner_;
    const auto profile = snapshot_.profile;
    const auto revision = snapshot_.revision;
    const auto can_edit = can_edit_;
    const bool admitted = can_edit(profile);
    if (lifetime.expired() || owner.expired())
      return;
    if (!admitted || !readable_ || snapshot_.profile != profile ||
        snapshot_.revision != revision) {
      Render();
      return;
    }
    std::wstring error;
    const auto receive_error = [](void* sink, const wchar_t* message) {
      if (message)
        *static_cast<std::wstring*>(sink) = message;
    };
    calling_ = true;
    bool accepted = false;
    switch (action) {
      case Action::kEngine:
        accepted =
            callbacks_.set_engine(context_, profile.c_str(), revision,
                                  keyword.c_str(), &error, receive_error);
        break;
      case Action::kSuggestions:
        accepted =
            callbacks_.set_suggestions(context_, profile.c_str(), revision,
                                       suggestions, &error, receive_error);
        break;
      case Action::kRetry:
        accepted = callbacks_.retry_mirror(context_, profile.c_str(), revision,
                                           &error, receive_error);
        break;
      case Action::kManage:
        accepted = callbacks_.open_manage(context_, profile.c_str(), revision,
                                          &error, receive_error);
        break;
    }
    if (lifetime.expired() || owner.expired())
      return;
    calling_ = false;
    local_error_ = accepted        ? L""
                   : error.empty() ? L"Could not change these search settings. "
                                     L"Try again."
                                   : std::move(error);
    Render();
    // The parent rereads both sections. Effective native state owns readback.
    const auto changed = changed_;
    changed();
  }

  static TextBlock Label(const wchar_t* text, bool heading = false) {
    TextBlock label;
    label.Text(text);
    label.FontSize(heading ? 15 : 13);
    label.TextWrapping(TextWrapping::Wrap);
    if (heading) {
      label.FontWeight(Windows::UI::Text::FontWeight{600});
      Automation::AutomationProperties::SetHeadingLevel(
          label, Automation::Peers::AutomationHeadingLevel::Level2);
    }
    return label;
  }

  void Build() {
    root_.Spacing(12);
    root_.Children().Append(Label(L"Search", true));
    StackPanel rows;
    Name(engine_, L"Search engine");
    engine_.MaxWidth(200);
    AppendSettingsRow(rows, L"Search engine", engine_);
    manage_.Content(box_value(L"Search Settings\u2026"));
    Name(manage_, L"Manage search engines");
    AppendSettingsRow(rows, L"Manage search engines", manage_);
    suggestions_.Header(box_value(L"Include search engine suggestions"));
    Name(suggestions_, L"Include search engine suggestions");
    AppendSettingsRow(rows, L"Include search engine suggestions", suggestions_);
    root_.Children().Append(SettingsCard(rows));
    status_ = Label(L"Loading search settings\u2026");
    error_ = Label(L"");
    for (const auto& label : {status_, error_}) {
      Automation::AutomationProperties::SetLiveSetting(
          label, Automation::Peers::AutomationLiveSetting::Polite);
      root_.Children().Append(label);
    }
    retry_.Content(box_value(L"Retry saving"));
    Name(retry_, L"Retry saving search settings");
    root_.Children().Append(retry_);
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto owner = owner_;
    engine_.SelectionChanged([this, lifetime, owner](auto&&, auto&&) {
      if (lifetime.expired() || owner.expired() || updating_)
        return;
      const int index = engine_.SelectedIndex();
      if (index >= 0 && static_cast<size_t>(index) < displayed_.size())
        Invoke(Action::kEngine, displayed_[index].keyword);
    });
    suggestions_.Toggled([this, lifetime, owner](auto&&, auto&&) {
      if (!lifetime.expired() && !owner.expired() && !updating_)
        Invoke(Action::kSuggestions, L"", suggestions_.IsOn());
    });
    manage_.Click([this, lifetime, owner](auto&&, auto&&) {
      if (!lifetime.expired() && !owner.expired())
        Invoke(Action::kManage);
    });
    retry_.Click([this, lifetime, owner](auto&&, auto&&) {
      if (!lifetime.expired() && !owner.expired())
        Invoke(Action::kRetry);
    });
    Render();
  }

  void Render() {
    updating_ = true;
    std::vector<Engine> choices = snapshot_.engines;
    if (!snapshot_.keyword.empty() &&
        !std::ranges::any_of(choices, [&](const Engine& row) {
          return row.keyword == snapshot_.keyword;
        })) {
      choices.insert(choices.begin(),
                     {snapshot_.keyword, snapshot_.name, false});
    }
    if (displayed_ != choices) {
      displayed_ = std::move(choices);
      engine_.Items().Clear();
      for (const auto& row : displayed_) {
        ComboBoxItem item;
        item.Content(box_value(hstring(row.name)));
        item.IsEnabled(row.selectable);
        engine_.Items().Append(item);
      }
    }
    int selected = -1;
    for (size_t i = 0; i < displayed_.size(); ++i) {
      if (displayed_[i].keyword == snapshot_.keyword)
        selected = static_cast<int>(i);
    }
    if (engine_.SelectedIndex() != selected)
      engine_.SelectedIndex(selected);
    if (suggestions_.IsOn() != snapshot_.suggestions)
      suggestions_.IsOn(snapshot_.suggestions);
    const bool ready =
        readable_ && snapshot_.availability == NativeSearchAvailability::kReady;
    const bool editable = ready && !snapshot_.operation_pending;
    engine_.IsEnabled(editable && snapshot_.can_set_engine &&
                      !snapshot_.engine_controlled);
    suggestions_.IsEnabled(editable && snapshot_.can_set_suggestions &&
                           !snapshot_.suggestions_controlled);
    manage_.IsEnabled(editable && snapshot_.can_open_manage);
    retry_.Visibility(readable_ && snapshot_.mirror_status ==
                                       NativeSearchMirrorStatus::kFailed
                          ? Visibility::Visible
                          : Visibility::Collapsed);
    retry_.IsEnabled(editable);
    std::wstring status = snapshot_.status;
    if (status.empty() && readable_) {
      if (snapshot_.availability == NativeSearchAvailability::kLoading)
        status = L"Loading search settings\u2026";
      else if (snapshot_.availability == NativeSearchAvailability::kUnavailable)
        status = L"Search settings are unavailable for this profile.";
      else if (snapshot_.engine_controlled || snapshot_.suggestions_controlled)
        status = L"Some search settings are managed by your organization.";
      else if (snapshot_.operation_pending)
        status = L"Updating search settings\u2026";
    }
    if (status.empty() && readable_ &&
        snapshot_.mirror_status == NativeSearchMirrorStatus::kPending) {
      status = L"Saving search settings\u2026";
    }
    if (std::wstring_view(status_.Text()) != status)
      status_.Text(hstring(status));
    status_.Visibility(status.empty() ? Visibility::Collapsed
                                      : Visibility::Visible);
    auto error = local_error_;
    if (error.empty() && readable_ &&
        snapshot_.mirror_status == NativeSearchMirrorStatus::kFailed) {
      error = snapshot_.mirror_error.empty()
                  ? L"Your change is active, but Aven could not save it. "
                    L"Retry to save the current settings."
                  : snapshot_.mirror_error;
    }
    if (std::wstring_view(error_.Text()) != error)
      error_.Text(hstring(error));
    error_.Visibility(error.empty() ? Visibility::Collapsed
                                    : Visibility::Visible);
    updating_ = false;
  }

  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  void* context_;
  NativeSearchSettingsCallbacks callbacks_;
  std::weak_ptr<int> owner_;
  std::function<bool(const std::string&)> can_edit_;
  std::function<void()> changed_;
  Snapshot snapshot_;
  std::vector<Engine> displayed_;
  std::wstring local_error_;
  bool readable_ = false;
  bool calling_ = false;
  bool updating_ = false;
  StackPanel root_;
  ComboBox engine_;
  ToggleSwitch suggestions_;
  Button manage_, retry_;
  TextBlock status_{nullptr}, error_{nullptr};
};

}  // namespace aven::winui

#endif
