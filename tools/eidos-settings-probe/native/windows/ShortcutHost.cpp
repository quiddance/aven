#include "WinFixture.h"
#include "../ShortcutProbe.h"

namespace {
using AX = xaml::Automation::AutomationProperties;
using Button = controls::Button;
using Peer = xaml::Automation::Peers::ButtonAutomationPeer;

constexpr auto assigned = L"Shortcut: New Tab\u2026, Ctrl+T";
constexpr auto unassigned = L"Shortcut: New Tab\u2026, unassigned";
constexpr auto reset = L"Reset New Tab\u2026";
constexpr auto disable = L"Disable New Tab\u2026";
constexpr auto resetAll = L"Reset all shortcuts";

// Match the native names exposed by Settings. Inspect
// scroll content directly so an unrealized template cannot hide retired rows.
void Locate(const xaml::DependencyObject& node,
            const wchar_t* name,
            Button& found) {
  if (auto button = node.try_as<Button>()) {
    if (AX::GetName(button) == name) {
      Require(!found, "duplicate Shortcuts button");
      found = button;
    }
    return;
  }
  if (auto scroll = node.try_as<controls::ScrollViewer>()) {
    if (auto content = scroll.Content())
      Locate(content.as<xaml::DependencyObject>(), name, found);
    return;
  }
  using Tree = xaml::Media::VisualTreeHelper;
  for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
    Locate(Tree::GetChild(node, i), name, found);
}

struct Probe : HiddenHost<Probe> {
  FindRoot surface;
  std::string_view pending;
  unsigned step = 0;
  Button previous{nullptr};

  void Mount() {
    auto* app = aven_shortcuts_probe_create(2);
    Require(app != nullptr, "missing Shortcuts factory");
    surface.Attach(panel, app, this, [](void* context, EidosBytes payload) {
      auto& probe = *static_cast<Probe*>(context);
      Require(!probe.pending.empty() && payload.data &&
                  std::string_view(reinterpret_cast<const char*>(payload.data),
                                   payload.len) == probe.pending,
              "unexpected Shortcuts marker");
      probe.pending = {};
    });
    Check(eidos_windows_host_resize(surface.host, 880, 720));
  }

  Button Named(const wchar_t* name) const {
    Button result{nullptr};
    Locate(surface.root, name, result);
    return result;
  }

  void Exercise() {
    Require(pending.empty(), "missing Shortcuts marker");
    constexpr const char* frames[] = {"1", "2", "3", "4", "5", "6"};
    Require(step < 6, "unexpected Shortcuts step");
    phase = frames[step++];
    surface.Snapshot(phase);
    Later(&Probe::Verify);
  }

  void RequireVisible(const Button& button) const {
    using Tree = xaml::Media::VisualTreeHelper;
    for (xaml::DependencyObject node = button; node;
         node = Tree::GetParent(node)) {
      if (auto element = node.try_as<xaml::UIElement>())
        Require(element.Visibility() == xaml::Visibility::Visible,
                "hidden Shortcuts control");
      if (node == surface.root)
        return;
    }
    Require(false, "detached Shortcuts control");
  }

  static void ClickOnce(const Button& button) {
    unsigned clicks = 0;
    auto revoke = button.Click(
        winrt::auto_revoke, [&clicks](auto const&, auto const&) { ++clicks; });
    Peer(button).Invoke();
    Require(clicks == 1, "expected one native click");
  }

  void Invoke(const Button& button, std::string_view marker) {
    Require(button.IsEnabled(), "Shortcuts target unavailable");
    pending = marker;
    ClickOnce(button);
    Require(!pending.empty(), "expected deferred Shortcuts intent");
    Later(&Probe::Exercise);
  }

  void Verify() {
    surface.root.UpdateLayout();
    const auto general = Named(L"General");
    const auto shortcuts = Named(L"Shortcuts");
    // Loaded can follow the first low-priority turn. The fixture watchdog
    // bounds retries without invoking a second snapshot.
    if (!general || !shortcuts || !general.IsLoaded() ||
        !shortcuts.IsLoaded()) {
      Later(&Probe::Verify);
      return;
    }
    RequireVisible(general);
    RequireVisible(shortcuts);
    const bool retired = step == 6;
    Require(AX::GetItemStatus(general) == (retired ? L"Selected" : L"") &&
                AX::GetItemStatus(shortcuts) == (retired ? L"" : L"Selected"),
            "wrong Settings selection");
    if (retired) {
      Require(!Named(assigned) && !Named(unassigned) && !Named(reset) &&
                  !Named(disable) && !Named(resetAll),
              "Shortcuts controls survived General");
      // The last record button was never consumed. Invoking the detached
      // peer must produce no marker, even on the next dispatcher turn.
      ClickOnce(previous);
      Later(&Probe::Done);
      return;
    }

    const auto record = Named(step == 3 ? unassigned : assigned);
    const auto restore = Named(reset);
    const auto remove = Named(disable);
    const auto all = Named(resetAll);
    for (const auto& button : {record, restore, remove, all}) {
      if (!button || !button.IsLoaded()) {
        Later(&Probe::Verify);
        return;
      }
      RequireVisible(button);
    }
    Require(record != previous && record.IsEnabled() && remove.IsEnabled() &&
                !Named(step == 3 ? assigned : unassigned),
            "incorrect or reused Shortcut binding");
    previous = record;
    switch (step) {
      case 1:
        Require(!restore.IsEnabled(), "default binding can be reset");
        Invoke(record, "record");
        break;
      case 2:
        Invoke(remove, "disable");
        break;
      case 3:
        Invoke(restore, "reset");
        break;
      case 4:
        Invoke(all, "confirm");
        break;
      case 5:
        Invoke(general, "general");
        break;
    }
  }

  void Done() {
    const auto general = Named(L"General");
    Require(
        pending.empty() && general && AX::GetItemStatus(general) == L"Selected",
        "retired shortcut changed Settings");
    previous = nullptr;
    panel.Children().Clear();
    surface.Dispose();
    Shutdown();
  }
};
}  // namespace

int wmain() {
  RunHidden<Probe>();
  std::fputs("PASS: WinUI Shortcuts\n", stderr);
  return 0;
}
