#include "WinFixture.h"
#include "../EssentialsProbe.h"

#include <map>

namespace {
using AX = xaml::Automation::AutomationProperties;
using Button = controls::Button;
using Tree = xaml::Media::VisualTreeHelper;

struct Probe : HiddenHost<Probe> {
  FindRoot surface;
  Button stale{nullptr};
  bool pending{};
  float headingTop{};
  double tileWidth{};

  void Mount() {
    auto* app = aven_essentials_probe_create(2);
    Require(app != nullptr, "missing Essentials factory");
    surface.Attach(panel, app, this, [](void* context, EidosBytes payload) {
      auto& probe = *static_cast<Probe*>(context);
      Require(probe.pending && payload.data &&
                  std::string_view(reinterpret_cast<const char*>(payload.data),
                                   payload.len) == "activate:5",
              "unexpected Essentials action");
      probe.pending = false;
    });
    Check(eidos_windows_host_resize(surface.host, 304, 320));
  }

  static void Click(const Button& button) {
    unsigned clicks = 0;
    auto revoke = button.Click(
        winrt::auto_revoke, [&clicks](auto const&, auto const&) { ++clicks; });
    xaml::Automation::Peers::ButtonAutomationPeer(button).Invoke();
    Require(clicks == 1, "expected one native Essentials click");
  }

  void Visible(const xaml::FrameworkElement& target) const {
    Require(target.ActualWidth() > 0 && target.ActualHeight() > 0,
            "collapsed Essentials control");
    for (xaml::DependencyObject node = target; node;
         node = Tree::GetParent(node)) {
      if (auto view = node.try_as<xaml::UIElement>())
        Require(view.Visibility() == xaml::Visibility::Visible,
                "hidden Essentials control");
      if (node == surface.root)
        return;
    }
    Require(false, "detached Essentials control");
  }

  struct Controls {
    std::map<std::wstring, Button> buttons;
    unsigned tiles{};

    void Read(const xaml::DependencyObject& node) {
      if (auto button = node.try_as<Button>()) {
        std::wstring name(AX::GetName(button).c_str());
        if (name.starts_with(L"Essential "))
          ++tiles;
        Require(buttons.emplace(name, button).second, "duplicate button");
        return;
      }
      for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
        Read(Tree::GetChild(node, i));
    }
  };

  void Exercise() {
    phase = "initial";
    surface.Snapshot(phase);
    Later(&Probe::Verify);
  }

  void Verify() {
    surface.root.UpdateLayout();
    Controls controls;
    controls.Read(surface.root);
    const unsigned count = stale ? 2 : 5;
    Require(controls.tiles == count, "unexpected Essentials count");
    for (const auto& entry : controls.buttons) {
      if (!entry.second.IsLoaded()) {
        Later(&Probe::Verify);
        return;
      }
      Visible(entry.second);
      Require(entry.second.IsEnabled(), "disabled sidebar button");
    }
    auto origin = [&](const Button& button) {
      return button.TransformToVisual(surface.root).TransformPoint({0, 0});
    };
    auto tile = [&](unsigned n) {
      return controls.buttons.at(L"Essential Site " + std::to_wstring(n));
    };
    const auto first = origin(tile(1));
    const auto heading = controls.buttons.at(L"Work");
    const auto top = origin(heading).Y;
    Require(top + heading.ActualHeight() <=
                origin(controls.buttons.at(L"Pinned")).Y,
            "heading overlaps pinned tab");
    for (unsigned i = 1; i <= count; ++i) {
      const auto point = origin(tile(i));
      Require(point.Y + tile(i).ActualHeight() <= top, "tile below heading");
      if (i == 5) {
        Require(
            point.X == first.X && point.Y > first.Y + tile(1).ActualHeight(),
            "fifth tile did not wrap");
      } else if (i > 1) {
        const auto previous = tile(i - 1);
        Require(point.Y == first.Y &&
                    point.X > origin(previous).X + previous.ActualWidth(),
                "incorrect first row");
      }
    }
    if (!stale) {
      headingTop = top;
      tileWidth = tile(1).ActualWidth();
      stale = tile(5);
      pending = true;
      Click(stale);
      Later(&Probe::Shrink);
    } else {
      Require(top < headingTop && tile(1).ActualWidth() > tileWidth,
              "tiles did not reflow");
      Click(stale);
      Later(&Probe::Close);
    }
  }

  void Shrink() {
    Require(!pending, "missing Essentials action");
    phase = "shrink";
    surface.Snapshot(phase);
    Later(&Probe::Verify);
  }

  void Close() {
    phase = "close";
    surface.Snapshot(phase);
    Later(&Probe::FinishProbe);
  }

  void FinishProbe() {
    surface.root.UpdateLayout();
    Controls controls;
    controls.Read(surface.root);
    Require(controls.buttons.empty(), "sidebar survived close");
    stale = nullptr;
    panel.Children().Clear();
    surface.Dispose();
    Shutdown();
  }
};
}  // namespace

int wmain(int argc, wchar_t**) {
  Require(argc == 1, "unexpected Essentials arguments");
  RunHidden<Probe>();
  std::fputs("PASS: hidden WinUI Essentials\n", stderr);
  return 0;
}
