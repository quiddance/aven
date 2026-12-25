#ifndef AVEN_WINDOWS_WINUI_DIAGNOSTICS_SETTINGS_H_
#define AVEN_WINDOWS_WINUI_DIAGNOSTICS_SETTINGS_H_

#include "../chromium/settings_diagnostics_bridge.h"
#include "IntegrationView.h"

namespace aven::winui {

class DiagnosticsSettings {
 public:
  DiagnosticsSettings(void* context,
                      HWND settings,
                      DiagnosticsControl control,
                      std::weak_ptr<int> life)
      : context_(context), settings_(settings), control_(control), life_(life) {
    root_.Spacing(10);
    root_.Children().Append(SettingsText(L"Diagnostics", 14, true));
    root_.Children().Append(SettingsText(
        L"Reporting to Aven is unavailable on Windows. These reports stay on "
        L"this PC. "
        L"You can keep a local log of new installations and updates, Aven and "
        L"Windows versions, and handled errors. Crash collection is "
        L"unavailable.",
        13, false, true));
    root_.Children().Append(
        SettingsText(L"The log excludes sites, searches, passwords, location, "
                     L"clicks, typing, "
                     L"recordings and user or device IDs. Even when logging "
                     L"is off, Aven remembers installed copies on this PC "
                     L"so they won’t be counted later.",
                     13, false, true));
    constexpr auto label = L"Keep diagnostics on this PC";
    Name(toggle_, label);
    root_.Children().Append(SettingsCard(SettingsRow(label, toggle_)));
    toggle_.Toggled([this, life](auto&&, auto&&) {
      if (!life.expired() && !updating_)
        Refresh(toggle_.IsOn() ? DiagnosticsAction::kEnable
                               : DiagnosticsAction::kDisable);
    });

    message_ = SettingsText(L"", 13);
    Automation::AutomationProperties::SetLiveSetting(
        message_, Automation::Peers::AutomationLiveSetting::Polite);
    root_.Children().Append(message_);
    retry_ = integrations::Click(L"Retry Turning Off", [this, life] {
      if (!life.expired())
        Refresh(DiagnosticsAction::kDisable);
    });
    root_.Children().Append(retry_);
    disclosure_ = integrations::Click(L"Show diagnostics log", [this, life] {
      if (life.expired())
        return;
      expanded_ = !expanded_;
      const auto title =
          expanded_ ? L"Hide diagnostics log" : L"Show diagnostics log";
      disclosure_.Content(box_value(title));
      Name(disclosure_, title);
      log_.Visibility(expanded_ ? Visibility::Visible : Visibility::Collapsed);
      if (expanded_)
        Refresh();
    });
    root_.Children().Append(disclosure_);
    log_.Visibility(Visibility::Collapsed);
    log_.Spacing(8);
    log_.Children().Append(SettingsText(
        L"Reports stay on this PC. Up to 100 recent reports, newest first.",
        13));
    clear_ = integrations::Click(L"Clear Log", [this, life] {
      if (!life.expired())
        Refresh(DiagnosticsAction::kClear);
    });
    log_.Children().Append(clear_);
    empty_ = SettingsText(L"No reports in this log.", 13, false, true);
    log_.Children().Append(empty_);
    rows_.Spacing(8);
    log_.Children().Append(rows_);
    root_.Children().Append(log_);
  }

  StackPanel root() const { return root_; }

  void Show(bool visible) {
    root_.Visibility(visible ? Visibility::Visible : Visibility::Collapsed);
    if (visible)
      Refresh();
  }

