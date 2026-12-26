#ifndef AVEN_WINDOWS_INTEGRATION_SETTINGS_H_
#define AVEN_WINDOWS_INTEGRATION_SETTINGS_H_

#include <map>
#include <optional>
#include <winrt/Microsoft.UI.Dispatching.h>

#include "IntegrationView.h"
#include "SettingsParity.h"
#include "SpaceVPNSettings.h"

namespace aven::winui::integrations {

class Panel {
 public:
  explicit Panel(Query query) : query_(std::move(query)) {
    root_.Spacing(16);
    root_.Visibility(Visibility::Collapsed);
  }
  ~Panel() {
    if (status_timer_)
      status_timer_.Stop();
  }

  void RefreshStatus() {
    if (sharing_) {
      RefreshSharing();
      return;
    }
    if (labels_.empty() || section_ != L"live")
      return;
    Object current;
    if (!ReadSettings(current, /*refresh=*/true))
      return;
    for (const auto& row : Rows(current, L"connections")) {
      const auto label = labels_.find(Text(row, L"id"));
      if (label != labels_.end()) {
        const auto text = Status(row);
        label->second.Text(text);
        Automation::AutomationProperties::SetName(label->second, text);
      }
    }
  }
  StackPanel root() const { return root_; }
  bool dialog_open() const { return vpn_ && vpn_->dialog_open(); }
  bool Dismiss() { return vpn_ && vpn_->Dismiss(); }
  bool PickerOpen() const { return picker_ && picker_.IsDropDownOpen(); }

  void ShowLiveSpace(const hstring& space, const hstring& profile) {
    live_space_ = LiveSpace{space, profile};
    section_ = L"live";
    space_ = space;
    root_.Visibility(Visibility::Visible);
    Reload();
  }

  void Show(SettingsSection section) {
    if (live_space_) {
      live_space_.reset();
      space_.clear();
    }
    const auto next = section == SettingsSection::kPrivacy       ? L"vpn"
                      : section == SettingsSection::kLiveFolders ? L"live"
                      : section == SettingsSection::kEssentials  ? L"essential"
                                                                 : L"";
    section_ = next;
    if (section_.empty()) {
      Reset();
      root_.Visibility(Visibility::Collapsed);
      return;
    }
    root_.Visibility(Visibility::Visible);
    Reload();
  }

 private:
  void Reset() {
    generation_.reset();
    querying_ = false;
    picker_ = nullptr;
    sharing_ = nullptr;
    sharing_help_ = nullptr;
    sharing_source_.clear();
    essential_rows_ = nullptr;
    updating_sharing_ = false;
    if (status_timer_) {
      status_timer_.Stop();
      status_timer_ = nullptr;
    }
    vpn_.reset();
    labels_.clear();
    generation_ = std::make_shared<int>(0);
    root_.Children().Clear();
    message_ = SettingsText(L"", 13, false, true);
    message_.Visibility(Visibility::Collapsed);
    Automation::AutomationProperties::SetLiveSetting(
        message_, Automation::Peers::AutomationLiveSetting::Polite);
  }

  void Error(const hstring& text) {
    message_.Text(text);
    message_.Visibility(Visibility::Visible);
  }

  void Section(const hstring& title, const hstring& detail = {}) {
    StackPanel labels;
    labels.Spacing(4);
    labels.Children().Append(SettingsText(title.c_str(), 14, true));
    if (!detail.empty())
      labels.Children().Append(SettingsText(detail.c_str(), 12, false, true));
    root_.Children().Append(labels);
  }
  Button ButtonFor(const hstring& title,
                   std::function<void()> run,
                   const hstring& connection = {}) {
    auto button = Click(
        title, [life = std::weak_ptr<int>(generation_), run = std::move(run)] {
          if (!life.expired())
            run();
        });
    if (!connection.empty())
      Automation::AutomationProperties::SetName(button,
                                                title + L", " + connection);
    return button;
  }

  void Unavailable(const hstring& error) {
    if (!sharing_)
      Reset();
    data_ = Object();
    root_.Children().Append(message_);
    Error(error.empty() ? hstring(L"This Space or profile is unavailable.")
                        : error);
  }

