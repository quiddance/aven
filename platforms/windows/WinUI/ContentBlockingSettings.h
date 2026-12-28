#ifndef AVEN_WINDOWS_WINUI_CONTENT_BLOCKING_SETTINGS_H_
#define AVEN_WINDOWS_WINUI_CONTENT_BLOCKING_SETTINGS_H_

#include <algorithm>
#include <cwctype>
#include <functional>
#include <memory>
#include <string>
#include <vector>
#include <utility>
#include "../chromium/settings_content_blocking_bridge.h"
#include "SettingsStyle.h"

namespace aven::winui {
class ContentBlockingSettings {
 public:
  ContentBlockingSettings(void* context,
                          HWND settings,
                          ContentBlockingSettingsCallbacks callbacks,
                          std::weak_ptr<int> owner,
                          std::function<bool()> admitted)
      : context_(context),
        settings_(settings),
        callbacks_(callbacks),
        owner_(std::move(owner)),
        admitted_(std::move(admitted)) {
    root_.Spacing(12);
    root_.Children().Append(SettingsText(L"Content blocking", 14, true));
    StackPanel controls;
    Name(ads_, L"Block ads");
    Name(trackers_, L"Block trackers");
    AppendSettingsRow(controls, L"Block ads", ads_);
    AppendSettingsRow(controls, L"Block trackers", trackers_);
    root_.Children().Append(SettingsCard(controls));
    root_.Children().Append(
        SettingsText(L"Ads and trackers can overlap. Reload open pages after "
                     L"changing these settings.",
                     13, false, true));
    root_.Children().Append(SettingsText(L"Site exceptions", 14, true));
    root_.Children().Append(
        SettingsText(L"Exceptions apply to the exact host across all profiles. "
                     L"Subdomains have their own settings.",
                     13, false, true));
    Grid entry;
    entry.ColumnDefinitions().Append(ColumnDefinition());
    ColumnDefinition button;
    button.Width({0, GridUnitType::Auto});
    entry.ColumnDefinitions().Append(button);
    site_.PlaceholderText(L"Site address, e.g. example.com");
    Name(site_, L"Site address for content blocking exception");
    site_.Margin({0, 0, 12, 0});
    add_.Content(box_value(L"Add Site"));
    Name(add_, L"Add site exception");
    Grid::SetColumn(add_, 1);
    entry.Children().Append(site_);
    entry.Children().Append(add_);
    root_.Children().Append(entry);
    rows_panel_.Spacing(8);
    root_.Children().Append(rows_panel_);
    root_.Children().Append(SettingsText(
        L"Powered by Brave's open-source adblock-rust engine, EasyList and "
        L"EasyPrivacy. The automatic download setting in General also keeps these lists up to date.",
        12, false, true));
    error_.TextWrapping(TextWrapping::Wrap);
    Automation::AutomationProperties::SetLiveSetting(
        error_, Automation::Peers::AutomationLiveSetting::Polite);
    root_.Children().Append(error_);
    const auto life = std::weak_ptr<int>(lifetime_);
    ads_.Toggled([this, life](auto&&, auto&&) {
      if (!life.expired() && !rendering_)
        Change(ContentBlockingAction::kAds);
    });
    trackers_.Toggled([this, life](auto&&, auto&&) {
      if (!life.expired() && !rendering_)
        Change(ContentBlockingAction::kTrackers);
    });
    add_.Click([this, life](auto&&, auto&&) {
      if (!life.expired())
        Add();
    });
    site_.TextChanged([this, life](auto&&, auto&&) {
      if (!life.expired())
        UpdateAdd();
    });
    site_.TextCompositionStarted([this, life](auto&&, auto&&) {
      if (!life.expired()) {
        composing_ = true;
        UpdateAdd();
      }
    });
    site_.TextCompositionEnded([this, life](auto&&, auto&&) {
      if (!life.expired()) {
        composing_ = false;
        UpdateAdd();
      }
    });
    site_.KeyDown([this, life](auto&&, auto&& event) {
      if (!life.expired() &&
          event.Key() == Windows::System::VirtualKey::Enter && !composing_) {
        event.Handled(true);
        Add();
      }
    });
  }
  ~ContentBlockingSettings() { lifetime_.reset(); }
  StackPanel root() const { return root_; }
  bool Refresh() {
    if (calling_ || owner_.expired())
      return false;
    Snapshot next;
    const auto life = std::weak_ptr<int>(lifetime_);
    const bool read = Read(next);
    if (life.expired() || owner_.expired())
      return false;
    readable_ = read;
    available_ = readable_ && next.available;
    rendering_ = true;
    ads_.IsOn(readable_ && next.ads);
    trackers_.IsOn(readable_ && next.trackers);
    ads_.IsEnabled(available_);
    trackers_.IsEnabled(available_);
    site_.IsEnabled(available_);
    // Preserve focus, scroll and drafts when an unrelated preference refreshes.
    const bool same_hosts =
        rows_.size() == next.rows.size() &&
        std::equal(rows_.begin(), rows_.end(), next.rows.begin(),
                   [](const Row& a, const Row& b) { return a.host == b.host; });
    rows_ = std::move(next.rows);
    if (!same_hosts)
      BuildRows();
    else
      for (size_t index = 0; index < rows_.size(); ++index) {
        row_controls_[index].first.IsOn(rows_[index].ads);
        row_controls_[index].second.IsOn(rows_[index].trackers);
      }
    for (auto& controls : row_controls_) {
      controls.first.IsEnabled(available_);
      controls.second.IsEnabled(available_);
    }
    for (auto& remove : remove_buttons_)
      remove.IsEnabled(available_);
    rendering_ = false;
    UpdateAdd();
    error_.Text(
        !readable_
            ? L"Could not read content blocking settings. Reopen Settings."
        : !available_ ? L"The content blocker is unavailable. Reopen Aven."
                      : error_text_);
    return readable_;
  }

