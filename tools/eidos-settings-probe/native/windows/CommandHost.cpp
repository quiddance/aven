#include "WinFixture.h"
#include "../CommandProbe.h"

namespace {
using AX = xaml::Automation::AutomationProperties;
using Button = controls::Button;
using Field = controls::TextBox;
using Peer = xaml::Automation::Peers::ButtonAutomationPeer;
constexpr std::string_view session = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";

void Locate(const xaml::DependencyObject& node, Button& found) {
  if (auto button = node.try_as<Button>()) {
    Require(!found, "duplicate command result");
    found = button;
    return;
  }
  if (node.try_as<Field>())
    return;
  using Tree = xaml::Media::VisualTreeHelper;
  for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
    Locate(Tree::GetChild(node, i), found);
}

struct Probe : HiddenHost<Probe> {
  FindRoot surface;
  Field field{nullptr};
  Button stale{nullptr};
  Button refreshed{nullptr};
  std::string_view pending;

  Button Result() const {
    Button found{nullptr};
    Locate(surface.root, found);
    return found;
  }

  void Blank() const {
    xaml::DependencyObject input{nullptr};
    Find(surface.root, L"CommandBarInput", input);
    Require(!input && !Result(), "editor or result remained mounted");
  }

  void Mount() {
    auto* app = aven_command_probe_create(
        {reinterpret_cast<const uint8_t*>(session.data()), session.size()}, 2);
    Require(app != nullptr, "missing command factory");
    surface.Attach(panel, app, this, [](void* context, EidosBytes payload) {
      auto& probe = *static_cast<Probe*>(context);
      Require(!probe.pending.empty() && payload.data &&
                  std::string_view(reinterpret_cast<const char*>(payload.data),
                                   payload.len) == probe.pending,
              "unexpected command callback");
      probe.pending = {};
    });
    Check(eidos_windows_host_resize(surface.host, 640, 360));
    Blank();
  }

  void Exercise() {
    phase = "initial command editor";
    surface.Snapshot("1");
    field = surface.Control<Field>(L"CommandBarInput");
    Require(field.IsEnabled() && !field.IsReadOnly() &&
                field.Visibility() == xaml::Visibility::Visible &&
                AX::GetName(field) == L"Search or Enter URL" &&
                field.PlaceholderText() == L"Search or Enter URL" &&
                field.Text().empty(),
            "wrong initial editor");
    stale = Result();
    Require(stale && stale.IsEnabled() && AX::GetName(stale) == L"New Document",
            "wrong initial command");
    Later(&Probe::Edit);
  }

  void Edit() {
    phase = "committed edit";
    pending = "edit:1:1";
    field.Text(L"Docs");
    Require(!Result(), "old command remained after edit");
    Later(&Probe::Refresh);
  }

  void Refresh() {
    phase = "refreshed results";
    Require(pending.empty() && !Result(), "missing edit or stale result");
    surface.Snapshot("2T");
    Require(surface.Control<Field>(L"CommandBarInput") == field &&
                field.Text() == L"Docs" && field.IsEnabled(),
            "editor replaced or reset");
    refreshed = Result();
    Require(refreshed && refreshed != stale && refreshed.IsEnabled() &&
                AX::GetName(refreshed) == L"Docs, Search provider",
            "missing provider result");
    if (stale.IsEnabled())
      Peer(stale).Invoke();
    Later(&Probe::Select);
  }

  void Select() {
    phase = "result selection";
    Require(Result() == refreshed, "stale invocation changed results");
    pending = "select:2:1";
    unsigned clicks = 0;
    auto revoke = refreshed.Click(
        winrt::auto_revoke, [&clicks](auto const&, auto const&) { ++clicks; });
    Peer(refreshed).Invoke();
    Require(clicks == 1 && !pending.empty() && !Result(),
            "expected one deferred selection and immediate retirement");
    if (refreshed.IsEnabled())
      Peer(refreshed).Invoke();
    Later(&Probe::Clear);
  }

  void Clear() {
    phase = "command teardown";
    Require(pending.empty(), "missing selection");
    surface.Snapshot("");
    Blank();
    field.Text(L"");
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
  std::fputs("PASS: WinUI command edit, refresh, selection and clear\n",
             stderr);
  return 0;
}