  bool Dispatch(const Object& request, Object& result) {
    if (querying_)
      return false;
    if (!query_ || (live_space_ && !live_space_->Matches(request))) {
      Unavailable({});
      return false;
    }
    // A write can synchronously rebuild Settings or close the owning dialog.
    const auto life = std::weak_ptr<int>(generation_);
    const auto query = query_;
    querying_ = true;
    result = query(request);
    if (life.expired())
      return false;
    querying_ = false;
    return true;
  }

  bool ReadSettings(Object& result, bool refresh) {
    auto request = Action(L"settings");
    Put(request, L"space", space_);
    Put(request, L"section", section_);
    if (live_space_)
      Put(request, L"profile", live_space_->profile);
    if (!Dispatch(request, result))
      return false;
    // Only the general Settings picker may recover to the selected Space.
    if (!live_space_ && !refresh && result.HasKey(L"error") &&
        !space_.empty()) {
      space_.clear();
      Put(request, L"space", L"");
      if (!Dispatch(request, result))
        return false;
    }
    if (result.HasKey(L"error") ||
        (live_space_ && live_space_->Name(result).empty())) {
      if (!refresh || live_space_)
        Unavailable(Text(result, L"error"));
      return false;
    }
    return true;
  }

  void Send(const Object& request, bool reload = true) {
    Object result;
    if (!Dispatch(request, result))
      return;
    if (auto error = Text(result, L"error");
        !error.empty() || (section_ == L"live" && !Flag(result, L"changed"))) {
      Error(error.empty() ? hstring(L"Couldn’t apply this change.") : error);
      return;
    }
    if (reload)
      Reload();
  }

  void Editor(const Form& form, const Object& action) {
    root_.Children().Append(SettingsCard(form.rows));
    root_.Children().Append(message_);
    auto buttons = Bar();
    buttons.Children().Append(ButtonFor(L"Save", [this, action, form] {
      form.Read(action);
      Send(action);
      if (action.HasKey(L"token"))
        action.Remove(L"token");
    }));
    buttons.Children().Append(ButtonFor(L"Cancel", [this] { Reload(); }));
    root_.Children().Append(buttons);
  }

  void Reload(const hstring& focus = {}) {
    Reset();
    Object result;
    if (section_ == L"essential" && !Sharing())
      return;
    if (!ReadSettings(result, /*refresh=*/false))
      return;
    data_ = result;
    if (live_space_) {
      Put(data_, L"space", live_space_->space);
      Put(data_, L"profile", live_space_->profile);
    }
    space_ = Text(data_, L"space");
    if (section_ == L"vpn") {
      vpn_ = std::make_shared<SpaceVPNSettings>(
          query_, data_,
          [this,
           life = std::weak_ptr<int>(generation_)](const hstring& target) {
            if (!life.expired())
              Reload(target);
          });
      vpn_->Show(root_, focus);
      return;
    }
    Context();
    root_.Children().Append(message_);
    if (section_ == L"live")
      Live();
    else
      Essentials();
  }

  bool Sharing() {
    constexpr auto title = L"Share Essentials across Spaces";
    sharing_ = ToggleSwitch();
    Automation::AutomationProperties::SetName(sharing_, title);
    sharing_help_ = SettingsText(L"", 12, false, true);
    sharing_help_.Margin({16, 0, 16, 12});
    StackPanel card;
    AppendSettingsRow(card, title, sharing_);
    card.Children().Append(sharing_help_);
    root_.Children().Append(SettingsCard(card));
    sharing_.Toggled([this, life = std::weak_ptr<int>(generation_)](
                         const auto& sender, auto&&) {
      if (!life.expired() && !updating_sharing_ && !querying_)
        RefreshSharing(sender.template as<ToggleSwitch>().IsOn());
    });
    if (!RefreshSharing())
      return false;
    if (space_.empty())
      space_ = sharing_source_;
    return true;
  }

