#include "WinFixture.h"
#include "../ShortcutProbe.h"

#include <type_traits>

namespace {
using AX = xaml::Automation::AutomationProperties;
using Button = controls::Button;
using Switch = controls::ToggleSwitch;
using Label = controls::TextBlock;
using SwitchPeer = xaml::Automation::Peers::ToggleSwitchAutomationPeer;
using Peer = xaml::Automation::Peers::ButtonAutomationPeer;

constexpr auto assigned = L"Shortcut: New Tab\u2026, Ctrl+T";
constexpr auto unassigned = L"Shortcut: New Tab\u2026, unassigned";
constexpr auto reset = L"Reset New Tab\u2026";
constexpr auto disable = L"Disable New Tab\u2026";
constexpr auto resetAll = L"Reset all shortcuts";

constexpr auto addressName = L"Site address for Aven Armour exception";
constexpr auto addSiteName = L"Add site exception";
constexpr auto adsName = L"Block ads";
constexpr auto trackersName = L"Block trackers";
constexpr auto diagnosticsName = L"Keep diagnostics on this PC";
constexpr auto retryName = L"Retry Turning Off";
constexpr auto warning = L"Try again";

// Match the native names exposed by Settings. Inspect
// scroll content directly so an unrealized template cannot hide retired rows.
template <class T>
void Locate(const xaml::DependencyObject& node, const wchar_t* name, T& found) {
  if (auto target = node.try_as<T>()) {
    winrt::hstring value;
    if constexpr (std::is_same_v<T, Label>)
      value = target.Text();
    else
      value = AX::GetName(target);
    if (value == name) {
      Require(!found, "duplicate Settings control");
      found = target;
    }
    return;
  }
  if (node.try_as<Button>() || node.try_as<Switch>())
    return;
  if (auto scroll = node.try_as<controls::ScrollViewer>()) {
    if (auto content = scroll.Content())
      Locate(content.as<xaml::DependencyObject>(), name, found);
    return;
  }
  using Tree = xaml::Media::VisualTreeHelper;
  for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
    Locate(Tree::GetChild(node, i), name, found);
}

struct Probe : HiddenHost<Probe> {
  FindRoot surface;
  std::string_view pending;
  unsigned step = 0;
  Button previous{nullptr};
  Button retiredRemove{nullptr};
  Switch retiredSiteAds{nullptr}, retiredSiteTrackers{nullptr};
  Switch retiredAds{nullptr}, retiredTrackers{nullptr},
      retiredDiagnostics{nullptr};

  void Mount() {
    auto* app = aven_shortcuts_probe_create(2);
    Require(app != nullptr, "missing Shortcuts factory");
    surface.Attach(panel, app, this, [](void* context, EidosBytes payload) {
      auto& probe = *static_cast<Probe*>(context);
      Require(!probe.pending.empty() && payload.data &&
                  std::string_view(reinterpret_cast<const char*>(payload.data),
                                   payload.len) == probe.pending,
              "unexpected Shortcuts marker");
      probe.pending = {};
    });
    Check(eidos_windows_host_resize(surface.host, 880, 720));
  }

  template <class T = Button>
  T Named(const wchar_t* name) const {
    T result{nullptr};
    Locate(surface.root, name, result);
    return result;
  }

  void Exercise() {
    Require(pending.empty(), "missing Shortcuts marker");
    constexpr const char* frames[] = {"1", "2", "3", "4",  "5",  "6",
                                      "7", "8", "9", "10", "11", "12"};
    Require(step < 12, "unexpected Shortcuts step");
    phase = frames[step++];
    surface.Snapshot(phase);
    Later(&Probe::Verify);
  }

  void RequireVisible(const xaml::DependencyObject& target) const {
    using Tree = xaml::Media::VisualTreeHelper;
    for (xaml::DependencyObject node = target; node;
         node = Tree::GetParent(node)) {
      if (auto element = node.try_as<xaml::UIElement>())
        Require(element.Visibility() == xaml::Visibility::Visible,
                "hidden Shortcuts control");
      if (node == surface.root)
        return;
    }
    Require(false, "detached Shortcuts control");
  }

  static void ClickOnce(const Button& button) {
    unsigned clicks = 0;
    auto revoke = button.Click(
        winrt::auto_revoke, [&clicks](auto const&, auto const&) { ++clicks; });
    Peer(button).Invoke();
    Require(clicks == 1, "expected one native click");
  }

  void Invoke(const Button& button, std::string_view marker) {
    Require(button.IsEnabled(), "Shortcuts target unavailable");
    pending = marker;
    ClickOnce(button);
    Require(!pending.empty(), "expected deferred Shortcuts intent");
    Later(&Probe::Exercise);
  }

