#include "WinFixture.h"
#include "../AboutProbe.h"

#include <vector>

namespace {
using Label = controls::TextBlock;
using Button = controls::Button;
constexpr std::string_view owner = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
constexpr auto release = L"Aven 1.2.3\nChromium 155.1\nWindows ARM64";
constexpr auto preview =
    L"Aven Development preview\nChromium 155.1\nWindows x64";
constexpr auto copyrightText =
    L"Copyright \u00A9 2026 Quiddance, LLC. All rights reserved.";

struct Block {
  std::vector<Label> labels;
  Button copy{nullptr};

  void Collect(const xaml::DependencyObject& node) {
    if (auto button = node.try_as<Button>()) {
      Require(!copy && labels.size() == 1, "unexpected button order");
      copy = button;
      return;
    }
    if (auto label = node.try_as<Label>()) {
      labels.push_back(label);
      return;
    }
    using Tree = xaml::Media::VisualTreeHelper;
    for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
      Collect(Tree::GetChild(node, i));
  }

  void CheckVersion(const wchar_t* expected) const {
    Require(labels.size() == 3 && copy, "incomplete About block");
    for (auto label : labels) {
      Require(label.IsTextSelectionEnabled() && label.IsTabStop() &&
                  label.SelectedText().empty() && label.FontSize() == 15 &&
                  label.Visibility() == xaml::Visibility::Visible,
              "unexpected selectable text properties");
    }
    Require(labels[0].Text() == expected &&
                labels[0].TextAlignment() == xaml::TextAlignment::Center,
            "wrong version lines or alignment");
    Require(labels[1].Text().empty(), "unexpected copy status");
    Require(labels[2].Text() == copyrightText &&
                labels[2].TextAlignment() == xaml::TextAlignment::Left,
            "wrong copyright or alignment");
    // Inspect only. Invoking this control would request a real system copy.
    Require(copy.IsEnabled() &&
                copy.Visibility() == xaml::Visibility::Visible &&
                winrt::unbox_value<winrt::hstring>(copy.Content()) ==
                    L"Copy version information",
            "unexpected Copy button");
  }
};

struct Probe : HiddenHost<Probe> {
  FindRoot surface;
  Block first;

  Block Read() {
    Block block;
    block.Collect(surface.root);
    return block;
  }

  void Empty() {
    auto block = Read();
    Require(block.labels.empty() && !block.copy, "stale About controls");
  }

  void Mount() {
    auto* app = aven_about_probe_create(
        {reinterpret_cast<const uint8_t*>(owner.data()), owner.size()}, 2);
    Require(app, "missing About factory");
    surface.Attach(panel, app, this, [](void*, EidosBytes) {
      Finish(1, "unexpected About intent");
    });
    Check(eidos_windows_host_resize(surface.host, 560, 500));
    Empty();
  }

  void Exercise() {
    phase = "About release";
    Empty();
    surface.Snapshot("1");
    first = Read();
    first.CheckVersion(release);
    Later(&Probe::Replace);
  }

  void Replace() {
    phase = "About preview";
    first.CheckVersion(release);
    surface.Snapshot("2");
    auto second = Read();
    second.CheckVersion(preview);
    Require(first.copy != second.copy, "retargeted Copy button");
    for (auto old : first.labels)
      for (auto current : second.labels)
        Require(old != current, "retargeted selectable text");
    Later(&Probe::Clear);
  }

  void Clear() {
    phase = "About clear";
    Read().CheckVersion(preview);
    surface.Snapshot("");
    Empty();
    Later(&Probe::Done);
  }

  void Done() {
    Empty();
    panel.Children().Clear();
    surface.Dispose();
    Shutdown();
  }
};
}  // namespace

int wmain() {
  RunHidden<Probe>();
  std::fputs("PASS: WinUI selectable About version, replacement and clear\n",
             stderr);
  return 0;
}
