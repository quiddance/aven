#include "WinFixture.h"
#include "../ProfileProbe.h"

#include <type_traits>

namespace {
using AX = xaml::Automation::AutomationProperties;
using Button = controls::Button;
using Switch = controls::ToggleSwitch;
using Label = controls::TextBlock;
using SwitchPeer = xaml::Automation::Peers::ToggleSwitchAutomationPeer;
using Peer = xaml::Automation::Peers::ButtonAutomationPeer;

using Picker = controls::ComboBox;
using Manage = controls::DropDownButton;
constexpr auto manageName = L"Manage Profiles";
constexpr auto profileName = L"Browsing profile";
constexpr auto askName = L"Ask where to save each download";
constexpr auto folderName = L"Choose download location";
constexpr auto firstCount = L"Spaces using this profile: 2";
constexpr auto secondCount = L"Spaces using this profile: 0";

// Match the native names exposed by Settings. Inspect
// scroll content directly so an unrealized template cannot hide retired rows.
template <class T>
void Locate(const xaml::DependencyObject& node, const wchar_t* name, T& found) {
  if (auto target = node.try_as<T>()) {
    winrt::hstring value;
    if constexpr (std::is_same_v<T, Label>)
      value = target.Text();
    else if constexpr (std::is_same_v<T, Manage>)
      value = winrt::unbox_value_or<winrt::hstring>(target.Content(), L"");
    else
      value = AX::GetName(target);
    if (value == name) {
      Require(!found, "duplicate Settings control");
      found = target;
    }
    return;
  }
  if (node.try_as<Button>() || node.try_as<Switch>() || node.try_as<Picker>())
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
  Picker picker{nullptr};
  Switch ask{nullptr};
  Button folder{nullptr};

  void Mount() {
    auto* app = aven_profiles_probe_create(2);
    Require(app != nullptr, "missing Profiles factory");
    surface.Attach(panel, app, this, [](void* context, EidosBytes payload) {
      auto& probe = *static_cast<Probe*>(context);
      Require(!probe.pending.empty() && payload.data &&
                  std::string_view(reinterpret_cast<const char*>(payload.data),
                                   payload.len) == probe.pending,
              "unexpected Profiles marker");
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
    Require(pending.empty(), "missing Profiles marker");
    constexpr const char* frames[] = {"1", "2", "3", "4", "5"};
    Require(step < 5, "unexpected Profiles step");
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
                "hidden Profiles control");
      if (node == surface.root)
        return;
    }
    Require(false, "detached Profiles control");
  }

  static void ClickOnce(const Button& button) {
    unsigned clicks = 0;
    auto revoke = button.Click(
        winrt::auto_revoke, [&clicks](auto const&, auto const&) { ++clicks; });
    Peer(button).Invoke();
    Require(clicks == 1, "expected one native click");
  }

  void RequireRemoved() const {
    Require(!Named<Manage>(manageName) && !Named<Picker>(profileName) &&
                !Named<Switch>(askName) && !Named(folderName) &&
                !Named<Label>(firstCount) && !Named<Label>(secondCount) &&
                !Named<Label>(profileName) && !Named<Label>(askName),
            "Profile controls survived General");
  }

  void Verify() {
    surface.root.UpdateLayout();
    const auto general = Named(L"General");
    const auto profiles = Named(L"Profiles");
    // Wait for native templates without repeating a snapshot. RunHidden's
    // watchdog bounds the wait if an expected control never appears.
    if (!general || !profiles || !general.IsLoaded() || !profiles.IsLoaded()) {
      Later(&Probe::Verify);
      return;
    }
    RequireVisible(general);
    RequireVisible(profiles);
    const bool retired = step == 5;
    Require(AX::GetItemStatus(general) == (retired ? L"Selected" : L"") &&
                AX::GetItemStatus(profiles) == (retired ? L"" : L"Selected"),
            "wrong Settings selection");
    if (retired) {
      RequireRemoved();
      // The final profile was left via navigation, with all actions unused.
      // A detached control must not reach the owner, even on a later turn.
      picker.SelectedIndex(1);
      ask.IsOn(true);
      ClickOnce(folder);
      Later(&Probe::Done);
      return;
    }

    const bool second = step == 2 || step == 3;
    const auto manage = Named<Manage>(manageName);
    const auto choice = Named<Picker>(profileName);
    const auto toggle = Named<Switch>(askName);
    const auto location = Named(folderName);
    const auto count = Named<Label>(second ? secondCount : firstCount);
    if (!manage || !manage.IsLoaded() || !choice || !toggle || !location ||
        !count || !choice.IsLoaded() || !toggle.IsLoaded() ||
        !location.IsLoaded() || !count.IsLoaded()) {
      Later(&Probe::Verify);
      return;
    }
    RequireVisible(manage);
    RequireVisible(choice);
    RequireVisible(toggle);
    RequireVisible(location);
    RequireVisible(count);
    Require(choice != picker && toggle != ask && location != folder,
            "previous Profiles controls reused");
    Require(manage.IsEnabled() && choice.IsEnabled() &&
                !choice.IsDropDownOpen() &&
                choice.SelectedIndex() == (second ? 1 : 0),
            "wrong profile selection or availability");
    auto items = choice.Items();
    Require(items.Size() == 2 &&
                winrt::unbox_value<winrt::hstring>(items.GetAt(0)) == L"Test" &&
                winrt::unbox_value<winrt::hstring>(items.GetAt(1)) == L"Test",
            "wrong profile choices");
    Require(!Named<Label>(second ? firstCount : secondCount) &&
                toggle.IsEnabled() && toggle.IsOn() == (step == 2) &&
                location.IsEnabled(),
            "wrong profile details");

    // Read the caption inside this specific accessible location button.
    Label caption{nullptr};
    Locate(location.Content().as<xaml::DependencyObject>(),
           second ? L"Second folder" : L"First folder", caption);
    Require(caption != nullptr, "wrong profile download folder");
    RequireVisible(caption);
    picker = choice;
    ask = toggle;
    folder = location;
    if (step == 4) {
      Require(general.IsEnabled(), "General unavailable");
      pending = "general";
      ClickOnce(general);
    } else if (step == 2) {
      unsigned changes = 0;
      auto revoke =
          ask.Toggled(winrt::auto_revoke,
                      [&changes](auto const&, auto const&) { ++changes; });
      pending = "ask";
      SwitchPeer(ask).Toggle();
      Require(changes == 1 && !ask.IsOn(), "expected one download toggle");
    } else {
      const int target = step == 1 ? 1 : 0;
      pending = step == 1 ? "other" : "original";
      picker.SelectedIndex(target);
      Require(picker.SelectedIndex() == target && !picker.IsDropDownOpen(),
              "profile selection failed");
    }
    Require(!pending.empty(), "expected deferred Profiles marker");
    Later(&Probe::Exercise);
  }

  void Done() {
    const auto general = Named(L"General");
    Require(
        pending.empty() && general && AX::GetItemStatus(general) == L"Selected",
        "retired Profiles controls changed Settings");
    RequireRemoved();
    picker = nullptr;
    ask = nullptr;
    folder = nullptr;
    panel.Children().Clear();
    surface.Dispose();
    Shutdown();
  }
};
}  // namespace

int wmain() {
  RunHidden<Probe>();
  std::fputs("PASS: WinUI Profiles\n", stderr);
  return 0;
}
