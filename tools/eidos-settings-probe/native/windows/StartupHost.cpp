#include "WinFixture.h"
#include "../StartupProbe.h"

#include <vector>

namespace {
using AX = xaml::Automation::AutomationProperties;
using Switch = controls::ToggleSwitch;
using Peer = xaml::Automation::Peers::ToggleSwitchAutomationPeer;
constexpr std::string_view owner = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
constexpr std::string_view session = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
constexpr auto restore = L"Restore browsing windows when Aven opens";
constexpr auto warn = L"Warn before quitting";

EidosBytes Bytes(std::string_view text) {
  return {reinterpret_cast<const uint8_t*>(text.data()), text.size()};
}

struct Group {
  std::vector<Switch> switches;
  std::vector<winrt::hstring> labels;

  void Read(const xaml::DependencyObject& node) {
    if (auto control = node.try_as<Switch>()) {
      switches.push_back(control);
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
  std::vector<Switch> previous;
  xaml::FrameworkElement::Loaded_revoker loaded;
  std::string pending;
  unsigned revision = 0;

  void Blank() const {
    Group group;
    group.Read(surface.root);
    Require(group.switches.empty() && group.labels.empty(),
            "Startup controls remained mounted");
  }

  void Mount() {
    auto* app = aven_startup_probe_create(Bytes(owner), Bytes(session));
    Require(app != nullptr, "missing Startup factory");
    surface.Attach(panel, app, this, [](void* context, EidosBytes payload) {
      auto& probe = *static_cast<Probe*>(context);
      Require(!probe.pending.empty() && payload.data &&
                  std::string_view(reinterpret_cast<const char*>(payload.data),
                                   payload.len) == probe.pending,
              "unexpected Startup event");
      probe.pending.clear();
    });
    Check(eidos_windows_host_resize(surface.host, 480, 300));
    Blank();
  }

  void Exercise() {
    phase = "Startup refresh";
    Require(pending.empty(), "missing Startup intent");
    surface.Snapshot(std::to_string(++revision));
    surface.root.UpdateLayout();
    Later(&Probe::Verify);
  }

  void Verify() {
    phase = "Startup controls";
    Group group;
    group.Read(surface.root);
    Require(group.switches.size() == 2, "unexpected switch count");
    Require(group.labels.size() == 3 && group.labels[0] == L"Startup" &&
                group.labels[1] == restore && group.labels[2] == warn,
            "wrong Startup labels");
    for (const auto& control : group.switches) {
      if (!control.IsLoaded()) {
        loaded = control.Loaded(winrt::auto_revoke,
                                [this](auto const&, auto const&) {
                                  loaded.revoke();
                                  Later(&Probe::Verify);
                                });
        return;
      }
    }
    for (unsigned i = 0; i < 2; ++i) {
      const auto& control = group.switches[i];
      Require(control.Visibility() == xaml::Visibility::Visible &&
                  AX::GetName(control) == (i ? warn : restore),
              "wrong switch name or visibility");
      Require(control.IsEnabled() == (revision != 3 + i),
              "wrong switch availability");
      Require(control.IsOn() == (revision == 4 || revision <= 1 + i),
              "wrong checked state");
      for (const auto& old : previous)
        Require(control != old, "stale switch reused");
    }
    for (const auto& old : previous)
      old.IsOn(!old.IsOn());
    previous = std::move(group.switches);
    Later(&Probe::Edit);
  }

  void Edit() {
    phase = "Startup edit";
    if (revision > 2) {
      Blocked(previous.at(revision - 3));
      Later(revision == 4 ? &Probe::Clear : &Probe::Exercise);
      return;
    }
    auto control = previous.at(revision - 1);
    pending = "1|" + std::string(owner) + "|" + std::string(session) +
              (revision == 1 ? "|1|restore|0" : "|2|warn|0");
    unsigned changes = 0;
    auto revoke =
        control.Toggled(winrt::auto_revoke,
                        [&changes](auto const&, auto const&) { ++changes; });
    Peer(control).Toggle();
    Require(!control.IsOn() && changes == 1 && !pending.empty(),
            "expected one toggle and deferred change");
    Blocked(previous.at(2 - revision));
    Blocked(control);
    Later(&Probe::Exercise);
  }

  void Clear() {
    phase = "Startup teardown";
    surface.Snapshot("");
    Blank();
    previous[0].IsOn(false);
    previous.clear();
    Later(&Probe::Done);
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
  std::fputs("PASS: WinUI Startup switches, refresh and clear\n", stderr);
  return 0;
}
