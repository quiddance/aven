#include "WinFixture.h"
#include "../ArchiveProbe.h"

#include <vector>

namespace {
using Button = controls::Button;
using AX = xaml::Automation::AutomationProperties;
constexpr std::string_view session = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
constexpr std::string_view expected =
    "1|AAAAAAAA-BBBB-CCCC-DDDD-000000000001|1|AAAAAAAA-BBBB-CCCC-DDDD-"
    "000000000004";

struct Rows {
  std::vector<winrt::hstring> text;
  std::vector<Button> buttons;

  // Inspect app-provided content without relying on realization of WinUI
  // templates.
  explicit Rows(const xaml::DependencyObject& root) { Collect(root); }

  void Collect(const xaml::DependencyObject& node) {
    if (auto scroll = node.try_as<controls::ScrollViewer>()) {
      Collect(scroll.Content().as<controls::Canvas>());
      return;
    }
    if (auto button = node.try_as<Button>()) {
      buttons.push_back(button);
      Collect(button.Content().as<controls::Canvas>());
      return;
    }
    if (auto label = node.try_as<controls::TextBlock>()) {
      text.push_back(label.Text());
      return;
    }
    using Tree = xaml::Media::VisualTreeHelper;
    for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
      Collect(Tree::GetChild(node, i));
  }

  void Verify(bool available) const {
    const std::vector<winrt::hstring> labels{
        L"\u6771\u4EAC", L"archive.invalid \u00B7 recent",
        L"Internal",     L"settings \u00B7 earlier \u00B7 Unavailable",
        L"Archived Tab", L"archive.invalid \u00B7 earlier"};
    Require(text == labels, "wrong archive text or order");
    Require(buttons.size() == 3, "wrong archive control count");
    for (size_t i = 0; i < buttons.size(); ++i) {
      const auto name = L"Restore " + labels[2 * i] + L", " + labels[2 * i + 1];
      Require(AX::GetName(buttons[i]) == name, "wrong archive accessible name");
      Require(buttons[i].Visibility() == xaml::Visibility::Visible &&
                  buttons[i].IsEnabled() == (available && i != 1),
              "wrong archive availability");
    }
  }
};

struct Probe : HiddenHost<Probe> {
  FindRoot surface;
  bool invoked{}, delivered{};

  void Blank() {
    Rows rows(surface.root);
    Require(rows.buttons.empty() && rows.text.empty(), "archive rows remained");
  }

  void Mount() {
    auto* app = aven_archive_probe_create(
        {reinterpret_cast<const uint8_t*>(session.data()), session.size()}, 2);
    Require(app != nullptr, "missing archive factory");
    surface.Attach(panel, app, this, [](void* context, EidosBytes payload) {
      auto& probe = *static_cast<Probe*>(context);
      Require(probe.invoked && !probe.delivered && payload.data,
              "duplicate or premature archive action");
      Require(std::string_view(reinterpret_cast<const char*>(payload.data),
                               payload.len) == expected,
              "wrong archive session, revision or record");
      probe.delivered = true;
    });
    Check(eidos_windows_host_resize(surface.host, 480, 600));
    Blank();
  }

  void Exercise() {
    phase = "archive rows";
    surface.Snapshot("1");
    Rows rows(surface.root);
    rows.Verify(true);
    phase = "archive invocation";
    auto button = rows.buttons.front();
    unsigned clicks = 0;
    auto revoke = button.Click(
        winrt::auto_revoke, [&clicks](auto const&, auto const&) { ++clicks; });
    xaml::Automation::Peers::ButtonAutomationPeer(button).Invoke();
    Require(clicks == 1 && !delivered, "expected one deferred archive action");
    invoked = true;
    Rows(surface.root).Verify(false);
    phase = "archive restoring";
    surface.Snapshot("2");
    Rows busy(surface.root);
    busy.Verify(false);
    Require(busy.buttons == rows.buttons, "archive row identities changed");
    Later(&Probe::Complete);
  }

  void Complete() {
    Require(delivered, "missing archive delivery");
    phase = "archive empty";
    surface.Snapshot("3");
    Rows empty(surface.root);
    Require(empty.buttons.empty() &&
                empty.text == std::vector<winrt::hstring>{L"No Matches"},
            "missing empty archive message");
    phase = "archive clear";
    surface.Snapshot("");
    Blank();
    Later(&Probe::Close);
  }

  void Close() {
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
      "PASS: WinUI archive rows, single restore, busy, empty and clear\n",
      stderr);
  return 0;
}