  void Verify() {
    surface.root.UpdateLayout();
    const auto general = Named(L"General");
    const auto shortcuts = Named(L"Shortcuts");
    // Loaded can follow the first low-priority turn. The fixture watchdog
    // bounds retries without invoking a second snapshot.
    if (!general || !shortcuts || !general.IsLoaded() ||
        !shortcuts.IsLoaded()) {
      Later(&Probe::Verify);
      return;
    }
    RequireVisible(general);
    RequireVisible(shortcuts);
    if (step > 6) {
      VerifyPrivacy(general, shortcuts);
      return;
    }
    const bool retired = step == 6;
    Require(AX::GetItemStatus(general) == (retired ? L"Selected" : L"") &&
                AX::GetItemStatus(shortcuts) == (retired ? L"" : L"Selected"),
            "wrong Settings selection");
    if (retired) {
      Require(!Named(assigned) && !Named(unassigned) && !Named(reset) &&
                  !Named(disable) && !Named(resetAll),
              "Shortcuts controls survived General");
      // The last record button was never consumed. Invoking the detached
      // peer must produce no marker, even on the next dispatcher turn.
      ClickOnce(previous);
      Later(&Probe::OpenPrivacy);
      return;
    }

    const auto record = Named(step == 3 ? unassigned : assigned);
    const auto restore = Named(reset);
    const auto remove = Named(disable);
    const auto all = Named(resetAll);
    for (const auto& button : {record, restore, remove, all}) {
      if (!button || !button.IsLoaded()) {
        Later(&Probe::Verify);
        return;
      }
      RequireVisible(button);
    }
    Require(record != previous && record.IsEnabled() && remove.IsEnabled() &&
                !Named(step == 3 ? assigned : unassigned),
            "incorrect or reused Shortcut binding");
    previous = record;
    switch (step) {
      case 1:
        Require(!restore.IsEnabled(), "default binding can be reset");
        Invoke(record, "record");
        break;
      case 2:
        Invoke(remove, "disable");
        break;
      case 3:
        Invoke(restore, "reset");
        break;
      case 4:
        Invoke(all, "confirm");
        break;
      case 5:
        Invoke(general, "general");
        break;
    }
  }

  void OpenPrivacy() {
    const auto general = Named(L"General");
    Require(
        pending.empty() && general && AX::GetItemStatus(general) == L"Selected",
        "retired shortcut changed Settings");
    const auto privacy = Named(L"Privacy");
    if (!privacy || !privacy.IsLoaded()) {
      Later(&Probe::OpenPrivacy);
      return;
    }
    RequireVisible(privacy);
    Invoke(privacy, "privacy");
  }

  void Toggle(const Switch& control, std::string_view marker) {
    const bool before = control.IsOn();
    unsigned changes = 0;
    auto revoke =
        control.Toggled(winrt::auto_revoke,
                        [&changes](auto const&, auto const&) { ++changes; });
    pending = marker;
    SwitchPeer(control).Toggle();
    Require(changes == 1 && control.IsOn() != before && !pending.empty(),
            "expected one toggle and deferred Privacy intent");
    Later(&Probe::Exercise);
  }

  void RequireRemoved() const {
    Require(!Named<Switch>(adsName) && !Named<Switch>(trackersName) &&
                !Named<Switch>(diagnosticsName) && !Named(retryName) &&
                !Named<Label>(warning) && !Named<Label>(L"Diagnostics") &&
                !Named<Label>(adsName) && !Named<Label>(trackersName) &&
                !Named<Label>(L"Aven Armour") && !Named<Label>(L"\uF1F4") &&
                !Named<Label>(L"Site exceptions") &&
                !Named<controls::TextBox>(addressName) && !Named(addSiteName) &&
                !Named<Label>(L"example.test") &&
                !Named<Switch>(L"Allow ads on example.test") &&
                !Named<Switch>(L"Allow trackers on example.test") &&
                !Named(L"Remove exception for example.test") &&
                !Named<Label>(diagnosticsName),
            "Privacy controls survived General");
  }