  bool RefreshSharing(std::optional<bool> change = std::nullopt) {
    auto request = Action(L"sharedEssentials", sharing_source_);
    if (change)
      request.SetNamedValue(L"enabled", Value::CreateBooleanValue(*change));
    Object state;
    if (!Dispatch(request, state))
      return false;
    const bool enabled = Flag(state, L"enabled");
    const bool refresh = change || sharing_.IsOn() != enabled;
    sharing_source_ = Text(state, L"source");
    const bool available =
        Flag(state, L"available") && !sharing_source_.empty();
    auto hint = Text(state, L"reason");
    if (!available && hint.empty())
      hint =
          L"Reopen Settings from a regular browser window to change sharing.";
    if (available) {
      if (enabled) {
        hint =
            L"Each Space uses its own profile. Turning this off restores "
            L"local grids and keeps new items in Pins.";
      } else {
        hint = L"Use the grid from “" + Text(state, L"name") +
               L"” in all regular Spaces, each with its own profile. "
               L"Other grids move to Pins until you turn sharing off.";
      }
    }
    updating_sharing_ = true;
    sharing_.IsOn(enabled);
    sharing_.IsEnabled(available);
    sharing_help_.Text(hint);
    Automation::AutomationProperties::SetHelpText(sharing_, hint);
    updating_sharing_ = false;
    if (change) {
      const auto error = Text(state, L"error");
      if (!error.empty())
        Error(error);
      else
        message_.Visibility(Visibility::Collapsed);
    }
    // Keep the switch, picker, draft preview preferences and focus intact.
    if (refresh && essential_rows_) {
      Object current;
      if (!ReadSettings(current, /*refresh=*/true))
        return false;
      if (Text(current, L"profile") != Text(data_, L"profile")) {
        Reload();
        return false;
      }
      data_ = current;
      EssentialRows();
    }
    return true;
  }

  void Context() {
    Section(L"Space", section_ == L"live"
                          ? L"Connections and refresh preferences are shared "
                            L"by Spaces using the same profile."
                          : L"Preview preferences belong to this Space. "
                            L"Previews use its current signed-in profile.");
    Form context;
    if (live_space_) {
      AppendSettingsRow(context.rows, L"Space",
                        SettingsText(live_space_->Name(data_).c_str()));
    } else {
      const auto scope = Rows(data_, L"spaces");
      auto picker = context.Select(L"Space", L"space", scope, space_);
      picker.SelectionChanged([this, life = std::weak_ptr<int>(generation_),
                               scope](const auto& sender, auto&&) {
        if (life.expired())
          return;
        const auto index =
            static_cast<size_t>(sender.template as<ComboBox>().SelectedIndex());
        if (index < scope.size()) {
          space_ = Text(scope[index], L"id");
          Reload();
        }
      });
    }
    AppendSettingsRow(
        context.rows, L"Browsing profile",
        SettingsText(Text(data_, L"name").c_str(), 14, false, true));
    root_.Children().Append(SettingsCard(context.rows));
  }

  void Preferences(bool live) {
    Section(live ? L"Profile updates" : L"Previews");
    Form form;
    if (live)
      form.Toggle(L"Add folders for signed-in services I use", L"discover",
                  Flag(data_, L"discover"));
    else
      form.Toggle(L"Show previews when hovering Essentials", L"enabled",
                  Flag(data_, L"enabled"));
    form.Toggle(
        live ? L"Refresh automatically" : L"Automatically update previews",
        L"automatic", Flag(data_, L"automatic"));
    if (!live)
      form.Toggle(L"Show a badge for available items", L"badges",
                  Flag(data_, L"badges"));
    picker_ = form.Interval(data_);
    root_.Children().Append(SettingsCard(form.rows));
    root_.Children().Append(ButtonFor(L"Save preferences", [this, form, live] {
      auto request = Scoped(
          data_, live ? L"liveSettings" : L"essentialSettings", Object());
      form.Read(request);
      Send(request);
    }));
  }

  static hstring Status(const Object& entry) {
    if (Flag(entry, L"paused"))
      return L"Paused";
    if (!Flag(entry, L"attached"))
      return L"Available to add";
    const auto text = Text(entry, L"status");
    return text.empty() ? hstring(L"Added to this Space") : text;
  }

  static hstring ConnectionLabel(const Object& entry) {
    const auto label = Text(entry, L"label");
    return label.empty() ? Text(entry, L"service") : label;
  }

