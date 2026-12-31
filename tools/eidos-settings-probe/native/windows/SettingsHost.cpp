#include "WinFixture.h"
#include "../SettingsProbe.h"

#include <vector>

namespace {
using Button = controls::Button;
using AX = xaml::Automation::AutomationProperties;

EidosBytes Bytes(std::string_view text) {
  return {reinterpret_cast<const uint8_t*>(text.data()), text.size()};
}

// Windows fixture from settings-view/tests/fixtures/navigation-v1.json.
struct Row {
  unsigned id;
  const char* title;
};
constexpr Row rows[] = {{1, "General"},
                        {3, "Privacy"},
                        {4, "Profiles"},
                        {5, "Passwords & Autofill"},
                        {6, "Links"},
                        {7, "Live Folders"},
                        {8, "Dynamic Essentials"},
                        {9, "Shortcuts"},
                        {10, "App Icon"},
                        {11, "Advanced"}};

void Collect(const xaml::DependencyObject& node, std::vector<Button>& buttons) {
  if (auto button = node.try_as<Button>()) {
    buttons.push_back(button);
    return;
  }
  using Tree = xaml::Media::VisualTreeHelper;
  for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
    Collect(Tree::GetChild(node, i), buttons);
}

struct Surface : FindRoot {
  std::string owner, session, expected;
  uint64_t current{}, pending{};
  unsigned accepted{}, stale{};
  Surface(const char* windowId, const char* sessionId)
      : owner(windowId), session(sessionId) {}

  void Mount(const controls::StackPanel& panel) {
    auto* app = aven_settings_probe_create(Bytes(owner), Bytes(session));
    Require(app != nullptr, "Settings factory failed");
    Attach(panel, app, this, [](void* context, EidosBytes payload) {
      auto& self = *static_cast<Surface*>(context);
      Require(self.host && !self.expected.empty() && payload.data &&
                  std::string_view(reinterpret_cast<const char*>(payload.data),
                                   payload.len) == self.expected,
              "unexpected Settings intent or owner");
      if (self.pending == self.current)
        ++self.accepted;
      else
        ++self.stale;
      self.expected.clear();
    });
    Check(eidos_windows_host_resize(host, 320, 740));
  }

  std::vector<Button> Buttons() const {
    std::vector<Button> result;
    Collect(root, result);
    return result;
  }

  std::string Frame(uint64_t revision, unsigned selected, bool enabled) const {
    std::string json = R"({"version":1,"window":")" + owner +
                       R"(","session":")" + session + R"(","revision":)" +
                       std::to_string(revision) + R"(,"enabled":)" +
                       (enabled ? "true" : "false") + R"(,"rows":[)";
    for (auto [id, title] : rows) {
      if (id != 1)
        json += ',';
      json += R"({"id":)" + std::to_string(id) + R"(,"title":")" + title + '"';
      if (id != 1)
        json += id < 9 ? R"(,"group":"Browsing")" : R"(,"group":"App")";
      json += '}';
    }
    json += R"(],"selected":)" + std::to_string(selected);
    if (selected == 1)
      json += R"(,"back":"Back")";
    return json + '}';
  }

  int Send(uint64_t revision, const std::string& body) {
    std::string wire;
    for (unsigned i = 0; i < 8; ++i)
      wire.push_back(static_cast<char>((revision >> (8 * i)) & 255));
    wire += body;
    return eidos_windows_host_snapshot(host, Bytes(wire));
  }

  void Verify(unsigned selected, bool enabled) const {
    auto buttons = Buttons();
    Require(buttons.size() == std::size(rows) + (selected == 1),
            "wrong Settings control count");
    size_t i = 0;
    auto check = [&](unsigned id, const char* title) {
      auto button = buttons.at(i++);
      Require(button.Visibility() == xaml::Visibility::Visible &&
                  button.IsEnabled() == enabled &&
                  AX::GetName(button) == winrt::to_hstring(title),
              "unexpected Settings control name, order or availability");
      Require(AX::GetItemStatus(button) == (id == selected ? L"Selected" : L""),
              "unexpected Settings selection status");
    };
    for (auto row : rows)
      check(row.id, row.title);
    if (selected == 1)
      check(0, "Back");
  }

  void Show(uint64_t revision, unsigned selected, bool enabled = true) {
    Check(Send(revision, Frame(revision, selected, enabled)));
    current = revision;
    Verify(selected, enabled);
  }

  void Retire(uint64_t revision) {
    current = 0;
    Check(Send(revision, {}));
    Require(Buttons().empty(), "retired controls remained");
  }

  void Invoke(unsigned id) {
    Require(current && expected.empty(), "invalid action timing");
    auto buttons = Buttons();
    size_t i = 0;
    while (i < std::size(rows) && rows[i].id != id)
      ++i;
    Require(i < std::size(rows) || id == 0, "unknown action");
    auto button = buttons.at(i);
    Require(button.IsEnabled(), "disabled action");
    pending = current;
    expected = "1|" + owner + "|" + session + "|" + std::to_string(current) +
               "|" + std::to_string(id);
    unsigned clicks = 0;
    auto revoke = button.Click(
        winrt::auto_revoke, [&clicks](auto const&, auto const&) { ++clicks; });
    xaml::Automation::Peers::ButtonAutomationPeer(button).Invoke();
    Require(clicks == 1 && !expected.empty(),
            "expected one click and deferred intent");
  }
};

