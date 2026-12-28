#ifndef AVEN_WINDOWS_WINUI_SITE_SCRIPT_CONTROL_H_
#define AVEN_WINDOWS_WINUI_SITE_SCRIPT_CONTROL_H_

#include <chrono>
#include <functional>
#include <memory>
#include <optional>
#include <string>

#include "../chromium/settings_site_styles_bridge.h"
#include "SettingsStyle.h"

namespace aven::winui {

// The adapter binds the opening document. No command takes its target from the
// editable CSS domain. All strings are copied before the snapshot returns.
class SiteScriptControl {
  friend struct SidebarSpacesTest;

 public:
  using Action = SiteScriptAction;
  SiteScriptControl(void* draft,
                    SiteStyleSettingsCallbacks callbacks,
                    std::function<bool()> admitted)
      : draft_(draft), callbacks_(callbacks), admitted_(std::move(admitted)) {
    root_.Spacing(8);
    root_.Children().Append(scope_);
    root_.Children().Append(status_);
    root_.Children().Append(body_);
    root_.Children().Append(feedback_);
    for (auto label : {scope_, status_, feedback_}) {
      label.TextWrapping(TextWrapping::Wrap);
      label.FontSize(13);
    }
    scope_.IsTextSelectionEnabled(true);
    for (auto label : {status_, feedback_})
      Automation::AutomationProperties::SetLiveSetting(
          label, Automation::Peers::AutomationLiveSetting::Polite);
    body_.Spacing(8);
    code_.Header(box_value(L"Custom JavaScript"));
    Name(code_, L"Custom JavaScript");
    code_.FontFamily(Media::FontFamily(L"Consolas"));
    code_.IsSpellCheckEnabled(false);
    code_.IsTextPredictionEnabled(false);
    code_.AcceptsReturn(true);
    code_.TextWrapping(TextWrapping::Wrap);
    code_.MinHeight(104);
    code_.MaxHeight(188);
    body_.Children().Append(code_);
    const auto life = std::weak_ptr<int>(lifetime_);
    code_.TextChanged([this, life](auto&&, auto&&) {
      if (life.expired())
        return;
      if (pending_ && Source() != confirmed_)
        Cancel();
      if (dirty())
        feedback_.Text(L"");
      Render();
    });
    code_.TextCompositionStarted([this, life](auto&&, auto&&) {
      if (!life.expired()) {
        composing_ = true;
        Cancel();
      }
    });
    code_.TextCompositionEnded([this, life](auto&&, auto&&) {
      if (!life.expired()) {
        composing_ = false;
        Render();
      }
    });
    actions_.Spacing(6);
    for (auto row : {run_row_, manage_row_}) {
      row.Orientation(Orientation::Horizontal);
      row.Spacing(6);
      actions_.Children().Append(row);
    }
    const auto add = [&](StackPanel row, Button button, const wchar_t* title,
                         Action action) {
      button.Content(box_value(hstring(title)));
      button.Click([this, life, action](auto&&, auto&&) {
        if (!life.expired())
          Act(action);
      });
      row.Children().Append(button);
    };
    add(run_row_, run_, L"Run", Action::kRun);
    add(run_row_, save_, L"Save disabled", Action::kSaveDisabled);
    add(manage_row_, enable_, L"Enable", Action::kEnable);
    add(manage_row_, disable_, L"Disable", Action::kDisable);
    add(manage_row_, remove_, L"Delete", Action::kDelete);
    actions_.Children().Append(SettingsText(
        L"Run uses this draft once. Enable saves it for future visits to this "
        L"exact site and profile. Scripts stay on this device.",
        13));
    body_.Children().Append(actions_);
    confirmation_.Spacing(8);
    warning_.TextWrapping(TextWrapping::Wrap);
    confirmation_.Children().Append(warning_);
    decisions_.Orientation(Orientation::Horizontal);
    decisions_.Spacing(8);
    back_.Content(box_value(L"Keep Editing"));
    back_.Click([this, life](auto&&, auto&&) {
      if (!life.expired()) {
        Cancel();
        code_.Focus(FocusState::Programmatic);
      }
    });
    confirm_.Click([this, life](auto&&, auto&&) {
      if (!life.expired() && pending_)
        Act(*pending_, true);
    });
    decisions_.Children().Append(back_);
    decisions_.Children().Append(confirm_);
    confirmation_.Children().Append(decisions_);
    body_.Children().Append(confirmation_);
    root_.SizeChanged([this, life](auto&&, const SizeChangedEventArgs& args) {
      if (life.expired())
        return;
      for (auto row : {run_row_, manage_row_, decisions_})
        row.Orientation(args.NewSize().Width < 300 ? Orientation::Vertical
                                                   : Orientation::Horizontal);
    });
    Read(true);
    timer_ = root_.DispatcherQueue().CreateTimer();
    timer_.Interval(std::chrono::milliseconds(500));
    timer_.Tick([this, life](auto&&, auto&&) {
      if (!life.expired() && !calling_ && !retired_)
        Read();
    });
  }

