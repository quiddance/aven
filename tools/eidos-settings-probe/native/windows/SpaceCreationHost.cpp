#include "WinFixture.h"
#include "../SpaceCreationProbe.h"
#include "../../../../platforms/desktop/icons/aven_font_icons.h"

#include <type_traits>

namespace {
using AX = xaml::Automation::AutomationProperties;
using Button = controls::Button;
using Tile = controls::Primitives::ToggleButton;
using TilePeer = xaml::Automation::Peers::ToggleButtonAutomationPeer;
using Field = controls::TextBox;
using Label = controls::TextBlock;
using Picker = controls::ComboBox;
using Peer = xaml::Automation::Peers::ButtonAutomationPeer;

constexpr auto errorText = L"The change was not applied. Please try again.";
constexpr auto iconTitle = L"Choose Space icon";
bool iconsMode = false;

// Match the native names exposed by New Space. Inspect
// scroll content directly so an unrealized template cannot hide retired rows.
template <class T>
void Locate(const xaml::DependencyObject& node, const wchar_t* name, T& found) {
  if (auto target = node.try_as<T>()) {
    winrt::hstring value;
    if constexpr (std::is_same_v<T, Label>)
      value = target.Text();
    else if constexpr (std::is_same_v<T, Button>) {
      // The ordinary actions have string content. Icon buttons use a canvas.
      value =
          target.Content().template try_as<controls::Canvas>()
              ? AX::GetName(target)
              : winrt::unbox_value_or<winrt::hstring>(target.Content(), L"");
    } else
      value = AX::GetName(target);
    if (value == name) {
      Require(!found, "duplicate New Space control");
      found = target;
    }
    return;
  }
  if (node.try_as<Button>() || node.try_as<Tile>() || node.try_as<Field>() ||
      node.try_as<Picker>())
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
  enum Stage {
    Initial,
    NamedSpace,
    Other,
    Inline,
    Draft,
    Existing,
    Restored,
    Retry,
    Checked,
    Clear
  };
  Stage stage = Initial;
  int reported = -1;
  Field spaceName{nullptr};
  Field profile{nullptr};
  Picker picker{nullptr};
  Button create{nullptr};
  Button cancel{nullptr};
  Button disclosure{nullptr};
  Tile circle{nullptr};
  Tile home{nullptr};

  void Mount() {
    auto* app = iconsMode ? aven_space_creation_icons_probe_create(2)
                          : aven_space_creation_probe_create(2);
    Require(app != nullptr, "missing New Space factory");
    surface.Attach(panel, app, this, [](void* context, EidosBytes payload) {
      auto& probe = *static_cast<Probe*>(context);
      Require(!probe.pending.empty() && payload.data &&
                  std::string_view(reinterpret_cast<const char*>(payload.data),
                                   payload.len) == probe.pending,
              "unexpected New Space marker");
      probe.pending = {};
    });
    Check(eidos_windows_host_resize(surface.host, 460, 590));
  }

  template <class T = Button>
  T Named(const wchar_t* name) const {
    T result{nullptr};
    Locate(surface.root, name, result);
    return result;
  }

  bool TilesAbsent() const {
    return !Named<Tile>(L"Circle") && !Named<Tile>(L"Home") &&
           !Named(L"Circle") && !Named(L"Home");
  }

  void Exercise() {
    Require(pending.empty(), "missing New Space marker");
    if (stage == Initial || stage == Retry || stage == Clear) {
      phase = stage == Initial ? "1" : stage == Retry ? "2" : "3";
      surface.Snapshot(phase);
    }
    Later(&Probe::Verify);
  }

  void RequireVisible(const xaml::DependencyObject& target) const {
    using Tree = xaml::Media::VisualTreeHelper;
    for (xaml::DependencyObject node = target; node;
         node = Tree::GetParent(node)) {
      if (auto element = node.try_as<xaml::UIElement>())
        Require(element.Visibility() == xaml::Visibility::Visible,
                "hidden New Space control");
      if (node == surface.root)
        return;
    }
    Require(false, "detached New Space control");
  }

  template <class T>
  static void ClickOnce(const T& button) {
    unsigned clicks = 0;
    auto revoke = button.Click(
        winrt::auto_revoke, [&clicks](auto const&, auto const&) { ++clicks; });
    if constexpr (std::is_same_v<T, Tile>)
      TilePeer(button).Toggle();
    else
      Peer(button).Invoke();
    Require(clicks == 1, "expected one native click");
  }

  void CheckTile(const Tile& tile,
                 const wchar_t* name,
                 const wchar_t* symbol,
                 bool selected) const {
    RequireVisible(tile);
    using Tree = xaml::Media::VisualTreeHelper;
    auto parent = Tree::GetParent(tile);
    while (parent && !parent.try_as<controls::ScrollViewer>())
      parent = Tree::GetParent(parent);
    Require(parent && AX::GetName(parent) == L"Icons",
            "missing Icons viewport");
    const TilePeer peer(tile);
    using State = xaml::Automation::ToggleState;
    Require(tile.IsEnabled() && peer.GetName() == name && tile.IsChecked() &&
                tile.IsChecked().Value() == selected &&
                peer.ToggleState() == (selected ? State::On : State::Off),
            "wrong Space preset name or selection");
    const auto content = tile.Content().as<controls::Canvas>().Children();
    Require(content.Size() == 1, "missing Space preset artwork");
    const auto label = content.GetAt(0).as<Label>();
    const auto glyph = aven::icons::FontGlyph(symbol);
    Require(glyph && label.Text() == glyph && label.FontSize() == 17 &&
                label.FontFamily().Source() ==
                    L"ms-appx:///AvenIcons.ttf#Aven Interface Icons" &&
                AX::GetAccessibilityView(label) ==
                    xaml::Automation::Peers::AccessibilityView::Raw,
            "wrong Space preset artwork");
  }

  void Expanded() {
    Require(pending.empty(), "missing Space preset marker");
    surface.root.UpdateLayout();
    const auto first = Named<Tile>(L"Circle");
    const auto second = Named<Tile>(L"Home");
    if (!first || !second || !first.IsLoaded() || !second.IsLoaded()) {
      Later(&Probe::Expanded);
      return;
    }
    Require(disclosure == Named(iconTitle) &&
                AX::GetHelpText(disclosure) == L"Expanded",
            "Space icon picker did not expand");
    const bool choose = stage == NamedSpace && !home;
    CheckTile(first, L"Circle", L"circle.fill", choose);
    CheckTile(second, L"Home", L"house.fill", !choose);
    if (home)
      Require(first == circle && second == home,
              "Space tiles replaced on pick");
    circle = first;
    home = second;
    if (choose) {
      pending = "preset";
      ClickOnce(home);
      Require(!pending.empty(), "expected deferred Space preset marker");
      Later(&Probe::Expanded);
      return;
    }
    ClickOnce(disclosure);
    Later(&Probe::Collapsed);
  }

  void Collapsed() {
    surface.root.UpdateLayout();
    Require(disclosure == Named(iconTitle) &&
                AX::GetHelpText(disclosure) == L"Collapsed" && TilesAbsent(),
            "Space icon picker did not collapse");
    for (const auto& tile : {circle, home}) {
      Require(!xaml::Media::VisualTreeHelper::GetParent(tile),
              "Space preset still attached");
      if (tile.IsEnabled())
        ClickOnce(tile);
    }
    // A stale Circle click would change Home. Leave the marker unarmed until
    // both old callbacks have had a dispatcher turn.
    circle = nullptr;
    home = nullptr;
    Later(&Probe::Advance);
  }

  void Verify() {
    surface.root.UpdateLayout();
    const auto title = Named<Label>(L"New Space");
    const auto field = Named<Field>(L"Name");
    const auto choice = Named<Picker>(L"Profile");
    const auto extra = Named<Field>(L"Profile name");
    const auto primary = Named(L"Create");
    const auto dismiss = Named(L"Cancel");
    const auto error = Named<Label>(errorText);
    const auto button = iconsMode ? Named(iconTitle) : Button{nullptr};
    if (stage == Clear) {
      if (iconsMode) {
        Require(!button && TilesAbsent(), "Space icon controls survived clear");
        disclosure = nullptr;
      }
      Require(!title && !field && !choice && !extra && !primary && !dismiss &&
                  !error && !Named<Label>(L"Profile") &&
                  !Named<Label>(L"Profile name"),
              "New Space controls survived clear");
      spaceName = nullptr;
      picker = nullptr;
      profile = nullptr;
      create = nullptr;
      cancel = nullptr;
      panel.Children().Clear();
      surface.Dispose();
      Shutdown();
      return;
    }

    const bool retry = stage == Retry || stage == Checked;
    const bool adding =
        stage == Inline || stage == Draft || stage == Restored || retry;
    // Allow native templates to load without repeating a snapshot or action.
    // The hidden fixture's watchdog bounds this wait.
    if (!title || !title.IsLoaded() || !field || !field.IsLoaded() || !choice ||
        !choice.IsLoaded() || !primary || !primary.IsLoaded() || !dismiss ||
        !dismiss.IsLoaded() || (adding && (!extra || !extra.IsLoaded())) ||
        (retry && (!error || !error.IsLoaded())) ||
        (iconsMode && (!button || !button.IsLoaded()))) {
      if (reported != stage) {
        reported = stage;
        const auto state = [](auto const& item) {
          return !item ? 0 : item.IsLoaded() ? 2 : 1;
        };
        std::fprintf(stderr,
                     "step=%d title=%d name=%d profile=%d inline=%d create=%d "
                     "cancel=%d error=%d\n",
                     reported, state(title), state(field), state(choice),
                     state(extra), state(primary), state(dismiss),
                     state(error));
        std::fflush(stderr);
      }
      Later(&Probe::Verify);
      return;
    }
    RequireVisible(title);
    RequireVisible(field);
    RequireVisible(choice);
    RequireVisible(primary);
    RequireVisible(dismiss);
    Require(Peer(primary).GetName() == L"Create" &&
                Peer(dismiss).GetName() == L"Cancel",
            "unexpected New Space action names");
    Require(field.IsEnabled() &&
                field.Text() == (stage == Initial ? L"" : L"Atlas"),
            "wrong Space name");
    const int selected = adding ? 2 : stage == Other ? 1 : 0;
    Require(choice.IsEnabled() && !choice.IsDropDownOpen() &&
                choice.SelectedIndex() == selected,
            "wrong profile selection");
    const auto items = choice.Items();
    Require(items.Size() == 3 &&
                winrt::unbox_value<winrt::hstring>(items.GetAt(0)) == L"Work" &&
                winrt::unbox_value<winrt::hstring>(items.GetAt(1)) == L"Work" &&
                winrt::unbox_value<winrt::hstring>(items.GetAt(2)) ==
                    L"New Profile\u2026",
            "wrong profile choices");
    Require(bool(extra) == adding && bool(error) == retry,
            "unexpected inline field or retry message");
    if (extra) {
      RequireVisible(extra);
      Require(extra.IsEnabled() &&
                  extra.Text() == (stage == Inline ? L"" : L"Studio"),
              "wrong inline profile draft");
    }
    if (error)
      RequireVisible(error);
    Require(dismiss.IsEnabled() &&
                primary.IsEnabled() == (stage != Initial && stage != Inline),
            "wrong New Space action availability");

    if (stage == Retry) {
      Require(spaceName != field && picker != choice && profile != extra &&
                  create != primary && cancel != dismiss,
              "New Space reused retired controls");
      // Detached inputs must be silent. Give stale callbacks their own turn
      // before arming the marker for the fresh Cancel.
      spaceName.Text(L"Retired Space");
      profile.Text(L"Retired Profile");
      picker.SelectedIndex(0);
      if (create.IsEnabled())
        ClickOnce(create);
      if (cancel.IsEnabled())
        ClickOnce(cancel);
    } else if (stage != Initial) {
      Require(spaceName == field && picker == choice && create == primary &&
                  cancel == dismiss,
              "New Space controls replaced during editing");
      if (stage == Draft || stage == Checked)
        Require(profile == extra, "inline field replaced during editing");
    }
    spaceName = field;
    picker = choice;
    profile = extra;
    create = primary;
    cancel = dismiss;

    if (iconsMode) {
      Require(button.IsEnabled() && Peer(button).GetName() == iconTitle &&
                  AX::GetHelpText(button) == L"Collapsed" && TilesAbsent(),
              "expected collapsed Space icon picker");
      RequireVisible(button);
      if (stage == Retry)
        Require(disclosure != button, "reused retired Space icon picker");
      else if (stage != Initial)
        Require(disclosure == button,
                "Space icon picker replaced during editing");
      disclosure = button;
      if (stage == NamedSpace || stage == Checked) {
        ClickOnce(disclosure);
        Later(&Probe::Expanded);
        return;
      }
    }
    Advance();
  }

  void Advance() {
    Require(pending.empty(), "unexpected pending New Space marker");
    switch (stage) {
      case Initial:
        pending = "named";
        spaceName.Text(L"Atlas");
        stage = NamedSpace;
        break;
      case NamedSpace:
        pending = "other";
        picker.SelectedIndex(1);
        stage = Other;
        break;
      case Other:
        pending = "inline";
        picker.SelectedIndex(2);
        stage = Inline;
        break;
      case Inline:
        pending = "draft";
        profile.Text(L"Studio");
        stage = Draft;
        break;
      case Draft:
        pending = "existing";
        picker.SelectedIndex(0);
        stage = Existing;
        break;
      case Existing:
        pending = "restored";
        picker.SelectedIndex(2);
        stage = Restored;
        break;
      case Restored:
        pending = "create";
        ClickOnce(create);
        stage = Retry;
        break;
      case Retry:
        stage = Checked;
        Later(&Probe::Exercise);
        return;
      case Checked:
        pending = "cancel";
        ClickOnce(cancel);
        stage = Clear;
        break;
      case Clear:
        Require(false, "unexpected New Space step");
    }
    Require(!pending.empty(), "expected deferred New Space marker");
    Later(&Probe::Exercise);
  }
};
}  // namespace

int wmain(int argc, wchar_t** argv) {
  if (argc == 2 && std::wstring_view(argv[1]) == L"--icons")
    iconsMode = true;
  else if (argc != 1)
    return 2;
  RunHidden<Probe>();
  std::fputs(
      iconsMode ? "PASS: WinUI New Space icons\n" : "PASS: WinUI New Space\n",
      stderr);
  return 0;
}
