#ifndef AVEN_WINDOWS_WINUI_SETTINGS_WINDOW_H_
#define AVEN_WINDOWS_WINUI_SETTINGS_WINDOW_H_

#include <algorithm>
#include <functional>
#include <map>
#include <set>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include <microsoft.ui.xaml.window.h>
#include <winrt/Microsoft.UI.Windowing.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Windows.System.h>

#include "../chromium/ui_bridge.h"
#include "SidebarStyle.h"

namespace aven::winui {

class SettingsWindow {
 public:
  bool open() const { return window_ != nullptr; }

  void BindWebsiteProfiles(WebsiteProfileSettingsCallbacks callbacks) {
    website_profiles_ = callbacks;
  }

  bool Open(HWND owner,
            SettingsValues values,
            void* context,
            bool (*apply)(void*, Setting, bool),
            std::function<void()> closed) {
    if (window_) {
      Update(values);
      window_.Activate();
      return true;
    }
    try {
      window_ = Window();
      window_.Title(L"Aven Settings");
      HWND handle = nullptr;
      check_hresult(window_.as<::IWindowNative>()->get_WindowHandle(&handle));
      SetWindowLongPtrW(handle, GWLP_HWNDPARENT,
                        reinterpret_cast<LONG_PTR>(owner));
      if (GetWindow(handle, GW_OWNER) != owner) {
        Close();
        return false;
      }
      auto app_window = window_.AppWindow();
      app_window.IsShownInSwitchers(false);
      if (auto presenter =
              app_window.Presenter()
                  .try_as<Microsoft::UI::Windowing::OverlappedPresenter>()) {
        presenter.IsMaximizable(false);
        presenter.IsMinimizable(false);
      }
      context_ = context;
      apply_ = apply;
      Build();
      Update(values);
      window_.Content(root_);
      closed_token_ = window_.Closed(
          [this, owner, closed = std::move(closed), handle](auto&&, auto&&) {
            const HWND foreground = GetForegroundWindow();
            const bool restore_focus =
                foreground == owner || foreground == handle ||
                (foreground && GetAncestor(foreground, GA_ROOTOWNER) == owner);
            CloseWebsiteProfiles();
            closed_token_ = {};
            window_ = nullptr;
            Reset();
            if (restore_focus)
              closed();
          });
      RECT work{};
      MONITORINFO monitor{sizeof(monitor)};
      if (GetMonitorInfoW(MonitorFromWindow(owner, MONITOR_DEFAULTTONEAREST),
                          &monitor)) {
        work = monitor.rcWork;
      } else {
        GetWindowRect(owner, &work);
      }
      const UINT dpi = std::max(96u, GetDpiForWindow(owner));
      const int width = std::min(MulDiv(880, dpi, 96),
                                 static_cast<int>(work.right - work.left));
      const int height = std::min(MulDiv(670, dpi, 96),
                                  static_cast<int>(work.bottom - work.top));
      app_window.MoveAndResize(
          {work.left + (work.right - work.left - width) / 2,
           work.top + (work.bottom - work.top - height) / 2, width, height});
      window_.Activate();
      return true;
    } catch (const hresult_error&) {
      Close();
      return false;
    }
  }

  void Update(SettingsValues values) {
    values_ = values;
    if (!window_ || !dock_)
      return;
    updating_ = true;
    dock_.SelectedIndex(values.sidebar_right ? 1 : 0);
    full_url_.IsOn(values.show_full_url);
    quick_view_.IsOn(values.quick_view_shift_click);
    updating_ = false;
  }

  void Close() {
    if (!window_)
      return;
    CloseWebsiteProfiles();
    RevokeClosed();
    const auto window = std::exchange(window_, Window{nullptr});
    window.Close();
    Reset();
  }

 private:
  static TextBlock Label(const wchar_t* text, double size, bool heading) {
    TextBlock label;
    label.Text(text);
    label.FontSize(size);
    label.TextWrapping(TextWrapping::Wrap);
    if (heading) {
      label.FontWeight(Windows::UI::Text::FontWeight{600});
      Automation::AutomationProperties::SetHeadingLevel(
          label, Automation::Peers::AutomationHeadingLevel::Level2);
    }
    return label;
  }