  ~SiteScriptControl() {
    lifetime_.reset();
    timer_.Stop();
  }

  StackPanel root() const { return root_; }
  bool dirty() const {
    return suspended_ ? *suspended_ != baseline_
                      : available_ && code_.Text() != baseline_;
  }
  bool composing() const { return composing_; }
  double hue() const { return snapshot_.hue; }
  double strength() const { return snapshot_.strength; }
  bool can_preview() const { return snapshot_.can_preview; }
  bool has_snapshot() const { return snapshot_.calls == 1; }
  void Show(bool show) {
    if (show) {
      Read();
      timer_.Start();
    } else {
      timer_.Stop();
      Cancel();
    }
    root_.Visibility(show ? Visibility::Visible : Visibility::Collapsed);
  }

  void WindowActivationChanged(bool active) {
    active_ = active;
    if (!active)
      Suspend();
    else if (!calling_)
      Read();
  }

  bool Read(bool load = false) {
    if (!active_)
      return false;
    Snapshot next;
    const auto life = std::weak_ptr<int>(lifetime_);
    const bool ok = callbacks_.editor(
        draft_, &next, [](void* sink, const SiteEditorDisplay& display) {
          auto& result = *static_cast<Snapshot*>(sink);
          ++result.calls;
          result.origin = display.origin ? display.origin : L"";
          result.profile = display.profile ? display.profile : L"";
          result.source = display.source ? display.source : L"";
          result.reason = display.reason ? display.reason : L"";
          result.saved = display.saved;
          result.enabled = display.enabled;
          result.pending_revocation = display.pending_revocation;
          result.can_run = display.can_run;
          result.hue = display.hue;
          result.strength = display.strength;
          result.can_preview = display.can_preview;
        });
    if (life.expired() || !active_)
      return false;
    const bool valid = ok && next.calls == 1;
    // Background Settings cannot read a draft. Conceal the editor, and only
    // restore the input after the adapter admits the original owner again.
    if (!valid && !load && bound_ && !retired_) {
      Suspend();
      return false;
    }
    if (!bound_ && valid) {
      origin_ = next.origin;
      profile_ = next.profile;
      bound_ = true;
    }
    const bool same = valid && bound_ && next.origin == origin_ &&
                      next.profile == profile_ && !origin_.empty() &&
                      !profile_.empty();
    if (!valid)
      next = {};
    if (!same || !next.reason.empty() || !callbacks_.script ||
        (!load && snapshot_.source != next.source))
      retired_ = true;
    if (!load && !retired_ && available_ && snapshot_ == next)
      return true;
    if (retired_) {
      Conceal();
      suspended_.reset();
      baseline_.clear();
      origin_.clear();
      profile_.clear();
      next.origin.clear();
      next.profile.clear();
      next.source.clear();
    }
    snapshot_ = std::move(next);
    available_ = !retired_;
    if (load && available_) {
      code_.Text(snapshot_.source);
      baseline_ = code_.Text();
    } else if (available_ && suspended_) {
      code_.Text(*suspended_);
      suspended_.reset();
    }
    Render();
    return valid;
  }

 private:
  struct Snapshot {
    std::wstring origin, profile, source, reason;
    bool saved = false, enabled = false, can_run = false;
    double hue = 0, strength = 0;
    bool can_preview = false, pending_revocation = false;
    unsigned calls = 0;
    bool operator==(const Snapshot&) const = default;
  };

  void Suspend() {
    if (!available_)
      return;
    suspended_ = code_.Text();
    Conceal();
    snapshot_.can_preview = false;
    snapshot_.reason = L"Return to Settings to review this script.";
    Render();
  }
  void Conceal() {
    available_ = false;
    composing_ = false;
    body_.Visibility(Visibility::Collapsed);
    pending_.reset();
    confirmed_.clear();
    warning_.Text(L"");
    feedback_.Text(L"");
    code_.Text(L"");
  }
  std::wstring Source() const {
    // WinUI can normalize line breaks. Retain the exact saved bytes when
    // displaying a saved script that the user has not edited.
    return dirty() ? std::wstring(code_.Text()) : snapshot_.source;
  }
  void Render() {
    scope_.Text(!available_ ? std::wstring(L"Local JavaScript")
                            : origin_ + L"\nProfile · " + profile_);
    body_.Visibility(available_ ? Visibility::Visible : Visibility::Collapsed);
    if (!available_) {
      status_.Text(snapshot_.reason.empty()
                       ? std::wstring(L"Open this editor on an eligible HTTPS "
                                      L"page to use JavaScript.")
                       : snapshot_.reason);
      return;
    }
    status_.Text(snapshot_.pending_revocation
                     ? L"Disabled this session only. Retry Disable before "
                       L"quitting or approval may return."
                 : snapshot_.enabled
                     ? (dirty() ? L"The saved version is enabled. These edits "
                                  L"are not approved."
                                : L"Enabled for this site and profile.")
                 : dirty()         ? L"Unsaved draft. Not enabled."
                 : snapshot_.saved ? L"Saved on this device. Disabled."
                                   : L"No saved script.");
    const bool valid = !composing_ && !code_.Text().empty();
    run_.IsEnabled(valid && snapshot_.can_run);
    save_.IsEnabled(valid);
    enable_.IsEnabled(valid && (!snapshot_.enabled || dirty()));
    disable_.IsEnabled(!composing_ &&
                       (snapshot_.enabled || snapshot_.pending_revocation));
    remove_.IsEnabled(!composing_ && snapshot_.saved);
    code_.IsReadOnly(pending_.has_value());
    actions_.Visibility(pending_ ? Visibility::Collapsed : Visibility::Visible);
    confirmation_.Visibility(pending_ ? Visibility::Visible
                                      : Visibility::Collapsed);
  }

