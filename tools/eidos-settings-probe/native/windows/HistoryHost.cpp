#include "WinFixture.h"
#include "../HistoryProbe.h"

#include <type_traits>

namespace {
using AX = xaml::Automation::AutomationProperties;
using Button = controls::Button;
using Field = controls::TextBox;
using Label = controls::TextBlock;
using Peer = xaml::Automation::Peers::ButtonAutomationPeer;

constexpr auto visit = L"Visit, https://visits.invalid/, Today";
constexpr auto title = L"History \u00b7 Test";

// Match the native names exposed by History. Inspect
// scroll content directly so an unrealized template cannot hide retired rows.
template <class T>
void Locate(const xaml::DependencyObject& node, const wchar_t* name, T& found) {
  if (auto target = node.try_as<T>()) {
    winrt::hstring value;
    if constexpr (std::is_same_v<T, Label>)
      value = target.Text();
    else
      value = AX::GetName(target);
    if (!name || value == name) {
      Require(!found, "duplicate History control");
      found = target;
    }
    return;
  }
  if (node.try_as<Button>() || node.try_as<Field>())
    return;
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
  Field editor{nullptr};

  void Mount() {
    auto* app = aven_history_probe_create();
    Require(app != nullptr, "missing History factory");
    surface.Attach(panel, app, this, [](void* context, EidosBytes payload) {
      auto& probe = *static_cast<Probe*>(context);
      Require(!probe.pending.empty() && payload.data &&
                  std::string_view(reinterpret_cast<const char*>(payload.data),
                                   payload.len) == probe.pending,
              "unexpected History marker");
      probe.pending = {};
    });
    Check(eidos_windows_host_resize(surface.host, 660, 520));
  }

  template <class T = Button>
  T Named(const wchar_t* name) const {
    T result{nullptr};
    Locate(surface.root, name, result);
    return result;
  }

  void Exercise() {
    Require(pending.empty(), "missing History marker");
    constexpr const char* frames[] = {"initial", "loading",     "empty",
                                      "reset",   "unavailable", "repeat",
                                      "close"};
    Require(step < 7, "unexpected History step");
    phase = frames[step++];
    surface.Snapshot(phase);
    Later(&Probe::Verify);
  }

  void RequireVisible(const xaml::DependencyObject& target) const {
    using Tree = xaml::Media::VisualTreeHelper;
    for (xaml::DependencyObject node = target; node;
         node = Tree::GetParent(node)) {
      if (auto element = node.try_as<xaml::UIElement>())
        Require(element.Visibility() == xaml::Visibility::Visible,
                "hidden History control");
      if (node == surface.root)
        return;
    }
    Require(false, "detached History control");
  }

  static void ClickOnce(const Button& button) {
    unsigned clicks = 0;
    auto revoke = button.Click(
        winrt::auto_revoke, [&clicks](auto const&, auto const&) { ++clicks; });
    Peer(button).Invoke();
    Require(clicks == 1, "expected one native click");
  }

  void Invoke(const Button& button, std::string_view marker) {
    Require(button.IsEnabled(), "History target unavailable");
    pending = marker;
    ClickOnce(button);
    Require(!pending.empty(), "expected deferred History intent");
    Later(&Probe::Exercise);
  }

  void Verify() {
    surface.root.UpdateLayout();
    const auto done = Named(L"Done");
    const auto row = Named(visit);
    const auto input = Named<Field>(nullptr);
    const auto heading = Named<Label>(title);
    const auto plain = Named<Label>(L"History");
    const auto loading = Named<Label>(L"Loading History");
    const auto empty = Named<Label>(L"No matching visits in the past 90 days.");
    const auto unavailable = Named<Label>(L"Profile unavailable");
    const auto clear = Named(L"Clear Recent History\u2026");
    const auto newer = Named(L"Newer");
    const auto older = Named(L"Older");
    if (step >= 5)
      Require(!clear && !newer && !older,
              "History footer survived access loss");
    if (step == 7) {
      Require(!done && !row && !input && !heading && !plain && !loading &&
                  !empty && !unavailable,
              "History survived close");
      panel.Children().Clear();
      surface.Dispose();
      Shutdown();
      return;
    }
    // Allow the native templates to load without repeating a snapshot.
    // RunHidden's watchdog bounds the wait even if a control never appears.
    if (!done || !done.IsLoaded() || (row && !row.IsLoaded()) ||
        (input && !input.IsLoaded()) || (loading && !loading.IsLoaded()) ||
        (empty && !empty.IsLoaded()) ||
        (unavailable && !unavailable.IsLoaded())) {
      Later(&Probe::Verify);
      return;
    }
    RequireVisible(done);
    Require(done.IsEnabled(), "History Done disabled");
    Require(bool(loading) == (step == 2) && bool(empty) == (step == 3) &&
                bool(unavailable) == (step >= 5),
            "unexpected History status");
    Require(bool(row) == (step == 1 || step == 4), "unexpected History visits");
    if (step >= 5) {
      Require(!input && !heading && plain,
              "unavailable History retained details");
      RequireVisible(plain);
      RequireVisible(unavailable);
      editor = nullptr;
      if (step == 5)
        Later(&Probe::Exercise);
      else
        Invoke(done, "done");
      return;
    }

    Require(heading && !plain && input && input.IsEnabled() &&
                AX::GetName(input) == L"Search history" &&
                AX::GetAutomationId(input) == L"library.search",
            "missing authorized History controls");
    Require(clear && newer && older && clear.IsEnabled() &&
                !newer.IsEnabled() && !older.IsEnabled(),
            "unexpected History footer");
    RequireVisible(clear);
    RequireVisible(newer);
    RequireVisible(older);
    RequireVisible(heading);
    RequireVisible(input);
    if (step == 1)
      editor = input;
    Require(editor == input && input.Text() == (row ? L"" : L"x"),
            "History editor replaced or draft lost");
    if (row) {
      RequireVisible(row);
      Require(row.IsEnabled(), "History visit disabled");
    } else {
      RequireVisible(loading ? loading : empty);
    }
    if (step == 4) {
      Invoke(row, "open");
      return;
    }
    if (step != 2) {
      pending = step == 1 ? "edit:1" : "edit:2";
      editor.Text(step == 1 ? L"x" : L"");
    }
    Later(&Probe::Exercise);
  }
};
}  // namespace

int wmain() {
  RunHidden<Probe>();
  std::fputs("PASS: WinUI History\n", stderr);
  return 0;
}
