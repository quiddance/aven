#include "WinFixture.h"
#include "../DesktopProbe.h"
#include "DesktopFrames.h"

#include <deque>

namespace {
using Button = controls::Button;

void Locate(const xaml::DependencyObject& node,
            const wchar_t* name,
            Button& found) {
  if (auto button = node.try_as<Button>()) {
    if (xaml::Automation::AutomationProperties::GetName(button) == name) {
      Require(!found, "duplicate action in desktop root");
      found = button;
    }
    return;
  }
  using Tree = xaml::Media::VisualTreeHelper;
  for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
    Locate(Tree::GetChild(node, i), name, found);
}

struct Pending {
  unsigned revision;
  std::string_view bytes;
};

struct Desktop : FindRoot {
  unsigned revision{}, accepted{}, stale{};
  std::deque<Pending> queue;

  void Mount(const controls::StackPanel& panel, std::string_view owner) {
    auto* app = aven_desktop_probe_create(
        {reinterpret_cast<const uint8_t*>(owner.data()), owner.size()});
    Require(app != nullptr, "missing named desktop");
    Attach(panel, app, this, [](void* context, EidosBytes bytes) {
      auto& desktop = *static_cast<Desktop*>(context);
      Require(desktop.host && !desktop.queue.empty() && bytes.data,
              "unexpected desktop delivery");
      auto expected = desktop.queue.front();
      desktop.queue.pop_front();
      Require(std::string_view(reinterpret_cast<const char*>(bytes.data),
                               bytes.len) == expected.bytes,
              "wrong scope, order or component payload");
      if (expected.revision == desktop.revision)
        ++desktop.accepted;
      else
        ++desktop.stale;
    });
    Check(eidos_windows_host_resize(host, 900, 700));
  }

  Button Action(const wchar_t* name) const {
    Button found{nullptr};
    Locate(root, name, found);
    return found;
  }

  void Empty() const {
    xaml::DependencyObject field{nullptr};
    Find(root, L"find.query", field);
    Require(!field && !Action(L"Regular, Active") && !Action(L"New Document") &&
                !Action(L"Find Next"),
            "desktop actions remained mounted");
  }

  void Apply(unsigned next, std::string_view frame) {
    Snapshot(frame);
    revision = next;
    if (next == 3) {
      Empty();
      return;
    }
    Require(Control<controls::TextBox>(L"find.query").Text() == L"seed" &&
                Control<controls::TextBlock>(L"find.count").Text() ==
                    (next == 1 ? L"1 of 2" : L"2 of 2"),
            "unexpected Find state");
    for (auto name : {L"Regular, Active", L"New Document", L"Find Next"}) {
      auto button = Action(name);
      Require(button && button.IsEnabled() &&
                  button.Visibility() == xaml::Visibility::Visible,
              "missing desktop action");
    }
  }

  void Invoke(const wchar_t* name, std::string_view bytes) {
    auto button = Action(name);
    Require(button && button.IsEnabled(), "unavailable action");
    queue.push_back({revision, bytes});
    auto count = queue.size();
    unsigned clicks = 0;
    auto revoke = button.Click(
        winrt::auto_revoke, [&clicks](auto const&, auto const&) { ++clicks; });
    xaml::Automation::Peers::ButtonAutomationPeer(button).Invoke();
    Require(clicks == 1 && queue.size() == count,
            "expected one click and deferred delivery");
  }
};

struct Probe : HiddenHost<Probe> {
  Desktop one, two;
  void Mount() {
    Require(!aven_desktop_probe_create({}), "invalid desktop owner accepted");
    one.Mount(panel, firstOwner);
    two.Mount(panel, secondOwner);
  }
  void Exercise() {
    phase = "desktop initial frames";
    Require(one.root != two.root, "shared desktop root");
    one.Empty();
    two.Empty();
    one.Apply(1, firstOpen);
    two.Apply(1, secondOpen);
    one.Invoke(L"Regular, Active", firstTab);
    one.Invoke(L"New Document", firstCommand);
    one.Invoke(L"Find Next", firstNext);
    two.Invoke(L"New Document", secondCommand);
    Later(&Probe::Refresh);
  }
  void Refresh() {
    phase = "desktop refresh";
    Require(one.accepted == 3 && two.accepted == 1, "missing initial intents");
    auto editor = one.Control<controls::TextBox>(L"find.query");
    one.Invoke(L"New Document", firstCommand);
    one.Apply(2, firstRefresh);
    Require(
        editor == one.Control<controls::TextBox>(L"find.query") &&
            two.Control<controls::TextBlock>(L"find.count").Text() == L"1 of 2",
        "replaced editor or changed sibling");
    one.Invoke(L"Regular, Active", refreshedTab);
    one.Invoke(L"New Document", refreshedCommand);
    Later(&Probe::Retire);
  }
  void Retire() {
    phase = "desktop revocation";
    Require(one.accepted == 5 && one.stale == 1 && one.queue.empty(),
            "wrong replacement routing");
    one.Invoke(L"Find Next", refreshedNext);
    one.Apply(3, firstClear);
    Later(&Probe::Detach);
  }
  void Detach() {
    phase = "desktop disposal";
    Require(one.stale == 2 && one.accepted == 5 && one.queue.empty(),
            "wrong revoked routing");
    one.Empty();
    panel.Children().RemoveAt(0);
    one.Dispose();
    two.Invoke(L"Regular, Active", secondTab);
    Later(&Probe::FinishSibling);
  }
  void FinishSibling() {
    Require(two.accepted == 2 && two.queue.empty(), "missing surviving action");
    two.Invoke(L"New Document", secondCommand);
    panel.Children().Clear();
    two.Dispose();
    Later(&Probe::Complete);
  }
  void Complete() {
    Require(two.queue.size() == 1 && two.accepted == 2,
            "disposed desktop delivered action");
    Shutdown();
  }
};
}  // namespace

int wmain() {
  RunHidden<Probe>();
  std::fputs(
      "PASS: two hidden WinUI desktop roots, scoped sidebar, Find, commands, "
      "refresh and teardown\n",
      stderr);
  return 0;
}