  struct ProfileOption {
    std::string id;
    hstring name;
    bool operator==(const ProfileOption&) const = default;
  };

  struct ProfileSnapshot {
    std::vector<ProfileOption> profiles;
    std::vector<std::pair<std::wstring, std::string>> rules;
    std::string active_profile;
  };

  struct RuleRow {
    Grid root;
    ComboBox profile;
    Button remove;
    std::string profile_id;
  };

  ProfileSnapshot ReadWebsiteProfiles() const {
    ProfileSnapshot snapshot;
    website_profiles_.read(
        website_profiles_.context, &snapshot,
        [](void* sink, const WebsiteProfileOption* profiles,
           size_t profile_count, const WebsiteProfileRuleDisplay* rules,
           size_t rule_count, const char* active) {
          auto& data = *static_cast<ProfileSnapshot*>(sink);
          for (size_t index = 0; index < profile_count; ++index)
            data.profiles.push_back({profiles[index].id, profiles[index].name});
          for (size_t index = 0; index < rule_count; ++index)
            data.rules.emplace_back(rules[index].host, rules[index].profile_id);
          if (active)
            data.active_profile = active;
        });
    return snapshot;
  }

  const char* SelectedProfile(const ComboBox& picker) const {
    const int index = picker.SelectedIndex();
    return index >= 0 && static_cast<size_t>(index) < profiles_.size()
               ? profiles_[index].id.c_str()
               : nullptr;
  }

  int ProfileIndex(std::string_view id) const {
    const auto found = std::ranges::find(profiles_, id, &ProfileOption::id);
    return found == profiles_.end()
               ? -1
               : static_cast<int>(found - profiles_.begin());
  }

  void SetProfileOptions(const ComboBox& picker) const {
    picker.Items().Clear();
    for (const auto& option : profiles_)
      picker.Items().Append(box_value(option.name));
  }

  ComboBox MakeProfilePicker(const hstring& name) const {
    ComboBox picker;
    picker.Width(160);
    Name(picker, name);
    SetProfileOptions(picker);
    return picker;
  }

  void ShowWebsiteProfileError(const hstring& message) {
    if (!website_error_ || website_error_.Text() == message)
      return;
    website_error_.Text(message);
    website_error_.Visibility(message.empty() ? Visibility::Collapsed
                                              : Visibility::Visible);
  }

  void ValidateWebsiteProfile() {
    if (updating_rules_ || !website_add_)
      return;
    const auto host = website_host_.Text();
    const auto id = SelectedProfile(website_profile_);
    const bool valid =
        id && !host.empty() &&
        std::wstring_view(host).find(L'\0') == std::wstring_view::npos &&
        website_profiles_.can_assign(website_profiles_.context, host.c_str(),
                                     id);
    website_add_.IsEnabled(valid && !composing_host_);
    ShowWebsiteProfileError(!composing_host_ && !host.empty() && !valid
                                ? hstring(L"Enter a valid website host.")
                                : hstring());
  }

  bool SaveWebsiteProfile(const wchar_t* host, const char* id) {
    hstring message;
    const bool saved =
        website_profiles_.set(website_profiles_.context, host, id, &message,
                              [](void* sink, const wchar_t* error) {
                                *static_cast<hstring*>(sink) = error;
                              });
    if (!saved && message.empty())
      message = L"Could not save this website profile.";
    ShowWebsiteProfileError(message);
    return saved;
  }

  void AddWebsiteProfile() {
    if (!website_dialog_ || composing_host_ || !website_add_ ||
        !website_add_.IsEnabled())
      return;
    const auto host = website_host_.Text();
    const auto id = SelectedProfile(website_profile_);
    if (id && SaveWebsiteProfile(host.c_str(), id)) {
      website_host_.Text(L"");
      RefreshWebsiteRules(ReadWebsiteProfiles());
    }
    website_host_.Focus(FocusState::Programmatic);
  }

