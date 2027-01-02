#include "WinFixture.h"
#include "../EssentialsProbe.h"

#include <map>
#include <vector>
#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>
#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Windows.UI.Text.h>

namespace {
using AX = xaml::Automation::AutomationProperties;
using Button = controls::Button;
using Tree = xaml::Media::VisualTreeHelper;

struct Probe : HiddenHost<Probe> {
  FindRoot surface;
  Button firstTile{nullptr}, secondTile{nullptr};
  Button stale{nullptr};
  std::string_view pending;
  using Tab = std::pair<Button, controls::TextBlock>;
  std::vector<Tab> tabs;
  float headingTop{};
  double tileWidth{};

  void Mount() {
    auto* app = aven_essentials_probe_create(2);
    Require(app != nullptr, "missing Essentials factory");
    surface.Attach(panel, app, this, [](void* context, EidosBytes payload) {
      auto& probe = *static_cast<Probe*>(context);
      Require(!probe.pending.empty() && payload.data &&
                  std::string_view(reinterpret_cast<const char*>(payload.data),
                                   payload.len) == probe.pending,
              "unexpected Essentials action");
      probe.pending = {};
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

  struct Face {
    controls::Image image{nullptr};
    std::vector<controls::TextBlock> labels;

    void Read(const xaml::DependencyObject& node) {
      if (auto view = node.try_as<controls::Image>()) {
        Require(!image, "duplicate Essential image");
        image = view;
      }
      if (auto text = node.try_as<controls::TextBlock>();
          text && !text.Text().empty()) {
        labels.push_back(text);
      }
      for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
        Read(Tree::GetChild(node, i));
    }
  };

  bool VerifyFace(const Button& button, unsigned site) const {
    Face face;
    face.Read(button);
    const bool favicon = site == (stale ? 1u : 5u);
    const std::wstring expected =
        favicon ? (stale ? L"3" : L"10")
                : (site == 1 ? L"\uF0F0" : L"Site " + std::to_wstring(site));
    Require(bool(face.image) == favicon, "wrong Essential image owner");
    if (favicon) {
      if (!face.image.Source())
        return false;
      // Source can be set before Ready removes the temporary globe.
      if (face.labels.size() == 2) {
        const auto a = face.labels[0].Text();
        const auto b = face.labels[1].Text();
        if ((a == L"\uF0F0" && b == expected.c_str()) ||
            (b == L"\uF0F0" && a == expected.c_str()))
          return false;
      }
    }
    Require(face.labels.size() == 1 &&
                face.labels.front().Text() == expected.c_str(),
            "incorrect Essential badge or fallback");
    Visible(face.labels.front());
    if (!favicon)
      return true;
    Visible(face.image);
    auto bitmap =
        face.image.Source().try_as<xaml::Media::Imaging::WriteableBitmap>();
    Require(face.image.ActualWidth() == 24 && face.image.ActualHeight() == 24 &&
                bitmap && bitmap.PixelWidth() == 1 && bitmap.PixelHeight() == 1,
            "incorrect Essential bitmap");
    auto buffer = bitmap.PixelBuffer();
    const auto* bgra = buffer.data();
    Require(buffer.Capacity() >= 4 && bgra && bgra[0] == 233 &&
                bgra[1] == 109 && bgra[2] == 41 && bgra[3] == 255,
            "incorrect Essential pixel");
    return true;
  }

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
      if (!VerifyFace(tile(i), i)) {
        Later(&Probe::Verify);
        return;
      }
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
      firstTile = tile(1);
      secondTile = tile(2);
      headingTop = top;
      tileWidth = tile(1).ActualWidth();
      stale = tile(5);
      pending = "activate:5";
      Click(stale);
      Later(&Probe::Shrink);
    } else {
      Require(firstTile == tile(1) && secondTile == tile(2),
              "surviving tiles replaced");
      Require(top < headingTop && tile(1).ActualWidth() > tileWidth,
              "tiles did not reflow");
      Click(stale);
      Later(&Probe::ShowTabs);
    }
  }

  void Shrink() {
    Require(pending.empty(), "missing Essentials action");
    phase = "shrink";
    surface.Snapshot(phase);
    Later(&Probe::Verify);
  }

  void ShowTabs() {
    phase = "tabs";
    surface.Snapshot(phase);
    Later(&Probe::VerifyTabs);
  }

  void RefreshTabs() {
    Require(pending.empty(), "missing Inbox action");
    phase = "refresh";
    surface.Snapshot(phase);
    Later(&Probe::VerifyTabs);
  }

  void VerifyTabs() {
    surface.root.UpdateLayout();
    Controls tree;
    tree.Read(surface.root);
    for (const auto& entry : tree.buttons) {
      if (!entry.second.IsLoaded()) {
        Later(&Probe::VerifyTabs);
        return;
      }
    }
    auto row = [&](const wchar_t* title, const wchar_t* name,
                   bool active = false) {
      const auto button = tree.buttons.at(name);
      Visible(button);
      Require(button.IsEnabled(), "disabled regular tab");
      Face face;
      face.Read(button);
      controls::TextBlock glyph{nullptr}, text{nullptr};
      for (const auto& label : face.labels) {
        if (label.Visibility() == xaml::Visibility::Collapsed)
          continue;
        Visible(label);
        if (label.Text() == L"\uF0F0" && !glyph)
          glyph = label;
        else if (label.Text() == title && !text)
          text = label;
        else
          Require(false, "unexpected visible regular tab status");
      }
      Require(glyph && text && !face.image,
              "missing regular tab globe or title");
      const auto left = glyph.TransformToVisual(button).TransformPoint({0, 0});
      const auto right = text.TransformToVisual(button).TransformPoint({0, 0});
      Require(left.X >= 0 && left.X + glyph.ActualWidth() <= right.X &&
                  right.X < button.ActualWidth(),
              "misplaced regular tab title");
      Require(button.ActualHeight() == 37 && right.X == 37 &&
                  text.FontSize() == 13 &&
                  text.FontWeight().Weight == (active ? 500 : 400),
              "incorrect regular title layout or weight");
      return Tab{button, text};
    };
    const bool refreshed = !tabs.empty();
    const std::vector<Tab> current{
        row(L"Notes", refreshed ? L"Notes" : L"Notes, Active", !refreshed),
        refreshed ? row(L"Updated", L"Updated, Active, in tab selection", true)
                  : row(L"Inbox", L"Inbox, In tab selection"),
        row(L"Tasks", L"Tasks, In tab selection")};
    if (refreshed) {
      Require(current == tabs, "regular tab controls replaced on refresh");
      pending = "activate:notes";
      Click(current[0].first);
      Later(&Probe::Close);
    } else {
      tabs = current;
      pending = "activate:inbox";
      Click(current[1].first);
      Later(&Probe::RefreshTabs);
    }
  }

  void Close() {
    Require(pending.empty(), "missing Notes action");
    phase = "close";
    surface.Snapshot(phase);
    Later(&Probe::FinishProbe);
  }

  void FinishProbe() {
    surface.root.UpdateLayout();
    Controls controls;
    controls.Read(surface.root);
    Require(controls.buttons.empty(), "sidebar survived close");
    tabs.clear();
    firstTile = nullptr;
    secondTile = nullptr;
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