struct Probe : HiddenHost<Probe> {
  Surface one{"AAAAAAAA-BBBB-CCCC-DDDD-000000000001",
              "AAAAAAAA-BBBB-CCCC-DDDD-000000000002"};
  Surface two{"AAAAAAAA-BBBB-CCCC-DDDD-000000000003",
              "AAAAAAAA-BBBB-CCCC-DDDD-000000000004"};

  void Mount() {
    Require(!aven_settings_probe_create({}, Bytes(one.session)),
            "invalid owner accepted");
    one.Mount(panel);
    two.Mount(panel);
  }

  void Exercise() {
    phase = "initial Settings roots";
    Require(
        one.root != two.root && one.Buttons().empty() && two.Buttons().empty(),
        "wrong initial roots");
    one.Show(1, 1);
    two.Show(1, 11, false);
    one.Invoke(10);
    Later(&Probe::Replace);
  }

  void Replace() {
    Require(one.accepted == 1 && !two.accepted, "missing select");
    phase = "Settings replacement";
    one.Invoke(0);
    one.Show(2, 10);
    Require(!one.Send(1, one.Frame(1, 1, true)) &&
                !one.Send(2, one.Frame(2, 1, true)),
            "stale frame accepted");
    one.Verify(10, true);
    two.Verify(11, false);
    two.Show(2, 1);
    two.Invoke(0);
    Later(&Probe::Invalidate);
  }

  void Invalidate() {
    Require(one.stale == 1 && two.accepted == 1, "wrong delayed Back routing");
    phase = "Settings invalidation";
    one.Invoke(3);
    one.Retire(3);
    Require(!one.Send(3, one.Frame(3, 1, true)), "retired revision accepted");
    Require(one.Buttons().empty(), "retired root revived");
    Later(&Probe::Recover);
  }

  void Recover() {
    Require(one.stale == 2 && one.accepted == 1, "wrong retired routing");
    phase = "Settings recovery";
    Require(!one.Send(4, two.Frame(4, 1, true)) &&
                !one.Send(4, one.Frame(4, 1, true)),
            "foreign or replayed frame accepted");
    // Rejected snapshots do not guarantee a native flush.
    one.Retire(5);
    one.Show(6, 1);
    one.Invoke(0);
    Later(&Probe::Detach);
  }

  void Detach() {
    Require(one.accepted == 2, "missing restored Back");
    panel.Children().RemoveAt(0);
    one.Dispose();
    two.Verify(1, true);
    two.Invoke(11);
    Later(&Probe::Complete);
  }

  void Complete() {
    Require(two.accepted == 2 && !two.stale, "wrong surviving owner");
    panel.Children().Clear();
    two.Dispose();
    Shutdown();
  }
};
}  // namespace

int wmain() {
  RunHidden<Probe>();
  std::fputs(
      "PASS: two hidden WinUI Settings roots, names, selection, routing, "
      "retirement and recovery\n",
      stderr);
  return 0;
}