  void Refresh(DiagnosticsAction action = DiagnosticsAction::kRead) {
    if (updating_ || life_.expired())
      return;
    const auto life = life_;
    std::string json;
    const bool ok = control_(context_, settings_, action, &json,
                             [](void* sink, const char* text) {
                               if (text)
                                 *static_cast<std::string*>(sink) = text;
                             });
    if (life.expired())
      return;

    updating_ = true;
    try {
      integrations::Object state;
      const bool valid =
          ok && integrations::Object::TryParse(to_hstring(json), state) &&
          state.HasKey(L"enabled") && state.HasKey(L"entries");
      const bool retry = valid && integrations::Flag(state, L"retry");
      const bool paused = valid && integrations::Flag(state, L"paused");
      const auto warning =
          valid ? integrations::Text(state, L"warning")
                : hstring(L"Couldn’t read diagnostics. Reopen Settings.");
      toggle_.IsOn(valid && integrations::Flag(state, L"enabled"));
      toggle_.IsEnabled(valid && !retry && !paused);
      retry_.Visibility(retry ? Visibility::Visible : Visibility::Collapsed);
      if (!valid || !warning.empty())
        Announce(warning);
      else if (action == DiagnosticsAction::kClear)
        Announce(L"Diagnostics log cleared.");
      else
        Announce(L"");
      if (expanded_)
        UpdateRows(valid ? integrations::Rows(state, L"entries")
                         : integrations::Items{},
                   valid && warning.empty());
      if (retry && action != DiagnosticsAction::kRead &&
          action != DiagnosticsAction::kClear)
        retry_.Focus(FocusState::Programmatic);
      if (valid && !retry && action == DiagnosticsAction::kDisable &&
          !toggle_.IsOn())
        (paused ? disclosure_.as<UIElement>() : toggle_.as<UIElement>())
            .Focus(FocusState::Programmatic);
      if (action == DiagnosticsAction::kClear && rows_.Children().Size() == 0)
        disclosure_.Focus(FocusState::Programmatic);
    } catch (const hresult_error&) {
      toggle_.IsEnabled(false);
      Announce(L"Diagnostics are unavailable. Reopen Settings.");
    }
    updating_ = false;
  }

 private:
  void Announce(const hstring& text) {
    message_.Visibility(text.empty() ? Visibility::Collapsed
                                     : Visibility::Visible);
    if (message_.Text() == text)
      return;
    message_.Text(text);
    if (auto peer =
            Automation::Peers::FrameworkElementAutomationPeer::FromElement(
                message_))
      peer.RaiseAutomationEvent(
          Automation::Peers::AutomationEvents::LiveRegionChanged);
  }

  void UpdateRows(const integrations::Items& entries, bool announce) {
    clear_.Visibility(entries.empty() ? Visibility::Collapsed
                                      : Visibility::Visible);
    empty_.Visibility(entries.empty() ? Visibility::Visible
                                      : Visibility::Collapsed);
    // Keep selected payloads and scroll position when only a status changes.
    std::vector<hstring> ids;
    for (const auto& entry : entries)
      ids.push_back(integrations::Text(entry, L"id"));
    if (ids != ids_) {
      rows_.Children().Clear();
      labels_.clear();
      for (const auto& entry : entries) {
        StackPanel row;
        row.Spacing(4);
        labels_.push_back(SettingsText(L"", 13, false, true));
        row.Children().Append(labels_.back());
        auto text =
            SettingsText(integrations::Text(entry, L"json").c_str(), 13);
        text.IsTextSelectionEnabled(true);
        row.Children().Append(text);
        rows_.Children().Append(SettingsCard(row, {12, 10, 12, 10}));
      }
      ids_ = std::move(ids);
    }
    for (size_t index = 0; index < entries.size(); ++index) {
      const auto& entry = entries[index];
      const auto status = integrations::Text(entry, L"date") + L" · " +
                          integrations::Text(entry, L"status");
      if (labels_[index].Text() != status) {
        labels_[index].Text(status);
        if (announce && index == 0)
          Announce(status);
      }
    }
  }

  void* context_;
  HWND settings_;
  DiagnosticsControl control_;
  std::weak_ptr<int> life_;
  StackPanel root_, log_, rows_;
  ToggleSwitch toggle_;
  Button disclosure_{nullptr}, retry_{nullptr}, clear_{nullptr};
  TextBlock empty_{nullptr}, message_{nullptr};
  std::vector<hstring> ids_;
  std::vector<TextBlock> labels_;
  bool expanded_ = false;
  bool updating_ = false;
};

}  // namespace aven::winui
#endif
