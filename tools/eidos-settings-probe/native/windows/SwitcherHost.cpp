#include "WinFixture.h"
#include "../SwitcherProbe.h"

#include <array>
#include <initializer_list>
#include <vector>

namespace {
using AX = xaml::Automation::AutomationProperties;
using Menu = controls::ComboBox;
constexpr std::string_view owner = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
constexpr std::string_view session = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";

EidosBytes Bytes(std::string_view text) {
  return {reinterpret_cast<const uint8_t*>(text.data()), text.size()};
}

void Locate(const xaml::DependencyObject& node, std::vector<Menu>& found) {
  if (auto menu = node.try_as<Menu>()) {
    found.push_back(menu);
    return;
  }
  using Tree = xaml::Media::VisualTreeHelper;
  for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
    Locate(Tree::GetChild(node, i), found);
}

void Verify(const Menu& menu,
            const wchar_t* title,
            int selected,
            std::initializer_list<const wchar_t*> choices) {
  Require(menu.IsLoaded() && menu.Visibility() == xaml::Visibility::Visible &&
              !menu.IsDropDownOpen() && menu.IsEnabled() &&
              AX::GetName(menu) == title,
          "wrong picker label or availability");
  Require(
      menu.SelectedIndex() == selected && menu.Items().Size() == choices.size(),
      "wrong selection or option count");
  unsigned index = 0;
  for (auto label : choices)
    Require(winrt::unbox_value<winrt::hstring>(menu.Items().GetAt(index++)) ==
                label,
            "wrong option label or order");
}

struct Probe : HiddenHost<Probe> {
  FindRoot surface;
  std::vector<Menu> menus;
  std::string pending;
  size_t step = 0;

  void Blank() const {
    std::vector<Menu> found;
    Locate(surface.root, found);
    Require(found.empty(), "picker remained mounted");
  }

  void Mount() {
    auto* app = aven_switcher_probe_create(Bytes(owner), Bytes(session));
    Require(app != nullptr, "missing switcher factory");
    surface.Attach(panel, app, this, [](void* context, EidosBytes payload) {
      auto& probe = *static_cast<Probe*>(context);
      Require(!probe.pending.empty() && payload.data &&
                  std::string_view(reinterpret_cast<const char*>(payload.data),
                                   payload.len) == probe.pending,
              "unexpected switcher callback");
      probe.pending.clear();
    });
    Check(eidos_windows_host_resize(surface.host, 480, 300));
    Blank();
  }

  void Exercise() {
    phase = "owner refresh";
    Require(pending.empty(), "missing switcher change");
    constexpr std::array frames = {"1", "2", "3", "4"};
    surface.Snapshot(frames.at(step));
    std::vector<Menu> found;
    Locate(surface.root, found);
    Require(found.size() == 3, "missing or duplicate picker");
    for (size_t i = 0; i < menus.size(); ++i) {
      Require(found[i] != menus[i], "retired picker reused");
      menus[i].SelectedIndex(menus[i].SelectedIndex() == 0 ? 1 : 0);
    }
    menus = std::move(found);
    Later(&Probe::Select);
  }

  void Select() {
    phase = "picker selection";
    Verify(menus[0], L"View", step < 1 ? 0 : 1, {L"List", L"Gallery"});
    Verify(menus[1], L"Number of tabs", step < 2 ? 1 : 2, {L"3", L"5", L"7"});
    Verify(menus[2], L"Include tabs from", step < 3 ? 1 : 0,
           {L"Current Space", L"All Spaces"});
    if (step == 3) {
      surface.Snapshot("");
      Blank();
      menus[0].SelectedIndex(0);
      Later(&Probe::Done);
      return;
    }
    constexpr std::array changes = {"1|layout|gallery", "2|count|7",
                                    "3|scope|currentSpace"};
    constexpr std::array targets = {1, 2, 0};
    auto menu = menus.at(step);
    menu.SelectedIndex(menu.SelectedIndex());
    pending = "1|" + std::string(owner) + "|" + std::string(session) + "|" +
              changes.at(step);
    menu.SelectedIndex(targets.at(step));
    Require(menu.SelectedIndex() == targets.at(step) && !pending.empty(),
            "selection failed or callback was synchronous");
    // The extension dispatches through the host queue. Compete before the
    // first event is delivered, then check the consumed revision after flush.
    menus[(step + 1) % 3].SelectedIndex(0);
    Later(&Probe::Consumed);
  }

  void Consumed() {
    phase = "consumed revision";
    Require(pending.empty(), "missing deferred change");
    for (const auto& item : menus)
      Require(!item.IsEnabled() && !item.IsDropDownOpen(),
              "choice remained active");
    menus[step].SelectedIndex(step == 0 ? 0 : 1);
    ++step;
    Later(&Probe::Exercise);
  }

  void Done() {
    Blank();
    menus.clear();
    panel.Children().Clear();
    surface.Dispose();
    Shutdown();
  }
};
}  // namespace

int wmain() {
  RunHidden<Probe>();
  std::fputs("PASS: WinUI switcher choices, refresh and clear\n", stderr);
  return 0;
}