  void VerifyPrivacy(const Button& general, const Button& shortcuts) {
    const auto privacy = Named(L"Privacy");
    if (!privacy || !privacy.IsLoaded()) {
      Later(&Probe::Verify);
      return;
    }
    RequireVisible(privacy);
    const bool retired = step == 12;
    Require(AX::GetItemStatus(general) == (retired ? L"Selected" : L"") &&
                AX::GetItemStatus(privacy) == (retired ? L"" : L"Selected") &&
                AX::GetItemStatus(shortcuts).empty(),
            "wrong Privacy selection");
    if (retired) {
      RequireRemoved();
      // These controls were retired by an owner refresh or navigation.
      // Toggled must not reach the replacement presentation.
      retiredAds.IsOn(true);
      retiredTrackers.IsOn(true);
      retiredDiagnostics.IsOn(false);
      retiredSiteAds.IsOn(false);
      retiredSiteTrackers.IsOn(true);
      ClickOnce(retiredRemove);
      Later(&Probe::Done);
      return;
    }
    const auto ads = Named<Switch>(adsName);
    const auto trackers = Named<Switch>(trackersName);
    const auto diagnostics = Named<Switch>(diagnosticsName);
    const auto retry = Named(retryName);
    const auto message = Named<Label>(warning);
    if (!ads || !ads.IsLoaded() || !trackers || !trackers.IsLoaded() ||
        ((step == 9 || step == 10) &&
         (!diagnostics || !diagnostics.IsLoaded())) ||
        (step == 10 &&
         (!retry || !retry.IsLoaded() || !message || !message.IsLoaded()))) {
      Later(&Probe::Verify);
      return;
    }
    const auto title = Named<Label>(L"Aven Armour");
    const auto mark = Named<Label>(L"\uF1F4");
    Require(title && mark && mark.FontSize() == 16,
            "missing Aven Armour heading or mark");
    RequireVisible(title);
    RequireVisible(mark);
    RequireVisible(ads);
    RequireVisible(trackers);
    const bool enabled = step < 9 || step == 11;
    Require(ads.IsOn() == (step == 7) && trackers.IsOn() == (step <= 8) &&
                ads.IsEnabled() == enabled && trackers.IsEnabled() == enabled,
            "wrong Aven Armour state");
    Require(step == 10 || (!retry && !message),
            "unexpected diagnostics warning or retry");
    if (enabled) {
      Require(!diagnostics && !Named<Label>(diagnosticsName) &&
                  !Named<Label>(L"Diagnostics"),
              "unexpected Diagnostics controls");
    }
    if (step == 7) {
      Toggle(ads, "ads");
    } else if (step == 8) {
      Toggle(trackers, "trackers");
    } else if (step == 11) {
      const auto field = Named<controls::TextBox>(addressName);
      const auto add = Named(addSiteName);
      Require(
          field && field.IsEnabled() && !field.IsReadOnly() &&
              field.Text().empty() &&
              field.PlaceholderText() == L"Site address, e.g. example.com" &&
              add && !add.IsEnabled(),
          "wrong site entry state");
      RequireVisible(field);
      RequireVisible(add);
      const auto siteAds = Named<Switch>(L"Allow ads on example.test");
      const auto siteTrackers =
          Named<Switch>(L"Allow trackers on example.test");
      const auto remove = Named(L"Remove exception for example.test");
      Require(Named<Label>(L"Site exceptions") &&
                  Named<Label>(L"example.test") && siteAds && siteAds.IsOn() &&
                  siteTrackers && !siteTrackers.IsOn() && remove &&
                  remove.IsEnabled(),
              "wrong site exception controls");
      RequireVisible(siteAds);
      RequireVisible(siteTrackers);
      RequireVisible(remove);
      retiredSiteAds = siteAds;
      retiredSiteTrackers = siteTrackers;
      retiredRemove = remove;
      retiredAds = ads;
      retiredTrackers = trackers;
      Invoke(general, "general");
    } else {
      RequireVisible(diagnostics);
      Require(diagnostics.IsOn() == (step == 10) &&
                  diagnostics.IsEnabled() == (step == 9),
              "wrong local diagnostics state");
      if (step == 9) {
        Toggle(diagnostics, "diagnostics");
      } else {
        RequireVisible(message);
        RequireVisible(retry);
        retiredDiagnostics = diagnostics;
        Invoke(retry, "retry");
      }
    }
  }

  void Done() {
    const auto general = Named(L"General");
    Require(
        pending.empty() && general && AX::GetItemStatus(general) == L"Selected",
        "retired shortcut changed Settings");
    RequireRemoved();
    retiredSiteAds = nullptr;
    retiredSiteTrackers = nullptr;
    retiredRemove = nullptr;
    retiredAds = nullptr;
    retiredTrackers = nullptr;
    retiredDiagnostics = nullptr;
    previous = nullptr;
    panel.Children().Clear();
    surface.Dispose();
    Shutdown();
  }
};
}  // namespace

int wmain() {
  RunHidden<Probe>();
  std::fputs("PASS: WinUI Shortcuts\n", stderr);
  return 0;
}
