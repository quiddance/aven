#include "WinFixture.h"
#include "../PermissionProbe.h"
#include "PermissionFrames.h"

#include <vector>

namespace {
using Button = controls::Button;
constexpr std::string_view owner = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
constexpr std::string_view expected[] = {
    "1|AAAAAAAA-BBBB-CCCC-DDDD-000000000001|AAAAAAAA-BBBB-CCCC-DDDD-"
    "000000000012|allow-once",
    "1|AAAAAAAA-BBBB-CCCC-DDDD-000000000001|AAAAAAAA-BBBB-CCCC-DDDD-"
    "000000000013|block",
    "1|AAAAAAAA-BBBB-CCCC-DDDD-000000000001|AAAAAAAA-BBBB-CCCC-DDDD-"
    "000000000014|allow"};

struct Panel {
  std::vector<Button> buttons;
  std::vector<winrt::hstring> text;

  void Collect(const xaml::DependencyObject& node) {
    if (auto button = node.try_as<Button>()) {
      buttons.push_back(button);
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

  void CheckEnabled(bool enabled) const {
    for (auto button : buttons)
      Require(button.IsEnabled() == enabled, "wrong permission availability");
  }

  void Verify(unsigned revision) const {
    if (!revision) {
      Require(buttons.empty() && text.empty(),
              "expected empty permission root");
      return;
    }
    std::vector<winrt::hstring> labels{L"https://request.test"};
    if (revision <= 2)
      labels.emplace_back(L"Embedded in https://frame.test");
    if (revision == 4)
      labels.emplace_back(
          L"Embedded in https://frame.test\nPermission applies to "
          L"https://frame.test");
    labels.emplace_back(revision == 4
                            ? L"Use your camera?\nUse your microphone?"
                            : L"Use your camera?");
    Require(text == labels, "wrong permission text or order");
    std::vector<winrt::hstring> choices{L"Allow"};
    if (revision <= 2)
      choices.emplace_back(L"Allow This Time");
    choices.emplace_back(L"Don\u2019t Allow");
    Require(buttons.size() == choices.size(), "wrong permission choice count");
    for (size_t i = 0; i < buttons.size(); ++i)
      Require(winrt::unbox_value<winrt::hstring>(buttons[i].Content()) ==
                      choices[i] &&
                  buttons[i].Visibility() == xaml::Visibility::Visible,
              "wrong permission choice order");
    CheckEnabled(revision != 1);
  }
};

void Invoke(Button button) {
  Require(button.IsEnabled(), "expected enabled permission choice");
  unsigned clicks = 0;
  auto revoke = button.Click(winrt::auto_revoke,
                             [&clicks](auto const&, auto const&) { ++clicks; });
  xaml::Automation::Peers::ButtonAutomationPeer(button).Invoke();
  Require(clicks == 1, "expected one permission click");
}

struct Surface : FindRoot {
  unsigned pending{}, delivered{};
  void Mount(const controls::StackPanel& panel) {
    auto* app = aven_permission_probe_create(
        {reinterpret_cast<const uint8_t*>(owner.data()), owner.size()}, 2);
    Require(app != nullptr, "missing permission factory");
    Attach(panel, app, this, [](void* context, EidosBytes payload) {
      auto& surface = *static_cast<Surface*>(context);
      Require(payload.data && surface.delivered < surface.pending &&
                  surface.delivered < 3 &&
                  std::string_view(reinterpret_cast<const char*>(payload.data),
                                   payload.len) == expected[surface.delivered],
              "stale, duplicate or wrong permission intent");
      ++surface.delivered;
    });
    Check(eidos_windows_host_resize(host, 336, 360));
    Inspect(0);
  }

  Panel Inspect(unsigned revision) {
    Panel result;
    result.Collect(root);
    result.Verify(revision);
    return result;
  }

  Panel Apply(unsigned revision) {
    Snapshot(revision ? frames[revision - 1] : "");
    return Inspect(revision);
  }
};

struct Probe : HiddenHost<Probe> {
  Surface active, retired;
  unsigned revision{1};

  void Mount() {
    active.Mount(panel);
    retired.Mount(panel);
  }

  void Exercise() {
    phase = "permission disabled";
    active.Apply(1);
    retired.Apply(1);
    Later(&Probe::Next);
  }

  Button previous{nullptr};

  void Next() {
    Require(active.delivered == revision - 1 && !retired.delivered,
            "missing or stale permission event");
    if (revision == 4) {
      active.Inspect(0);
      retired.Inspect(0);
      panel.Children().Clear();
      active.Dispose();
      retired.Dispose();
      Shutdown();
      return;
    }
    phase = "permission replacements";
    ++revision;
    auto current = active.Apply(revision);
    auto passive = retired.Apply(revision);
    if (previous) {
      Require(previous != passive.buttons.front(),
              "reused stale permission control");
      Invoke(previous);
      passive.CheckEnabled(true);
    }
    previous = passive.buttons.front();
    ++active.pending;
    Invoke(current.buttons[revision == 4 ? 0 : 1]);
    current.CheckEnabled(false);
    Require(active.delivered == revision - 2,
            "expected deferred permission callback");
    if (revision == 4) {
      phase = "permission clear";
      active.Apply(0);
      retired.Apply(0);
      Invoke(previous);
      previous = nullptr;
      retired.Inspect(0);
    }
    Later(&Probe::Next);
  }
};
}  // namespace

int wmain() {
  RunHidden<Probe>();
  std::fputs(
      "PASS: WinUI permission order, availability, grouped text and "
      "revocation\n",
      stderr);
  return 0;
}