  RuleRow MakeWebsiteRule(const std::wstring& host) {
    RuleRow row;
    row.root.Margin({10, 3, 10, 3});
    row.root.ColumnSpacing(10);
    row.root.ColumnDefinitions().Append(ColumnDefinition());
    for (int index = 0; index < 2; ++index) {
      ColumnDefinition column;
      column.Width({0, GridUnitType::Auto});
      row.root.ColumnDefinitions().Append(column);
    }
    auto label = Label(host.c_str(), 14, false);
    label.TextWrapping(TextWrapping::NoWrap);
    label.TextTrimming(TextTrimming::CharacterEllipsis);
    label.VerticalAlignment(VerticalAlignment::Center);
    Name(label, hstring(host));
    ToolTipService::SetToolTip(label, box_value(hstring(host)));
    row.root.Children().Append(label);
    row.profile = MakeProfilePicker(hstring(L"Profile for " + host));
    Grid::SetColumn(row.profile, 1);
    row.root.Children().Append(row.profile);
    row.profile.SelectionChanged([this, host](const auto& sender, auto&&) {
      if (!website_dialog_ || updating_rules_)
        return;
      const auto current = website_rows_.find(host);
      const auto picker = sender.template as<ComboBox>();
      if (current == website_rows_.end() || current->second.profile != picker)
        return;
      const char* id = SelectedProfile(picker);
      if (!id || current->second.profile_id == id)
        return;
      if (SaveWebsiteProfile(host.c_str(), id)) {
        RefreshWebsiteRules(ReadWebsiteProfiles());
      } else {
        updating_rules_ = true;
        picker.SelectedIndex(ProfileIndex(current->second.profile_id));
        updating_rules_ = false;
      }
    });
    const hstring remove_name(L"Remove rule for " + host);
    Name(row.remove, remove_name);
    row.remove.Content(Glyph(L"\uE738", 12));
    ToolTipService::SetToolTip(row.remove, box_value(remove_name));
    Grid::SetColumn(row.remove, 2);
    row.root.Children().Append(row.remove);
    row.remove.Click([this, host](const auto& sender, auto&&) {
      const auto current = website_rows_.find(host);
      if (!website_dialog_ || current == website_rows_.end() ||
          current->second.remove != sender.template as<Button>() ||
          !SaveWebsiteProfile(host.c_str(), nullptr))
        return;
      RefreshWebsiteRules(ReadWebsiteProfiles());
      const auto next = website_rows_.lower_bound(host);
      if (next != website_rows_.end()) {
        next->second.remove.Focus(FocusState::Programmatic);
      } else if (!website_rows_.empty()) {
        website_rows_.rbegin()->second.remove.Focus(FocusState::Programmatic);
      } else {
        website_host_.Focus(FocusState::Programmatic);
      }
    });
    return row;
  }

  void RefreshWebsiteRules(const ProfileSnapshot& snapshot) {
    const auto selection = SelectedProfile(website_profile_);
    const std::string selected =
        selection ? selection : snapshot.active_profile;
    updating_rules_ = true;
    const bool profiles_changed = profiles_ != snapshot.profiles;
    if (profiles_changed) {
      profiles_ = snapshot.profiles;
      SetProfileOptions(website_profile_);
    }
    const auto index_of_selected = ProfileIndex(selected);
    website_profile_.SelectedIndex(index_of_selected >= 0
                                       ? index_of_selected
                                       : ProfileIndex(snapshot.active_profile));
    auto children = website_rule_list_.Children();
    std::set<std::wstring_view> present;
    for (const auto& rule : snapshot.rules)
      present.insert(rule.first);
    for (auto it = website_rows_.begin(); it != website_rows_.end();) {
      if (present.contains(it->first)) {
        ++it;
      } else {
        uint32_t position = 0;
        if (children.IndexOf(it->second.root, position))
          children.RemoveAt(position);
        it = website_rows_.erase(it);
      }
    }
    uint32_t index = 0;
    for (const auto& [host, profile] : snapshot.rules) {
      auto found = website_rows_.find(host);
      if (found == website_rows_.end()) {
        found = website_rows_.emplace(host, MakeWebsiteRule(host)).first;
        children.InsertAt(index, found->second.root);
      } else if (profiles_changed) {
        SetProfileOptions(found->second.profile);
      }
      found->second.profile_id = profile;
      found->second.profile.SelectedIndex(ProfileIndex(profile));
      ++index;
    }
    website_empty_.Visibility(snapshot.rules.empty() ? Visibility::Visible
                                                     : Visibility::Collapsed);
    updating_rules_ = false;
    ValidateWebsiteProfile();
  }