  void Live() {
    Preferences(true);
    Section(L"Connections");
    const auto entries = Rows(data_, L"connections");
    for (const auto& item : Rows(data_, L"services")) {
      const auto service = Text(item, L"id");
      StackPanel rows;
      bool available = false;
      for (const auto& entry : entries) {
        if (Text(entry, L"service") != service)
          continue;
        available = true;
        const auto label = ConnectionLabel(entry);
        const auto connection = label == service ? hstring() : label;
        auto bar = Bar();
        const bool paused = Flag(entry, L"paused");
        const bool attached = Flag(entry, L"attached");
        if (!attached || !paused)
          bar.Children().Append(ButtonFor(
              attached ? L"Refresh" : L"Add to Space",
              [this, entry, attached] {
                Send(Scoped(data_, attached ? L"refresh" : L"addExisting",
                            entry));
              },
              connection));
        bar.Children().Append(ButtonFor(
            L"Manage", [this, entry] { EditLive(entry); }, connection));
        AppendSettingsRow(rows, label.c_str(), bar);
        auto detail = SettingsText(Status(entry).c_str(), 12, false, true);
        detail.Margin({16, 0, 16, 10});
        rows.Children().Append(detail);
        if (!paused && attached)
          labels_.emplace(Text(entry, L"id"), detail);
      }
      if (!available) {
        auto add = Action(L"liveSave");
        Put(add, L"service", service);
        AppendSettingsRow(
            rows, service.c_str(),
            ButtonFor(L"Connect", [this, add] { EditLive(add); }));
      }
      root_.Children().Append(SettingsCard(rows));
    }
    if (!labels_.empty()) {
      status_timer_ = root_.DispatcherQueue().CreateTimer();
      status_timer_.IsRepeating(true);
      status_timer_.Interval(std::chrono::seconds(1));
      status_timer_.Tick(
          [this, life = std::weak_ptr<int>(generation_)](auto&&, auto&&) {
            if (!life.expired())
              RefreshStatus();
          });
      status_timer_.Start();
    }
  }

  void EditLive(const Object& item) {
    Reset();
    if (live_space_)
      Context();
    const auto service = Text(item, L"service");
    const bool add = Text(item, L"id").empty();
    Section(ConnectionLabel(item),
            service == L"Feeds"
                ? L"Enter one RSS or Atom address per line."
                : L"Use this profile’s website session, or turn it "
                  L"off to use a personal access token. Tokens stay "
                  L"in Windows Credential Manager.");
    if (!add) {
      auto bar = Bar();
      bar.Children().Append(
          ButtonFor(Flag(item, L"paused") ? L"Resume" : L"Pause",
                    [this, item] { Send(Scoped(data_, L"pause", item)); }));
      bar.Children().Append(ButtonFor(L"Disconnect", [this, item] {
        Send(Scoped(data_, L"disconnect", item));
      }));
      if (Number(item, L"dismissed") > 0)
        bar.Children().Append(ButtonFor(L"Restore dismissed", [this, item] {
          Send(Scoped(data_, L"restore", item));
        }));
      root_.Children().Append(bar);
    }
    Form form;
    if (service == L"Feeds") {
      form.Input(L"Feed URLs", L"feeds", Text(item, L"feeds"), true);
    } else {
      const auto session = form.Toggle(L"Use website session", L"session",
                                       add || Flag(item, L"session"));
      auto address = Text(item, L"url");
      if (add && service == L"GitHub")
        address = L"https://github.com";
      if (add && service == L"GitLab")
        address = L"https://gitlab.com";
      const auto box = form.Input(L"Account or server URL", L"url", address);
      const bool hosted = service == L"GitHub" || service == L"Linear";
      auto auth = Form();
      if (service == L"Jira")
        auth.Input(L"Email for API token", L"user", L"");
      auth.Secret();
      const auto show = [panel = auth.rows, box, hosted,
                         service](bool website) {
        panel.Visibility(website ? Visibility::Collapsed : Visibility::Visible);
        if (hosted) {
          box.IsEnabled(website);
          if (!website)
            box.Text(L"");
          else if (box.Text().empty() && service == L"GitHub")
            box.Text(L"https://github.com");
        }
      };
      show(session.IsOn());
      session.Toggled([show](const auto& sender, auto&&) {
        show(sender.template as<ToggleSwitch>().IsOn());
      });
      form.rows.Children().Append(auth.rows);
      form.values.push_back([auth, session](const Object& action) {
        if (!session.IsOn())
          auth.Read(action);
      });
      form.Toggle(L"Assigned to me", L"assigned",
                  add || Flag(item, L"assigned"));
      form.Toggle(L"Created by me", L"authored",
                  add || Flag(item, L"authored"));
      if (service == L"GitHub" || service == L"GitLab") {
        form.Toggle(L"Mentions", L"mentions", add || Flag(item, L"mentions"));
        form.Toggle(L"Review requests", L"reviews",
                    add || Flag(item, L"reviews"));
        form.Toggle(L"Issues", L"issues", add || Flag(item, L"issues"));
        form.Toggle(L"Pull or merge requests", L"pulls",
                    add || Flag(item, L"pulls"));
      }
      if (service == L"GitHub")
        picker_ = form.Select(
            L"Activity period", L"period", Rows(data_, L"periods"),
            add ? Text(data_, L"defaultPeriod") : Text(item, L"period"));
    }
    Editor(form, Scoped(data_, L"liveSave", item));
  }

