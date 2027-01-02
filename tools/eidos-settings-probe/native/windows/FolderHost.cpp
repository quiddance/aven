#include "WinFixture.h"
#include "../FolderProbe.h"

namespace {
using AX = xaml::Automation::AutomationProperties;
using Button = controls::Button;
using Field = controls::TextBox;
using Label = controls::TextBlock;
using Tree = xaml::Media::VisualTreeHelper;

struct Preview {
  Field field{nullptr};
  Label empty{nullptr};
  Button first{nullptr};
  Button second{nullptr};

  void Read(const xaml::DependencyObject& node) {
    if (auto input = node.try_as<Field>()) {
      Require(!field && AX::GetName(input) == L"Search Work" &&
                  input.PlaceholderText() == L"Search Work\u2026",
              "unexpected folder field");
      field = input;
      return;
    }
    if (auto button = node.try_as<Button>()) {
      const auto name = AX::GetName(button);
      if (name == L"Notes, First") {
        Require(!first && AX::GetItemStatus(button) == L"Selected",
                "unexpected selected folder row");
        first = button;
      } else {
        Require(!second && name == L"Notes, Second" &&
                    AX::GetItemStatus(button).empty(),
                "unexpected second folder row");
        second = button;
      }
      return;
    }
    if (auto label = node.try_as<Label>();
        label && label.Text() == L"No matching tabs") {
      Require(!empty, "duplicate folder status");
      empty = label;
      return;
    }
    // Skip the scroll template and inspect the actual rows even after an edit.
    if (auto scroll = node.try_as<controls::ScrollViewer>()) {
      if (auto content = scroll.Content())
        Read(content.as<xaml::DependencyObject>());
      return;
    }
    for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
      Read(Tree::GetChild(node, i));
  }
};

struct Probe : HiddenHost<Probe> {
  FindRoot surface;
  Field editor{nullptr};
  Button previous{nullptr};
  Button current{nullptr};
  unsigned step{};
  std::string_view pending;

  void Mount() {
    auto* app = aven_folder_probe_create(2);
    Require(app != nullptr, "missing folder factory");
    surface.Attach(panel, app, this, [](void* context, EidosBytes payload) {
      auto& probe = *static_cast<Probe*>(context);
      Require(!probe.pending.empty() && payload.data &&
                  std::string_view(reinterpret_cast<const char*>(payload.data),
                                   payload.len) == probe.pending,
              "unexpected folder marker");
      probe.pending = {};
    });
    Check(eidos_windows_host_resize(surface.host, 240, 300));
  }

  Preview Read() const {
    surface.root.UpdateLayout();
    Preview preview;
    preview.Read(surface.root);
    return preview;
  }

  void Exercise() {
    Require(pending.empty(), "missing folder marker");
    constexpr const char* frames[] = {"initial", "empty", "reset", "close"};
    Require(step < 4, "unexpected folder step");
    if (step) {
      const auto preview = Read();
      Require(!preview.first && !preview.second && !preview.empty &&
                  (step == 3 ? !preview.field : preview.field == editor),
              "stale folder controls");
    }
    phase = frames[step++];
    surface.Snapshot(phase);
    Later(&Probe::Verify);
  }

  static void Click(const Button& button) {
    unsigned clicks = 0;
    auto revoke = button.Click(
        winrt::auto_revoke, [&clicks](auto const&, auto const&) { ++clicks; });
    xaml::Automation::Peers::ButtonAutomationPeer(button).Invoke();
    Require(clicks == 1, "expected one native folder click");
  }

  void Visible(const xaml::FrameworkElement& target) const {
    Require(target.ActualWidth() > 0 && target.ActualHeight() > 0,
            "collapsed folder control");
    for (xaml::DependencyObject node = target; node;
         node = Tree::GetParent(node)) {
      if (auto view = node.try_as<xaml::UIElement>())
        Require(view.Visibility() == xaml::Visibility::Visible,
                "hidden folder control");
      if (node == surface.root)
        return;
    }
    Require(false, "detached folder control");
  }

  void CheckLabels(const xaml::DependencyObject& node,
                   const wchar_t* detail,
                   unsigned& count) const {
    if (auto label = node.try_as<Label>(); label && !label.Text().empty()) {
      Visible(label);
      Require(count < 2 && label.Text() == (count == 0 ? L"Notes" : detail),
              "unexpected folder row text");
      ++count;
      return;
    }
    for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
      CheckLabels(Tree::GetChild(node, i), detail, count);
  }

  float RowTop(const Button& row, const wchar_t* detail) const {
    Visible(row);
    unsigned count = 0;
    CheckLabels(row, detail, count);
    Require(count == 2, "missing folder row text");
    return row.TransformToVisual(surface.root).TransformPoint({0, 0}).Y;
  }

  void Verify() {
    const auto p = Read();
    if (step == 4) {
      Require(!p.field && !p.first && !p.second && !p.empty,
              "folder survived close");
      current = nullptr;
      previous = nullptr;
      editor = nullptr;
      panel.Children().Clear();
      surface.Dispose();
      Shutdown();
      return;
    }
    if (!p.field || !p.field.IsLoaded() || (p.first && !p.first.IsLoaded()) ||
        (p.second && !p.second.IsLoaded()) ||
        (p.empty && !p.empty.IsLoaded())) {
      Later(&Probe::Verify);
      return;
    }
    if (step == 1)
      editor = p.field;
    Visible(p.field);
    Require(editor == p.field && editor.IsEnabled() && !editor.IsReadOnly() &&
                editor.Text() == (step == 2 ? L"x" : L""),
            "folder field replaced or draft lost");
    if (step == 2) {
      Require(!p.first && !p.second && p.empty, "wrong folder search results");
      Visible(p.empty);
      pending = "edit:2";
      editor.Text(L"");
    } else {
      Require(!p.empty && p.first && p.second && p.first.IsEnabled() &&
                  p.second.IsEnabled(),
              "missing folder results");
      Require(RowTop(p.first, L"First") < RowTop(p.second, L"Second"),
              "reversed folder results");
      if (step == 3) {
        current = p.second;
        Require(previous != current, "reused stale folder row");
        // Give the retired row a dispatch turn with no expected marker.
        Click(previous);
        Later(&Probe::Open);
        return;
      }
      previous = p.second;
      pending = "edit:1";
      editor.Text(L"x");
    }
    Later(&Probe::Exercise);
  }

  void Open() {
    Require(Read().second == current && current.IsEnabled(),
            "lost current folder row");
    pending = "open:1";
    Click(current);
    Require(!pending.empty(), "expected deferred folder action");
    Later(&Probe::Replay);
  }

  void Replay() {
    Require(pending.empty() && !Read().field, "folder action not consumed");
    Click(current);
    Later(&Probe::Exercise);
  }
};
}  // namespace

int wmain(int argc, wchar_t**) {
  Require(argc == 1, "unexpected folder arguments");
  RunHidden<Probe>();
  std::fputs("PASS: hidden WinUI Folder Preview\n", stderr);
  return 0;
}