  void OpenWebsiteProfiles() {
    if (!root_ || !root_.XamlRoot() || website_dialog_ ||
        !website_profiles_.read || !website_profiles_.can_assign ||
        !website_profiles_.set)
      return;
    ContentDialog dialog;
    dialog.XamlRoot(root_.XamlRoot());
    dialog.Title(box_value(L"Website Profiles"));
    dialog.CloseButtonText(L"Done");
    StackPanel content;
    content.Spacing(12);
    content.MaxWidth(520);
    content.Children().Append(
        Label(L"Open a website with a specific profile in any Space. Rules "
              L"match the exact host.",
              14, false));
    Grid entry;
    entry.ColumnSpacing(10);
    entry.ColumnDefinitions().Append(ColumnDefinition());
    for (int index = 0; index < 2; ++index) {
      ColumnDefinition column;
      column.Width({0, GridUnitType::Auto});
      entry.ColumnDefinitions().Append(column);
    }
    website_host_ = TextBox();
    website_host_.PlaceholderText(L"example.com");
    Name(website_host_, L"Website host");
    website_profile_ = MakeProfilePicker(L"Profile");
    Grid::SetColumn(website_profile_, 1);
    website_add_ = Button();
    website_add_.Content(box_value(L"Add"));
    Grid::SetColumn(website_add_, 2);
    entry.Children().Append(website_host_);
    entry.Children().Append(website_profile_);
    entry.Children().Append(website_add_);
    content.Children().Append(entry);

    website_error_ = Label(L"", 13, false);
    website_error_.Visibility(Visibility::Collapsed);
    Automation::AutomationProperties::SetLiveSetting(
        website_error_, Automation::Peers::AutomationLiveSetting::Polite);
    content.Children().Append(website_error_);
    website_empty_ = Label(L"No website profiles assigned", 14, false);
    website_empty_.HorizontalAlignment(HorizontalAlignment::Center);
    website_empty_.Margin({0, 24, 0, 24});
    StackPanel list;
    list.Children().Append(website_empty_);
    website_rule_list_ = StackPanel();
    list.Children().Append(website_rule_list_);
    ScrollViewer scroll;
    scroll.MaxHeight(240);
    scroll.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    scroll.Content(list);
    content.Children().Append(scroll);
    dialog.Content(content);

    website_host_.TextChanged([this](const auto& sender, auto&&) {
      if (website_host_ == sender.template as<TextBox>())
        ValidateWebsiteProfile();
    });
    website_host_.TextCompositionStarted([this](const auto& sender, auto&&) {
      if (website_host_ != sender.template as<TextBox>())
        return;
      composing_host_ = true;
      ValidateWebsiteProfile();
    });
    website_host_.TextCompositionEnded([this](const auto& sender, auto&&) {
      if (website_host_ != sender.template as<TextBox>())
        return;
      composing_host_ = false;
      ValidateWebsiteProfile();
    });
    website_host_.PreviewKeyDown(
        [this](const auto& sender, const Input::KeyRoutedEventArgs& event) {
          if (website_host_ == sender.template as<TextBox>() &&
              event.Key() == Windows::System::VirtualKey::Enter &&
              !composing_host_) {
            event.Handled(true);
            AddWebsiteProfile();
          }
        });
    website_profile_.SelectionChanged([this](const auto& sender, auto&&) {
      if (website_profile_ == sender.template as<ComboBox>())
        ValidateWebsiteProfile();
    });
    website_add_.Click([this](const auto& sender, auto&&) {
      if (website_add_ == sender.template as<Button>())
        AddWebsiteProfile();
    });
    dialog.Opened([weak = make_weak(website_host_)](auto&&, auto&&) {
      if (const auto host = weak.get())
        host.Focus(FocusState::Programmatic);
    });
    RefreshWebsiteRules(ReadWebsiteProfiles());
    website_closed_ = dialog.Closed([this](const auto& sender, auto&&) {
      sender.template as<ContentDialog>().Closed(website_closed_);
      website_dialog_ = nullptr;
      website_closed_ = {};
      ResetWebsiteProfiles();
      if (website_launcher_) {
        website_launcher_.IsEnabled(true);
        website_launcher_.Focus(FocusState::Programmatic);
      }
    });
    website_dialog_ = dialog;
    website_launcher_.IsEnabled(false);
    try {
      dialog.ShowAsync();
    } catch (const hresult_error&) {
      dialog.Closed(website_closed_);
      website_dialog_ = nullptr;
      website_closed_ = {};
      ResetWebsiteProfiles();
      website_launcher_.IsEnabled(true);
      error_.Text(L"Could not open Website Profiles.");
      error_.Visibility(Visibility::Visible);
    }
  }

