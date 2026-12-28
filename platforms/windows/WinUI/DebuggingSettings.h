#ifndef AVEN_WINDOWS_WINUI_DEBUGGING_SETTINGS_H_
#define AVEN_WINDOWS_WINUI_DEBUGGING_SETTINGS_H_

#include <chrono>
#include <memory>

#include "../chromium/debugging_settings_bridge.h"
#include "SettingsStyle.h"

namespace aven::winui {

class DebuggingSettings
    : public std::enable_shared_from_this<DebuggingSettings> {
 public:
  DebuggingSettings(HWND window, void* context, DebuggingControl control)
      : window_(window), context_(context), control_(control) {}

  ~DebuggingSettings() { timer_.Stop(); }

  void Mount(const StackPanel& root) {
    root.Spacing(12);
    root.Children().Append(SettingsText(L"Developer tools", 14, true));
    StackPanel rows;
    constexpr auto title = L"Allow remote debugging connections";
    Automation::AutomationProperties::SetName(toggle_, title);
    AppendSettingsRow(rows, title, toggle_);
    hint_ = SettingsText(L"", 13, false, true);
    hint_.Margin({16, 0, 16, 14});
    rows.Children().Append(hint_);
    status_ = SettingsText(L"", 13, false, true);
    status_.Margin({16, 0, 16, 14});
    Automation::AutomationProperties::SetLiveSetting(
        status_, Automation::Peers::AutomationLiveSetting::Polite);
    rows.Children().Append(status_);
    copy_.Content(box_value(L"Copy Endpoint"));
    Automation::AutomationProperties::SetName(copy_, L"Copy Endpoint");
    address_ = SettingsRow(L"", copy_);
    endpoint_ = address_.Children().GetAt(0).as<TextBlock>();
    endpoint_.IsTextSelectionEnabled(true);
    endpoint_.FontFamily(FontFamily(L"Consolas"));
    endpoint_.FontSize(13);
    endpoint_.VerticalAlignment(VerticalAlignment::Center);
    rows.Children().Append(address_);
    root.Children().Append(SettingsCard(rows));

    const auto weak = weak_from_this();
    toggle_.Toggled([weak](auto&&, auto&&) {
      if (auto self = weak.lock(); self && !self->updating_)
        self->Update(self->toggle_.IsOn() ? DebuggingAction::kEnable
                                          : DebuggingAction::kDisable);
    });
    copy_.Click([weak](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->Update(DebuggingAction::kCopy);
    });
    timer_.Interval(std::chrono::milliseconds(500));
    timer_.Tick([weak](auto&&, auto&&) {
      if (auto self = weak.lock())
        self->Update(DebuggingAction::kRead);
    });
  }

  void Show(bool visible) {
    timer_.Stop();
    if (visible) {
      timer_.Start();
      Update(DebuggingAction::kRead);
    } else {
      ClearEndpoint();
    }
  }

 private:
  using Clock = std::chrono::steady_clock;

  enum class Phase : int32_t {
    kUnavailable,
    kOff,
    kStarting,
    kTimedOut,
    kReady
  };

  void ClearEndpoint() {
    if (!endpoint_.Text().empty()) {
      endpoint_.Text(L"");
      feedback_until_ = {};
    }
    address_.Visibility(Visibility::Collapsed);
  }

  void Update(DebuggingAction action) {
    using Resolve = int32_t (*)(int32_t, int32_t, int32_t, int64_t);
    const auto core = GetModuleHandleW(L"AvenCoreDesktopBridge.dll");
    const auto resolve = core ? reinterpret_cast<Resolve>(GetProcAddress(
                                    core, "aven_core_debugging_phase"))
                              : nullptr;
    DebuggingState state;
    const bool ok = (resolve || action == DebuggingAction::kDisable) &&
                    control_(context_, window_, action, &state);
    const auto now = Clock::now();
    const auto waiting =
        starting_ == Clock::time_point{} ? Clock::duration{} : now - starting_;
    const auto elapsed =
        std::chrono::duration_cast<std::chrono::milliseconds>(waiting).count();
    const auto phase =
        resolve ? static_cast<Phase>(resolve(state.enabled, state.allowed,
                                             state.endpoint[0] != 0, elapsed))
                : Phase::kUnavailable;
    const bool ready = phase == Phase::kReady;
    if (!ready)
      ClearEndpoint();
    updating_ = true;
    toggle_.IsEnabled(phase != Phase::kUnavailable);
    const bool enabled = state.enabled && phase != Phase::kUnavailable;
    if (toggle_.IsOn() != enabled)
      toggle_.IsOn(enabled);
    updating_ = false;
    const auto hint =
        state.private_open
            ? L"Close Private Browsing windows to allow debugging."
        : phase == Phase::kUnavailable
            ? L"Remote debugging is unavailable or restricted by "
              L"browser policy or launch options."
            : L"Each connection needs your approval. Tools can "
              L"read and control signed-in tabs. Access ends when "
              L"you turn this off, close the enabling window or quit Aven.";
    if (hint_.Text() != hint) {
      hint_.Text(hint);
      Automation::AutomationProperties::SetHelpText(toggle_, hint);
    }
    if (ready) {
      if (endpoint_.Text() != state.endpoint) {
        endpoint_.Text(state.endpoint);
        feedback_until_ = {};
      }
      address_.Visibility(Visibility::Visible);
    }
    if (action != DebuggingAction::kRead) {
      feedback_until_ = {};
      if (!ok || action == DebuggingAction::kCopy) {
        feedback_ = ok ? L"Endpoint copied."
                       : L"Could not complete the request. Try again.";
        feedback_until_ = now + std::chrono::seconds(2);
      }
    }
    if (!enabled || ready)
      starting_ = {};
    else if (starting_ == Clock::time_point{})
      starting_ = now;
    const wchar_t* message = L"";
    if (now < feedback_until_) {
      message = feedback_;
    } else if (ready && state.connected) {
      message =
          L"A debugging tool is connected. Turn off debugging to disconnect "
          L"it.";
    } else if (enabled && !ready) {
      message = phase == Phase::kTimedOut
                    ? L"The debugging server did not start. Turn it off and "
                      L"try again."
                    : L"Starting the local debugging server…";
    }
    if (status_.Text() != message)
      status_.Text(message);
    status_.Visibility(*message ? Visibility::Visible : Visibility::Collapsed);
  }

  HWND window_;
  void* context_;
  DebuggingControl control_;
  bool updating_ = false;
  ToggleSwitch toggle_;
  Button copy_;
  Grid address_{nullptr};
  TextBlock hint_{nullptr}, status_{nullptr}, endpoint_{nullptr};
  DispatcherTimer timer_;
  Clock::time_point starting_, feedback_until_;
  const wchar_t* feedback_ = L"";
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_DEBUGGING_SETTINGS_H_
