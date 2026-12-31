#include "WinFixture.h"
#include "../RecentProbe.h"

#include <vector>

namespace {
using AX = xaml::Automation::AutomationProperties;
using Button = controls::Button;
using Peer = xaml::Automation::Peers::ButtonAutomationPeer;
constexpr std::string_view owner = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
constexpr std::string_view session = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";

EidosBytes Bytes(std::string_view text) {
  return {reinterpret_cast<const uint8_t*>(text.data()), text.size()};
}

struct List {
  std::vector<Button> buttons;
  std::vector<winrt::hstring> headings;

  void Read(const xaml::DependencyObject& node) {
    if (auto button = node.try_as<Button>()) {
      buttons.push_back(button);
      return;
    }
    if (auto text = node.try_as<controls::TextBlock>()) {
      headings.push_back(text.Text());
      return;
    }
    using Tree = xaml::Media::VisualTreeHelper;
    for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
      Read(Tree::GetChild(node, i));
  }
};

// The automation peer can reject a disabled control before issuing a click.
void Retry(const Button& button) {
  try {
    Peer(button).Invoke();
  } catch (const winrt::hresult_error& error) {
    // UIA_E_ELEMENTNOTENABLED in UIAutomationCoreApi.h.
    if (button.IsEnabled() ||
        static_cast<unsigned>(error.code().value) != 0x80040200u)
      throw;
  }
}

struct Probe : HiddenHost<Probe> {
  FindRoot surface;
  xaml::FrameworkElement::Loaded_revoker loaded;
  std::vector<Button> rows;
  std::string pending;
  unsigned revision = 0;

  void Blank() const {
    List list;
    list.Read(surface.root);
    Require(list.buttons.empty() && list.headings.empty(),
            "recent list remained mounted");
  }

  void Mount() {
    auto* app = aven_recent_probe_create(Bytes(owner), Bytes(session));
    Require(app != nullptr, "missing Recent Tabs factory");
    surface.Attach(panel, app, this, [](void* context, EidosBytes payload) {
      auto& probe = *static_cast<Probe*>(context);
      Require(!probe.pending.empty() && payload.data &&
                  std::string_view(reinterpret_cast<const char*>(payload.data),
                                   payload.len) == probe.pending,
              "unexpected Recent Tabs intent");
      probe.pending.clear();
    });
    Check(eidos_windows_host_resize(surface.host, 480, 300));
    Blank();
  }

  void Exercise() {
    phase = "recent refresh";
    Require(pending.empty(), "missing deferred pick");
    surface.Snapshot(std::to_string(++revision));
    surface.root.UpdateLayout();
    Later(&Probe::Verify);
  }

  void Verify() {
    phase = "recent labels and selection";
    List list;
    list.Read(surface.root);
    bool last = revision == 3;
    unsigned selected = revision == 2 ? 1 : 0;
    Require(list.headings.size() == 2 && list.headings[0] == L"Recent Tabs" &&
                list.headings[1] == (last       ? L"1 of 1"
                                     : selected ? L"2 of 2"
                                                : L"1 of 2"),
            "wrong recent heading or position");
    Require(list.buttons.size() == (last ? 1 : 2),
            "unexpected recent row count");
    // A low-priority turn can precede Loaded for a newly attached row.
    // Use the fixture watchdog as the deadline for each native load.
    for (const auto& row : list.buttons) {
      if (!row.IsLoaded()) {
        loaded =
            row.Loaded(winrt::auto_revoke, [this](auto const&, auto const&) {
              loaded.revoke();
              Later(&Probe::Verify);
            });
        return;
      }
    }
    for (size_t i = 0; i < list.buttons.size(); ++i) {
      const auto& button = list.buttons[i];
      auto name = last ? L"Last, More, 1 of 1"
                  : i  ? L"Same, General, 2 of 2"
                       : L"Same, General, 1 of 2";
      Require(button.IsLoaded(), "recent row not loaded");
      Require(button.IsEnabled(), "recent row disabled");
      Require(button.Visibility() == xaml::Visibility::Visible,
              "recent row hidden");
      Require(AX::GetName(button) == name, "wrong recent row name");
      Require(AX::GetItemStatus(button) == (i == selected ? L"Selected" : L""),
              "wrong recent selection status");
      for (const auto& old : rows)
        Require(button != old, "previous row reused");
    }
    for (const auto& old : rows)
      Retry(old);
    rows = std::move(list.buttons);
    Later(last ? &Probe::Clear : &Probe::Pick);
  }

  void Pick() {
    phase = "recent selection";
    unsigned index = revision == 1 ? 1 : 0;
    pending = "1|" + std::string(owner) + "|" + std::string(session) + "|" +
              std::to_string(revision) + "|pick|" + std::to_string(index);
    auto button = rows.at(index);
    unsigned clicks = 0;
    auto revoke = button.Click(
        winrt::auto_revoke, [&clicks](auto const&, auto const&) { ++clicks; });
    Peer(button).Invoke();
    Require(clicks == 1 && !pending.empty(),
            "expected one click and deferred pick");
    for (const auto& row : rows)
      Require(!row.IsEnabled(), "row remained enabled after pick");
    Retry(button);
    Retry(rows.at(1 - index));
    Later(&Probe::Exercise);
  }

  void Clear() {
    phase = "recent teardown";
    surface.Snapshot("");
    Blank();
    rows.clear();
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
  std::fputs("PASS: WinUI Recent Tabs selection, refresh and clear\n", stderr);
  return 0;
}