  void EssentialRows() {
    essential_rows_.Children().Clear();
    const auto tabs = Rows(data_, L"tabs");
    essential_rows_.Visibility(tabs.empty() ? Visibility::Collapsed
                                            : Visibility::Visible);
    if (tabs.empty())
      return;
    essential_rows_.Children().Append(
        SettingsText(L"Your Essentials", 14, true));
    StackPanel rows;
    for (const auto& tab : tabs)
      AppendSettingsRow(
          rows, Text(tab, L"name").c_str(),
          ButtonFor(L"Customize Preview", [this, tab] { EditEssential(tab); }));
    essential_rows_.Children().Append(SettingsCard(rows));
  }

  void Essentials() {
    Preferences(false);
    auto services = Rows(data_, L"services");
    essential_rows_ = StackPanel();
    essential_rows_.Spacing(16);
    root_.Children().Append(essential_rows_);
    EssentialRows();
    Section(L"Services");
    Form form;
    for (const auto& service : services) {
      auto toggle = form.Toggle(Text(service, L"name").c_str(), L"enabled",
                                Flag(service, L"enabled"));
      toggle.Toggled([this, life = std::weak_ptr<int>(generation_), service](
                         const auto& sender, auto&&) {
        if (life.expired())
          return;
        auto request = Scoped(data_, L"service", Object());
        Put(request, L"service", Text(service, L"id"));
        request.SetNamedValue(L"enabled",
                              Value::CreateBooleanValue(
                                  sender.template as<ToggleSwitch>().IsOn()));
        Send(request, false);
      });
    }
    root_.Children().Append(SettingsCard(form.rows));
  }

  void EditEssential(const Object& tab) {
    Reset();
    Section(L"Customize Preview", Text(tab, L"name"));
    Form form;
    auto services = Rows(data_, L"services");
    Items filters;
    for (const auto& service : services)
      if (Text(service, L"id") == Text(tab, L"detected"))
        filters = Rows(service, L"filters");
    if (filters.empty())
      filters.push_back(Choice(L"automatic", L"Default"));
    services.insert(services.begin(), Choice(L"", L"Detect automatically"));
    form.Select(L"Service", L"service", services, Text(tab, L"service"));
    form.Customize(tab, filters);
    Editor(form, Scoped(data_, L"customize", tab));
  }

  std::map<hstring, TextBlock> labels_;
  Microsoft::UI::Dispatching::DispatcherQueueTimer status_timer_{nullptr};
  Query query_;
  std::shared_ptr<SpaceVPNSettings> vpn_;
  StackPanel root_;
  TextBlock message_{nullptr};
  std::shared_ptr<int> generation_;
  std::optional<LiveSpace> live_space_;
  ComboBox picker_{nullptr};
  ToggleSwitch sharing_{nullptr};
  TextBlock sharing_help_{nullptr};
  StackPanel essential_rows_{nullptr};
  hstring sharing_source_;
  bool updating_sharing_ = false;
  bool querying_ = false;
  Object data_;
  hstring section_;
  hstring space_;
};
}  // namespace aven::winui::integrations
#endif
