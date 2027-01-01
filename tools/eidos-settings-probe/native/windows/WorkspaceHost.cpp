#include "WinFixture.h"
#include "../WorkspaceProbe.h"

namespace {
using AX = xaml::Automation::AutomationProperties;
using Button = controls::Button;
constexpr auto heading = L"space-pins-disclosure";
constexpr auto downloads = L"sidebar.downloads";
constexpr auto archive = L"library.archived";
constexpr auto spaces = L"library.spaces";
constexpr auto back = L"library.back";
constexpr auto draft =
    L"Spaces-AAAAAAAA-BBBB-CCCC-DDDD-000000000001-tab-"
    L"AAAAAAAA-BBBB-CCCC-DDDD-000000000002";

// Read projected labels, including content inside unrealized scroll templates.
unsigned CountText(const xaml::DependencyObject& node, const wchar_t* text) {
  if (auto label = node.try_as<controls::TextBlock>())
    return label.Text() == text ? 1u : 0u;
  if (auto scroll = node.try_as<controls::ScrollViewer>())
    return CountText(scroll.Content().as<controls::Canvas>(), text);
  if (auto button = node.try_as<Button>()) {
    auto content = button.Content();
    if (content) {
      if (auto canvas = content.try_as<controls::Canvas>())
        return CountText(canvas, text);
    }
    return 0;
  }
  // Exclude native implementation details such as the search field's own
  // scroller.
  if (node.try_as<controls::Control>())
    return 0;
  using Tree = xaml::Media::VisualTreeHelper;
  unsigned count = 0;
  for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
    count += CountText(Tree::GetChild(node, i), text);
  return count;
}

struct Probe : HiddenHost<Probe> {
  FindRoot surface;
  std::string_view pending;
  Button entry{nullptr}, rail{nullptr}, exitButton{nullptr}, tab{nullptr};

  void Mount() {
    auto* app = aven_workspace_probe_create(2);
    Require(app != nullptr, "missing workspace factory");
    surface.Attach(panel, app, this, [](void* context, EidosBytes payload) {
      auto& probe = *static_cast<Probe*>(context);
      Require(!probe.pending.empty() && payload.data &&
                  std::string_view(reinterpret_cast<const char*>(payload.data),
                                   payload.len) == probe.pending,
              "unexpected workspace marker");
      probe.pending = {};
    });
    Check(eidos_windows_host_resize(surface.host, 1080, 670));
  }

  void VerifyRows(unsigned count) const {
    Require(CountText(surface.root, L"Interrupted.zip") == count &&
                CountText(surface.root, L"Example.txt") == count,
            "unexpected workspace transfer rows");
  }

  // A low-priority turn can precede Loaded or template realization. The
  // shared fixture watchdog bounds the wait, including missing controls.
  bool Await(const wchar_t* id, void (Probe::*step)()) {
    surface.root.UpdateLayout();
    xaml::DependencyObject target{nullptr};
    Find(surface.root, id, target);
    if (target && target.as<Button>().IsLoaded())
      return false;
    Later(step);
    return true;
  }

  Button Ready(const wchar_t* id) const {
    auto button = surface.Control<Button>(id);
    Require(button.IsLoaded() && button.IsEnabled() &&
                button.Visibility() == xaml::Visibility::Visible,
            "workspace button unavailable");
    return button;
  }

  void Invoke(const wchar_t* id,
              std::string_view marker,
              void (Probe::*next)()) {
    Require(pending.empty(), "previous marker missing");
    pending = marker;
    surface.Click(id);
    Require(!pending.empty(), "expected deferred workspace intent");
    Later(next);
  }

  void Exercise() {
    phase = "Work disclosure";
    if (Await(heading, &Probe::Exercise) || Await(downloads, &Probe::Exercise))
      return;
    auto work = Ready(heading);
    Require(AX::GetName(work) == L"Work" &&
                AX::GetHelpText(work) == L"Hide pinned tabs",
            "wrong Work disclosure");
    entry = Ready(downloads);
    VerifyRows(0);
    Invoke(heading, "collapse", &Probe::Show);
  }

  void Show() {
    phase = "recent hover";
    Require(pending.empty() && !surface.Control<Button>(heading).IsEnabled(),
            "disclosure was not consumed");
    surface.Snapshot("show-recent");
    surface.root.UpdateLayout();
    Later(&Probe::Hide);
  }

  void Hide() {
    phase = "recent leave";
    VerifyRows(1);
    surface.Snapshot("hide-recent");
    Later(&Probe::Flyout);
  }

  void Flyout() {
    phase = "Downloads flyout";
    VerifyRows(0);
    Require(Ready(downloads) == entry && AX::GetName(entry) == L"Downloads",
            "Downloads trigger changed");
    Invoke(downloads, "flyout", &Probe::Open);
  }

  void Open() {
    phase = "Library handoff";
    Require(pending.empty(), "missing flyout marker");
    VerifyRows(1);
    pending = "downloads";
    surface.Snapshot("open-downloads-library");
    surface.root.UpdateLayout();
    Later(&Probe::Archive);
  }

  void Archive() {
    phase = "Library Downloads";
    Require(pending.empty(), "missing downloads marker");
    if (Await(spaces, &Probe::Archive) || Await(back, &Probe::Archive) ||
        Await(archive, &Probe::Archive) ||
        Await(L"library.downloads", &Probe::Archive))
      return;
    VerifyRows(1);
    rail = Ready(spaces);
    exitButton = Ready(back);
    Require(AX::GetItemStatus(Ready(L"library.downloads")) == L"Selected",
            "Downloads not selected");
    Invoke(archive, "archive", &Probe::Spaces);
  }

  void Spaces() {
    phase = "Archived Tabs";
    VerifyRows(0);
    Require(CountText(surface.root, L"\u6771\u4EAC") == 1 &&
                AX::GetItemStatus(Ready(archive)) == L"Selected" &&
                Ready(spaces) == rail && Ready(back) == exitButton,
            "wrong archive content or replaced rail");
    Invoke(spaces, "spaces", &Probe::Back);
  }

  void Back() {
    phase = "Manage Spaces";
    if (Await(draft, &Probe::Back))
      return;
    Require(Ready(spaces) == rail && AX::GetItemStatus(rail) == L"Selected" &&
                Ready(back) == exitButton &&
                CountText(surface.root, L"\u6771\u4EAC") == 0,
            "wrong Spaces selection or replaced rail");
    tab = Ready(draft);
    Require(AX::GetName(tab) == L"Tab Draft in Work", "wrong Work tab");
    Invoke(back, "back", &Probe::Replay);
  }

  void Replay() {
    phase = "retired workspace targets";
    if (Await(downloads, &Probe::Replay) || Await(heading, &Probe::Replay))
      return;
    Require(pending.empty() && Ready(downloads) != entry,
            "browser opening did not change");
    // No marker is expected during replay or the subsequent dispatcher turn.
    using Peer = xaml::Automation::Peers::ButtonAutomationPeer;
    Peer(entry).Invoke();
    Peer(tab).Invoke();
    Later(&Probe::Done);
  }

  void Done() {
    Require(pending.empty() && Ready(downloads) != entry,
            "retired control navigated");
    Ready(heading);
    VerifyRows(0);
    tab = rail = exitButton = entry = nullptr;
    panel.Children().Clear();
    surface.Dispose();
    Shutdown();
  }
};
}  // namespace

int wmain() {
  RunHidden<Probe>();
  std::fputs(
      "PASS: WinUI workspace disclosure, recent downloads, Library and retired "
      "controls\n",
      stderr);
  return 0;
}
