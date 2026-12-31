#include "WinFixture.h"
#include "../RevealProbe.h"

#include <winrt/Microsoft.UI.Xaml.Input.h>

namespace {
using Text = controls::TextBlock;
using Viewer = controls::ScrollViewer;
constexpr std::string_view owner = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
constexpr std::string_view session = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";

EidosBytes Bytes(std::string_view text) {
  return {reinterpret_cast<const uint8_t*>(text.data()), text.size()};
}

struct Pane {
  Viewer viewer{nullptr};
  Text startup{nullptr};
  Text switcher{nullptr};
  unsigned switches = 0;
  unsigned menus = 0;

  void Read(const xaml::DependencyObject& node) {
    if (auto scroll = node.try_as<Viewer>()) {
      Require(!viewer, "multiple scroll viewers");
      viewer = scroll;
      Read(scroll.Content().as<controls::Canvas>());
      return;
    }
    if (node.try_as<controls::ToggleSwitch>()) {
      ++switches;
      return;
    }
    if (node.try_as<controls::ComboBox>()) {
      ++menus;
      return;
    }
    if (auto label = node.try_as<Text>()) {
      if (label.Text() == L"Startup" || label.Text() == L"Tab switcher") {
        Text& heading = label.Text() == L"Startup" ? startup : switcher;
        Require(!heading &&
                    static_cast<int>(
                        xaml::Automation::AutomationProperties::GetHeadingLevel(
                            label)) == 2,
                "duplicate or incorrect heading");
        heading = label;
      }
      return;
    }
    using Tree = xaml::Media::VisualTreeHelper;
    for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
      Read(Tree::GetChild(node, i));
  }

  void Blank() const {
    Require(!startup && !switcher && !menus && !switches,
            "mounted preference groups");
  }

  void Verify(bool at_top) const {
    Require(viewer && startup && switcher && menus == 3 && switches == 2,
            "missing preference groups");
    Require(viewer.IsLoaded() && viewer.ViewportHeight() > 0 &&
                viewer.ScrollableHeight() > 0,
            "missing scroll extent");
    double offset = viewer.VerticalOffset();
    auto content = viewer.Content().as<xaml::UIElement>();
    auto top = [&](const Text& heading) {
      Require(heading.IsLoaded() &&
                  heading.Visibility() == xaml::Visibility::Visible &&
                  heading.ActualHeight() > 0 && heading.ActualWidth() > 0,
              "heading not laid out");
      return heading.TransformToVisual(content).TransformPoint({0, 0}).Y;
    };
    double first = top(startup);
    double second = top(switcher);
    double height = viewer.ViewportHeight();
    Require(first >= 0 && first + startup.ActualHeight() <= height &&
                second >= height,
            "headings not separated by viewport");
    if (at_top) {
      Require(offset == 0, "unexpected scroll from top");
    } else {
      Require(offset > 0 && second >= offset &&
                  second + switcher.ActualHeight() <= offset + height,
              "Tab switcher not fully visible");
    }
  }
};

struct Probe : HiddenHost<Probe> {
  FindRoot surface;
  Viewer viewer{nullptr};
  Text original{nullptr};
  xaml::DependencyObject focus{nullptr};
  Viewer::ViewChanged_revoker manual;
  unsigned step = 0;

  void Mount() {
    auto* app = aven_reveal_probe_create(Bytes(owner), Bytes(session));
    Require(app != nullptr, "missing reveal factory");
    surface.Attach(panel, app, this, [](void*, EidosBytes) {
      Require(false, "unexpected preference edit");
    });
    Check(eidos_windows_host_resize(surface.host, 480, 300));
    Pane pane;
    pane.Read(surface.root);
    pane.Blank();
    viewer = pane.viewer;
    Require(viewer != nullptr, "missing initial scroll");
  }

  xaml::DependencyObject Focus() const {
    auto root = surface.root.XamlRoot();
    Require(root != nullptr, "missing XamlRoot");
    return xaml::Input::FocusManager::GetFocusedElement(root)
        .try_as<xaml::DependencyObject>();
  }

  void Exercise() {
    if (!step)
      focus = Focus();
    Require(focus == Focus(), "focus changed before request");
    std::fprintf(stderr, "step=%u\n", ++step);
    surface.Snapshot(step == 7 ? "" : std::to_string(step));
    surface.root.UpdateLayout();
    Later(&Probe::Settle);
  }

  void Settle() {
    surface.root.UpdateLayout();
    Later(&Probe::Verify);
  }

  void Verify() {
    Require(focus == Focus(), "focus changed during reveal");
    Pane pane;
    pane.Read(surface.root);
    if (step == 7) {
      Require(viewer == pane.viewer, "scroll removed on clear");
      pane.Blank();
      panel.Children().Clear();
      surface.Dispose();
      Shutdown();
      return;
    }
    Require(viewer == pane.viewer, "scroll viewer replaced");
    pane.Verify(step != 2 && step != 5);
    if (step == 1)
      original = pane.switcher;
    Require((original == pane.switcher) == (step < 4),
            "wrong heading lifetime");
    if (step == 2) {
      manual = viewer.ViewChanged(
          winrt::auto_revoke, [this](auto const&, auto const& event) {
            if (!event.IsIntermediate() && viewer.VerticalOffset() == 0) {
              manual.revoke();
              Later(&Probe::Manual);
            }
          });
      Require(viewer.ChangeView(
                  nullptr,
                  winrt::box_value(0.0)
                      .as<winrt::Windows::Foundation::IReference<double>>(),
                  nullptr, true),
              "manual scroll rejected");
      return;
    }
    Later(&Probe::Exercise);
  }

  void Manual() {
    Require(viewer.VerticalOffset() == 0, "manual scroll failed");
    Later(&Probe::Exercise);
  }
};
}  // namespace

int wmain() {
  RunHidden<Probe>();
  std::fputs("PASS: WinUI heading reveal, replay and clear\n", stderr);
  return 0;
}