  void CloseWebsiteProfiles() {
    if (auto dialog = std::exchange(website_dialog_, ContentDialog{nullptr})) {
      dialog.Closed(website_closed_);
      website_closed_ = {};
      ResetWebsiteProfiles();
      dialog.Hide();
    }
  }

  void ResetWebsiteProfiles() {
    website_rows_.clear();
    profiles_.clear();
    website_host_ = nullptr;
    website_profile_ = nullptr;
    website_add_ = nullptr;
    website_empty_ = nullptr;
    website_error_ = nullptr;
    website_rule_list_ = nullptr;
    composing_host_ = false;
    updating_rules_ = false;
  }

  void Build() {
    root_ = Grid();
    ColumnDefinition sidebar;
    sidebar.Width({208, GridUnitType::Pixel});
    root_.ColumnDefinitions().Append(sidebar);
    root_.ColumnDefinitions().Append(ColumnDefinition());

    StackPanel sidebar_content;
    sidebar_content.Margin({16, 18, 16, 12});
    sidebar_content.Spacing(12);
    sidebar_content.Children().Append(Label(L"Aven Settings", 18, true));
    ListBox sections;
    sections.BorderThickness({0, 0, 0, 0});
    sections.Padding({0, 0, 0, 0});
    Name(sections, L"Settings sections");
    ListBoxItem general;
    general.Content(box_value(L"General"));
    sections.Items().Append(general);
    ListBoxItem browsing;
    browsing.Content(Label(L"Browsing", 12, true));
    browsing.IsEnabled(false);
    sections.Items().Append(browsing);
    ListBoxItem links;
    links.Content(box_value(L"Links"));
    sections.Items().Append(links);
    sidebar_content.Children().Append(sections);
    root_.Children().Append(sidebar_content);

    ScrollViewer scroll;
    scroll.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    Grid::SetColumn(scroll, 1);
    StackPanel pane;
    pane.Margin({24, 20, 24, 20});
    pane.Spacing(16);
    scroll.Content(pane);
    root_.Children().Append(scroll);

    StackPanel general_controls;
    general_controls.Spacing(13);
    general_controls.Children().Append(Label(L"General", 24, true));
    general_controls.Children().Append(
        Label(L"Sidebar and address bar", 15, true));
    dock_ = RadioButtons();
    dock_.Header(box_value(L"Sidebar position"));
    Name(dock_, L"Sidebar position");
    dock_.MaxColumns(2);
    dock_.Items().Append(box_value(L"Left"));
    dock_.Items().Append(box_value(L"Right"));
    dock_.SelectionChanged([this](auto&&, auto&&) {
      if (dock_.SelectedIndex() >= 0)
        Apply(Setting::kSidebarRight, dock_.SelectedIndex() == 1);
    });
    general_controls.Children().Append(dock_);
    full_url_ = ToggleSwitch();
    full_url_.Header(box_value(L"Show full URL in the address bar"));
    Name(full_url_, L"Show full URL in the address bar");
    full_url_.Toggled([this](auto&&, auto&&) {
      Apply(Setting::kShowFullURL, full_url_.IsOn());
    });
    general_controls.Children().Append(full_url_);
    pane.Children().Append(general_controls);

    StackPanel link_controls;
    link_controls.Spacing(13);
    link_controls.Children().Append(Label(L"Links", 24, true));
    link_controls.Children().Append(Label(L"Quick View", 15, true));
    quick_view_ = ToggleSwitch();
    quick_view_.Header(box_value(L"Shift-click opens Quick View"));
    Name(quick_view_, L"Shift-click opens Quick View");
    quick_view_.Toggled([this](auto&&, auto&&) {
      Apply(Setting::kQuickViewShiftClick, quick_view_.IsOn());
    });
    link_controls.Children().Append(quick_view_);
    if (website_profiles_.read && website_profiles_.can_assign &&
        website_profiles_.set) {
      website_launcher_ = Button();
      website_launcher_.Content(box_value(L"Website Profiles\u2026"));
      website_launcher_.Click(
          [this](auto&&, auto&&) { OpenWebsiteProfiles(); });
      link_controls.Children().Append(website_launcher_);
    }
    pane.Children().Append(link_controls);

    error_ = Label(L"", 13, false);
    Automation::AutomationProperties::SetLiveSetting(
        error_, Automation::Peers::AutomationLiveSetting::Polite);
    error_.Visibility(Visibility::Collapsed);
    pane.Children().Append(error_);
    sections.SelectionChanged(
        [general_controls, link_controls, scroll](const auto& sender, auto&&) {
          const bool links = sender.template as<ListBox>().SelectedIndex() == 2;
          general_controls.Visibility(links ? Visibility::Collapsed
                                            : Visibility::Visible);
          link_controls.Visibility(links ? Visibility::Visible
                                         : Visibility::Collapsed);
          scroll.ChangeView(nullptr, 0.0, nullptr, true);
        });
    sections.SelectedIndex(0);

    Button close;
    close.Content(box_value(L"Close Settings"));
    close.HorizontalAlignment(HorizontalAlignment::Left);
    close.Click([weak = make_weak(window_)](auto&&, auto&&) {
      if (const auto window = weak.get())
        window.Close();
    });
    pane.Children().Append(close);
    Shortcut(Windows::System::VirtualKey::Escape,
             Windows::System::VirtualKeyModifiers::None);
    Shortcut(Windows::System::VirtualKey::W,
             Windows::System::VirtualKeyModifiers::Control);
    sections.Loaded([weak = make_weak(general)](auto&&, auto&&) {
      if (const auto first = weak.get())
        first.Focus(FocusState::Programmatic);
    });
  }