  void Cancel() {
    pending_.reset();
    confirmed_.clear();
    Render();
  }
  void Ask(Action action, std::wstring source) {
    pending_ = action;
    confirmed_ = std::move(source);
    const bool remove = action == Action::kDelete;
    const bool run = action == Action::kRun;
    const std::wstring question =
        remove ? L"Delete the saved script and discard this draft?"
        : run  ? L"Run this code once without saving it?"
               : L"Save this code and allow it to run on future visits?";
    warning_.Text(
        question + L"\n" + origin_ + L"\nProfile · " + profile_ +
        (remove
             ? L""
             : L"\nOnly use code you trust. It can read and change the page."));
    confirm_.Content(box_value(hstring(remove ? L"Delete"
                                       : run  ? L"Run once"
                                              : L"Enable")));
    Render();
    back_.Focus(FocusState::Programmatic);
  }
  void Act(Action action, bool confirm = false) {
    if (calling_ || composing_ || !available_ || !admitted_() ||
        pending_.has_value() != confirm || (pending_ && *pending_ != action) ||
        !Read() || !available_)
      return;
    const auto source = Source();
    if (confirm && source != confirmed_) {
      Cancel();
      return;
    }
    const bool remove = action == Action::kDelete;
    const bool disable = action == Action::kDisable;
    if ((remove && !snapshot_.saved) ||
        (disable && !snapshot_.enabled && !snapshot_.pending_revocation) ||
        (action == Action::kRun && !snapshot_.can_run))
      return;
    if (!remove && !disable &&
        (source.empty() || source.find(L'\0') != std::wstring::npos)) {
      feedback_.Text(L"Enter a nonempty script without null characters.");
      return;
    }
    feedback_.Text(L"");
    if (remove && !confirm) {
      Ask(action, source);
      return;
    }
    std::wstring error;
    const auto life = std::weak_ptr<int>(lifetime_);
    calling_ = true;
    const auto result = callbacks_.script(
        draft_, action, disable || remove ? nullptr : source.c_str(), confirm,
        &error, [](void* sink, const wchar_t* text) {
          if (text)
            *static_cast<std::wstring*>(sink) = text;
        });
    if (life.expired())
      return;
    calling_ = false;
    Cancel();
    if (available_ && result == SiteScriptResult::kNeedsConfirmation &&
        !confirm && (action == Action::kRun || action == Action::kEnable)) {
      Ask(action, source);
      return;
    }
    const bool success = result == SiteScriptResult::kAccepted;
    const bool run = action == Action::kRun;
    if (!Read(success && !disable && !run) || !available_)
      return;
    if (success)
      feedback_.Text(run       ? L"Run requested once."
                     : remove  ? L"Script deleted."
                     : disable ? L"Script disabled."
                               : L"Script saved.");
    else
      feedback_.Text(
          error.empty()
              ? std::wstring(L"Could not complete this action. Try again.")
              : error);
    if (confirm)
      code_.Focus(FocusState::Programmatic);
  }

  void* draft_;
  SiteStyleSettingsCallbacks callbacks_;
  std::function<bool()> admitted_;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  Microsoft::UI::Dispatching::DispatcherQueueTimer timer_{nullptr};
  Snapshot snapshot_;
  std::wstring origin_, profile_, confirmed_;
  hstring baseline_;
  std::optional<hstring> suspended_;
  std::optional<Action> pending_;
  bool bound_ = false, available_ = false, retired_ = false;
  bool active_ = true, composing_ = false, calling_ = false;
  StackPanel root_, body_, actions_, confirmation_;
  StackPanel run_row_, manage_row_, decisions_;
  TextBox code_;
  TextBlock scope_, status_, warning_, feedback_;
  Button run_, save_, enable_, disable_, remove_, back_, confirm_;
};
}  // namespace aven::winui
#endif