 private:
  friend struct SidebarSpacesTest;
  struct Row {
    std::string host;
    bool ads, trackers;
    bool operator==(const Row&) const = default;
  };
  struct Snapshot {
    bool ads = false, trackers = false, available = false;
    unsigned calls = 0;
    std::vector<Row> rows;
  };
  bool Read(Snapshot& next) {
    const auto life = std::weak_ptr<int>(lifetime_);
    calling_ = true;
    const bool read = callbacks_.read(
        context_, settings_, &next,
        [](void* sink, bool ads, bool trackers, bool available) {
          auto& value = *static_cast<Snapshot*>(sink);
          ++value.calls;
          value.ads = ads;
          value.trackers = trackers;
          value.available = available;
        },
        [](void* sink, const char* host, bool ads, bool trackers) {
          if (host)
            static_cast<Snapshot*>(sink)->rows.push_back({host, ads, trackers});
        });
    if (life.expired() || owner_.expired())
      return false;
    calling_ = false;
    return read && next.calls == 1;
  }
  void UpdateAdd() {
    const auto text = site_.Text();
    add_.IsEnabled(available_ && !composing_ &&
                   std::any_of(text.begin(), text.end(),
                               [](wchar_t c) { return !std::iswspace(c); }));
  }
  void Add() {
    if (!add_.IsEnabled())
      return;
    const auto text = to_string(site_.Text());
    if (Change(ContentBlockingAction::kAddSite, text, true, true)) {
      site_.Text(L"");
      site_.Focus(FocusState::Programmatic);
    }
  }
  void ChangeSite(const std::string& host, bool ads, bool enabled) {
    if (calling_ || rendering_ || owner_.expired())
      return;
    // Another profile can edit the same host before this row refreshes.
    // Merge the one switch the user touched into the current saved rule.
    const auto life = std::weak_ptr<int>(lifetime_);
    Snapshot latest;
    if (!Read(latest) || !latest.available) {
      if (!life.expired())
        Refresh();
      return;
    }
    const auto row =
        std::find_if(latest.rows.begin(), latest.rows.end(),
                     [&](const Row& item) { return item.host == host; });
    if (row == latest.rows.end()) {
      error_text_ =
          L"This exception was removed. Add the site again to change it.";
      Refresh();
      return;
    }
    Change(ContentBlockingAction::kSetSite, host, ads ? enabled : row->ads,
           ads ? row->trackers : enabled);
  }
  void AnnounceSaved() {
    using namespace Automation::Peers;
    try {
      auto peer = FrameworkElementAutomationPeer::CreatePeerForElement(site_);
      if (peer)
        peer.RaiseNotificationEvent(
            AutomationNotificationKind::ActionCompleted,
            AutomationNotificationProcessing::MostRecent,
            L"Content blocking settings saved. Reload open pages to apply "
            L"changes.",
            L"Aven.ContentBlocking");
    } catch (const hresult_error&) {
      // The refreshed controls still show the saved state without UIA.
    }
  }
  bool Change(ContentBlockingAction action,
              const std::string& host = {},
              bool ads = false,
              bool trackers = false) {
    if (calling_ || rendering_ || owner_.expired())
      return false;
    if (!available_ || !admitted_()) {
      Refresh();
      return false;
    }
    const auto life = std::weak_ptr<int>(lifetime_);
    std::wstring error;
    calling_ = true;
    const bool saved = callbacks_.change(
        context_, settings_, action, host.c_str(),
        action == ContentBlockingAction::kAds ? ads_.IsOn() : ads,
        action == ContentBlockingAction::kTrackers ? trackers_.IsOn()
                                                   : trackers,
        &error, [](void* sink, const wchar_t* message) {
          if (message)
            *static_cast<std::wstring*>(sink) = message;
        });
    if (life.expired() || owner_.expired())
      return false;
    calling_ = false;
    error_text_ = std::move(error);
    if (!saved && error_text_.empty())
      error_text_ = L"Could not save content blocking settings. Try again.";
    if (Refresh() && saved && !life.expired() && available_)
      AnnounceSaved();
    return saved && !life.expired();
  }
  void BuildRows() {
    rows_panel_.Children().Clear();
    row_controls_.clear();
    remove_buttons_.clear();
    for (const auto& row : rows_) {
      StackPanel controls;
      Button remove;
      remove.Content(box_value(L"Remove"));
      remove_buttons_.push_back(remove);
      Name(remove, (L"Remove exception for " + to_hstring(row.host)).c_str());
      AppendSettingsRow(controls, to_hstring(row.host).c_str(), remove);
      ToggleSwitch ads, trackers;
      ads.IsOn(row.ads);
      trackers.IsOn(row.trackers);
      row_controls_.emplace_back(ads, trackers);
      Name(ads, (L"Allow ads on " + to_hstring(row.host)).c_str());
      Name(trackers, (L"Allow trackers on " + to_hstring(row.host)).c_str());
      AppendSettingsRow(controls, L"Allow ads on this site", ads);
      AppendSettingsRow(controls, L"Allow trackers on this site", trackers);
      const auto life = std::weak_ptr<int>(lifetime_);
      remove.Click([this, life, host = row.host](auto&&, auto&&) {
        if (!life.expired() && Change(ContentBlockingAction::kRemoveSite, host))
          site_.Focus(FocusState::Programmatic);
      });
      ads.Toggled([this, life, host = row.host](auto&& sender, auto&&) {
        if (!life.expired() && !rendering_)
          ChangeSite(host, true, sender.template as<ToggleSwitch>().IsOn());
      });
      trackers.Toggled([this, life, host = row.host](auto&& sender, auto&&) {
        if (!life.expired() && !rendering_)
          ChangeSite(host, false, sender.template as<ToggleSwitch>().IsOn());
      });
      rows_panel_.Children().Append(SettingsCard(controls));
    }
  }
  void* context_;
  HWND settings_;
  ContentBlockingSettingsCallbacks callbacks_;
  std::weak_ptr<int> owner_;
  std::function<bool()> admitted_;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  bool calling_ = false, rendering_ = false, readable_ = false,
       available_ = false, composing_ = false;
  std::vector<Row> rows_;
  std::vector<Button> remove_buttons_;
  std::vector<std::pair<ToggleSwitch, ToggleSwitch>> row_controls_;
  std::wstring error_text_;
  StackPanel root_, rows_panel_;
  ToggleSwitch ads_, trackers_;
  TextBox site_;
  Button add_;
  TextBlock error_;
};
}  // namespace aven::winui
#endif
