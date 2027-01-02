#include "WinFixture.h"
#include "../ToolbarProbe.h"
#include "ToolbarFrames.h"

#include <vector>

namespace {
using Button = controls::Button;
using AX = xaml::Automation::AutomationProperties;

void Collect(const xaml::DependencyObject& node, std::vector<Button>& buttons) {
  if (auto button = node.try_as<Button>()) {
    buttons.push_back(button);
    return;
  }
  using Tree = xaml::Media::VisualTreeHelper;
  for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
    Collect(Tree::GetChild(node, i), buttons);
}

struct Probe : HiddenHost<Probe> {
  FindRoot toolbar;
  Button address{nullptr};
  unsigned step{}, delivered{};
  bool revoked{};

  void Mount() {
    std::string_view windowId(owner);
    auto* app = aven_toolbar_probe_create(
        {reinterpret_cast<const uint8_t*>(windowId.data()), windowId.size()},
        2);
    Require(app != nullptr, "toolbar factory failed");
    toolbar.Attach(panel, app, this, [](void* context, EidosBytes payload) {
      auto& probe = *static_cast<Probe*>(context);
      Require(payload.data && probe.step < 6 && probe.delivered == probe.step &&
                  std::string_view(reinterpret_cast<const char*>(payload.data),
                                   payload.len) == steps[probe.step].intent,
              "unexpected toolbar delivery");
      Require(probe.revoked == (probe.step == 5), "wrong toolbar lifetime");
      ++probe.delivered;
    });
    Check(eidos_windows_host_resize(toolbar.host, 600, 100));
  }

  std::vector<Button> Buttons() {
    std::vector<Button> buttons;
    Collect(toolbar.root, buttons);
    return buttons;
  }

  void Exercise() {
    phase = "toolbar snapshot";
    if (!step)
      Require(Buttons().empty(), "toolbar initially populated");
    toolbar.Snapshot(steps[step].frame);
    auto buttons = Buttons();
    bool blank = step == 5;
    Require(buttons.size() == (blank ? 1 : 4), "wrong toolbar controls");
    auto find = [&](const wchar_t* name) {
      for (auto button : buttons) {
        if (AX::GetName(button) == name ||
            winrt::unbox_value_or<winrt::hstring>(button.Content(), L"") ==
                name)
          return button;
      }
      Finish(1, "missing toolbar action");
    };
    auto label = blank ? L"Search or Enter URL\u2026" : L"example.test";
    auto name = step == 1 ? L"Not secure, example.test" : label;
    auto help = step == 1 ? L"Connection is not secure" : L"Open Location";
    auto current = find(name);
    Require(
        AX::GetName(current) == name && AX::GetHelpText(current) == help &&
            winrt::unbox_value_or<winrt::hstring>(
                controls::ToolTipService::GetToolTip(current), L"") == label,
        "wrong address name, help or tooltip");
    if (!step)
      address = current;
    Require((current == address) != blank, "wrong address lifetime");
    Button action = current;
    if (!blank) {
      auto back = find(L"Back");
      auto forward = find(L"Forward");
      auto mode = find(step == 3 ? L"Stop" : L"Reload");
      if (step == 1)
        action = back;
      if (step == 2)
        action = forward;
      if (step >= 3)
        action = mode;
    }
    Require(action.IsEnabled(), "disabled toolbar action");
    phase = "toolbar invocation";
    unsigned clicks = 0;
    auto revoke = action.Click(
        winrt::auto_revoke, [&clicks](auto const&, auto const&) { ++clicks; });
    xaml::Automation::Peers::ButtonAutomationPeer(action).Invoke();
    Require(clicks == 1 && delivered == step,
            "expected deferred toolbar action");
    if (blank) {
      toolbar.Snapshot("");
      revoked = true;
      Require(Buttons().empty(), "toolbar not cleared");
    }
    Later(&Probe::Advance);
  }

  void Advance() {
    Require(delivered == step + 1, "missing toolbar action");
    if (++step < 6) {
      Exercise();
      return;
    }
    Require(revoked && Buttons().empty(), "toolbar restored after revocation");
    address = nullptr;
    panel.Children().Clear();
    toolbar.Dispose();
    Shutdown();
  }
};
}  // namespace

int wmain() {
  RunHidden<Probe>();
  std::fputs(
      "PASS: WinUI toolbar address help, navigation, retention and "
      "revocation\n",
      stderr);
  return 0;
}
