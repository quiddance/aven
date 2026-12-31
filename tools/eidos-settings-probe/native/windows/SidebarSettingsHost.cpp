#include "WinFixture.h"
#include "../SidebarSettingsProbe.h"

#include <vector>

namespace {
using AX = xaml::Automation::AutomationProperties;
using Switch = controls::ToggleSwitch;
using Peer = xaml::Automation::Peers::ToggleSwitchAutomationPeer;
constexpr std::string_view owner = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
constexpr std::string_view session = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
constexpr auto position = L"Sidebar position";
constexpr auto address = L"Show full URL in the address bar";
using Menu = controls::ComboBox;

EidosBytes Bytes(std::string_view text) {
  return {reinterpret_cast<const uint8_t*>(text.data()), text.size()};
}

struct Group {
  Menu menu{nullptr};
  Switch toggle{nullptr};
  std::vector<winrt::hstring> labels;

  void Read(const xaml::DependencyObject& node) {
    if (auto control = node.try_as<Switch>()) {
      Require(!toggle, "duplicate switch");
      toggle = control;
      return;
    }
    if (auto control = node.try_as<Menu>()) {
      Require(!menu, "duplicate menu");
      menu = control;
      return;
    }
    if (auto text = node.try_as<controls::TextBlock>()) {
      labels.push_back(text.Text());
      return;
    }
    using Tree = xaml::Media::VisualTreeHelper;
    for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
      Read(Tree::GetChild(node, i));
  }
};

void Blocked(const Switch& control) {
  Require(!control.IsEnabled(), "expected disabled switch");
  bool before = control.IsOn();
  try {
    Peer(control).Toggle();
  } catch (const winrt::hresult_error& error) {
    // UIA_E_ELEMENTNOTENABLED in UIAutomationCoreApi.h.
    if (static_cast<unsigned>(error.code().value) != 0x80040200u)
      throw;
  }
  Require(control.IsOn() == before, "disabled switch changed");
}

struct Probe : HiddenHost<Probe> {
  FindRoot surface;
  Group current;
  xaml::FrameworkElement::Loaded_revoker loaded;
  std::string pending;
  unsigned revision = 0;

  void Blank() const {
    Group group;
    group.Read(surface.root);
    Require(!group.menu && !group.toggle && group.labels.empty(),
            "General controls remained mounted");
  }

  void Mount() {
    auto* app =
        aven_sidebar_settings_probe_create(Bytes(owner), Bytes(session));
    Require(app != nullptr, "missing General factory");
    surface.Attach(panel, app, this, [](void* context, EidosBytes payload) {
      auto& probe = *static_cast<Probe*>(context);
      Require(!probe.pending.empty() && payload.data &&
                  std::string_view(reinterpret_cast<const char*>(payload.data),
                                   payload.len) == probe.pending,
              "unexpected General event");
      probe.pending.clear();
    });
    Check(eidos_windows_host_resize(surface.host, 480, 300));
    Blank();
  }

  void Exercise() {
    phase = "General refresh";
    Require(pending.empty(), "missing General intent");
    surface.Snapshot(std::to_string(++revision));
    surface.root.UpdateLayout();
    Later(&Probe::Verify);
  }

  void Verify() {
    phase = "General controls";
    Group group;
    group.Read(surface.root);
    const bool sidebar = revision == 1 || revision == 4 || revision == 5;
    const bool url = revision == 1 || revision == 3 || revision == 5;
    Require(bool(group.menu) == sidebar && bool(group.toggle) == url,
            "unexpected General controls");
    std::vector<winrt::hstring> expected;
    if (sidebar || url)
      expected.push_back(sidebar && url ? L"Sidebar and address bar"
                         : sidebar      ? L"Sidebar"
                                        : L"Address bar");
    if (sidebar)
      expected.push_back(position);
    if (url)
      expected.push_back(address);
    Require(group.labels == expected, "wrong General labels");
    if (Await(group.menu) || Await(group.toggle))
      return;
    if (sidebar) {
      const auto& menu = group.menu;
      Require(menu != current.menu && menu.IsEnabled() &&
                  !menu.IsDropDownOpen() &&
                  menu.Visibility() == xaml::Visibility::Visible &&
                  AX::GetName(menu) == position,
              "wrong menu identity or availability");
      auto items = menu.Items();
      Require(
          menu.SelectedIndex() == (revision == 4 ? 1 : 0) &&
              items.Size() == 2 &&
              winrt::unbox_value<winrt::hstring>(items.GetAt(0)) == L"Left" &&
              winrt::unbox_value<winrt::hstring>(items.GetAt(1)) == L"Right",
          "wrong sidebar position or choices");
    }
    if (url) {
      const auto& toggle = group.toggle;
      Require(toggle != current.toggle && toggle.IsEnabled() &&
                  toggle.Visibility() == xaml::Visibility::Visible &&
                  AX::GetName(toggle) == address &&
                  toggle.IsOn() == (revision == 5),
              "wrong address switch");
    }
    Replay();
    current = std::move(group);
    Later(&Probe::Edit);
  }

  bool Await(const xaml::FrameworkElement& control) {
    if (!control || control.IsLoaded())
      return false;
    loaded =
        control.Loaded(winrt::auto_revoke, [this](auto const&, auto const&) {
          loaded.revoke();
          Later(&Probe::Verify);
        });
    return true;
  }

  void Replay() {
    if (current.menu)
      current.menu.SelectedIndex(1 - current.menu.SelectedIndex());
    if (current.toggle)
      current.toggle.IsOn(!current.toggle.IsOn());
  }

  void Edit() {
    phase = "General edit";
    if (revision == 2) {
      Blank();
      Later(&Probe::Exercise);
      return;
    }
    if (revision == 5) {
      surface.Snapshot("");
      Blank();
      Replay();
      current = Group{};
      Later(&Probe::Done);
      return;
    }
    pending = "1|" + std::string(owner) + "|" + std::string(session) +
              (revision == 1   ? "|1|position|right"
               : revision == 3 ? "|3|fullURL|1"
                               : "|4|position|left");
    if (revision == 3) {
      unsigned changes = 0;
      auto revoke = current.toggle.Toggled(
          winrt::auto_revoke,
          [&changes](auto const&, auto const&) { ++changes; });
      Peer(current.toggle).Toggle();
      Require(current.toggle.IsOn() && changes == 1, "expected one URL toggle");
    } else {
      int target = revision == 1 ? 1 : 0;
      current.menu.SelectedIndex(target);
      Require(current.menu.SelectedIndex() == target &&
                  !current.menu.IsDropDownOpen(),
              "sidebar selection failed");
    }
    Require(!pending.empty(), "expected deferred change");
    Later(&Probe::Consumed);
  }

  void Consumed() {
    Require(pending.empty(), "missing deferred change");
    if (current.menu)
      Require(!current.menu.IsEnabled() && !current.menu.IsDropDownOpen(),
              "consumed menu active");
    if (current.toggle)
      Blocked(current.toggle);
    Replay();
    Later(&Probe::Exercise);
  }

  void Done() {
    Blank();
    panel.Children().Clear();
    surface.Dispose();
    Shutdown();
  }
};
}  // namespace

int wmain() {
  RunHidden<Probe>();
  std::fputs(
      "PASS: WinUI General sidebar and address controls, refresh and clear\n",
      stderr);
  return 0;
}