  void Apply(Setting setting, bool value) {
    if (updating_ || !apply_)
      return;
    const bool saved = apply_(context_, setting, value);
    if (!saved)
      Update(values_);
    error_.Text(saved ? L"" : L"Could not save this setting.");
    error_.Visibility(saved ? Visibility::Collapsed : Visibility::Visible);
  }

  void Shortcut(Windows::System::VirtualKey key,
                Windows::System::VirtualKeyModifiers modifiers) {
    Microsoft::UI::Xaml::Input::KeyboardAccelerator shortcut;
    shortcut.Key(key);
    shortcut.Modifiers(modifiers);
    shortcut.Invoked(
        [this, weak = make_weak(window_)](auto&&, const auto& args) {
          args.Handled(true);
          if (website_dialog_) {
            website_dialog_.Hide();
            return;
          }
          if (const auto window = weak.get())
            window.Close();
        });
    root_.KeyboardAccelerators().Append(shortcut);
  }

  void RevokeClosed() {
    if (closed_token_) {
      window_.Closed(closed_token_);
      closed_token_ = {};
    }
  }

  void Reset() {
    context_ = nullptr;
    apply_ = nullptr;
    root_ = nullptr;
    dock_ = nullptr;
    full_url_ = nullptr;
    quick_view_ = nullptr;
    website_launcher_ = nullptr;
    error_ = nullptr;
  }

  Window window_{nullptr};
  Grid root_{nullptr};
  RadioButtons dock_{nullptr};
  ToggleSwitch full_url_{nullptr};
  ToggleSwitch quick_view_{nullptr};
  TextBlock error_{nullptr};
  event_token closed_token_{};
  SettingsValues values_{};
  void* context_ = nullptr;
  bool (*apply_)(void*, Setting, bool) = nullptr;
  bool updating_ = false;
  WebsiteProfileSettingsCallbacks website_profiles_{};
  ContentDialog website_dialog_{nullptr};
  event_token website_closed_{};
  Button website_launcher_{nullptr}, website_add_{nullptr};
  TextBox website_host_{nullptr};
  ComboBox website_profile_{nullptr};
  TextBlock website_empty_{nullptr}, website_error_{nullptr};
  StackPanel website_rule_list_{nullptr};
  std::vector<ProfileOption> profiles_;
  std::map<std::wstring, RuleRow> website_rows_;
  bool composing_host_ = false;
  bool updating_rules_ = false;
};

}  // namespace aven::winui

#endif
