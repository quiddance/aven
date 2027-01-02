#include "WinFixture.h"
#include "../WorkspaceProbe.h"

namespace {
using AX = xaml::Automation::AutomationProperties;
using Button = controls::Button;
using Field = controls::TextBox;
constexpr auto heading = L"space-pins-disclosure";
constexpr auto downloads = L"sidebar.downloads";
constexpr auto createButton = L"sidebar.create";
constexpr auto workId = L"sidebar.space.AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
constexpr auto homeId = L"sidebar.space.AAAAAAAA-BBBB-CCCC-DDDD-000000000012";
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

void FindButton(const xaml::DependencyObject& node,
                const wchar_t* name,
                Button& result) {
  if (auto button = node.try_as<Button>()) {
    if (AX::GetName(button) == name) {
      Require(!result, "duplicate named button");
      result = button;
    }
    return;
  }
  if (auto scroll = node.try_as<controls::ScrollViewer>()) {
    if (auto content = scroll.Content())
      FindButton(content.as<xaml::DependencyObject>(), name, result);
    return;
  }
  if (node.try_as<controls::Control>())
    return;
  using Tree = xaml::Media::VisualTreeHelper;
  for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
    FindButton(Tree::GetChild(node, i), name, result);
}

using Switch = controls::ToggleSwitch;
using Radio = controls::RadioButton;
using SwitchPeer = xaml::Automation::Peers::ToggleSwitchAutomationPeer;
using TogglePeer = xaml::Automation::Peers::ToggleButtonAutomationPeer;
using ButtonPeer = xaml::Automation::Peers::ButtonAutomationPeer;

// Disabled UI Automation peers may reject the call before reaching the control.
template <class Action>
void TryInactiveSetupAction(Action action) {
  try {
    action();
  } catch (const winrt::hresult_error& error) {
    // UIA_E_ELEMENTNOTENABLED.
    if (static_cast<unsigned>(error.code().value) != 0x80040200u)
      throw;
  }
}

struct SetupControls {
  Switch ads{nullptr}, trackers{nullptr};
  Button defaults{nullptr}, previous{nullptr}, skip{nullptr}, primary{nullptr};
  controls::ScrollViewer body{nullptr};
  Radio engines[5]{nullptr, nullptr, nullptr, nullptr, nullptr};
  unsigned radioCount = 0, labels = 0;
  bool loaded = true;

  void Read(const xaml::DependencyObject& node, bool composed) {
    if (auto scroll = node.try_as<controls::ScrollViewer>()) {
      Require(composed && !body, "unexpected setup scroller");
      body = scroll;
      Read(scroll.Content().as<controls::Canvas>(), composed);
      return;
    }
    if (node.try_as<controls::TextBlock>()) {
      ++labels;
      return;
    }
    if (auto control = node.try_as<controls::Control>()) {
      loaded = loaded && control.IsLoaded();
      Require(control.Visibility() == xaml::Visibility::Visible,
              "hidden setup control");
      if (auto toggle = node.try_as<Switch>()) {
        const auto name = AX::GetName(toggle);
        Require(name == L"Block ads" || name == L"Block trackers",
                "unexpected setup switch");
        auto& target = name == L"Block ads" ? ads : trackers;
        Require(!target, "duplicate setup switch");
        target = toggle;
      } else if (auto button = node.try_as<Button>()) {
        const auto name = AX::GetName(button);
        const bool secondary = name == L"Skip Setup" ||
                               name == L"Take a Tour" || name == L"Skip Tour" ||
                               name == L"Close Tour";
        auto& target = name == L"Make Aven Default…" ? defaults
                       : name == L"Back"             ? previous
                       : secondary                   ? skip
                                                     : primary;
        Require(!target && (composed || name == L"Make Aven Default…"),
                "unexpected setup button");
        target = button;
      } else if (auto radio = node.try_as<Radio>()) {
        Require(radioCount < 5, "extra setup engine");
        engines[radioCount++] = radio;
      } else {
        Require(false, "unexpected setup control");
      }
      return;
    }
    using Tree = xaml::Media::VisualTreeHelper;
    for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
      Read(Tree::GetChild(node, i), composed);
  }

  void VerifyEngines(unsigned selected, bool enabled) const {
    constexpr const wchar_t* names[] = {
        L"DuckDuckGo  ·  duckduckgo.com", L"Google  ·  google.com",
        L"Microsoft Bing  ·  bing.com", L"Brave  ·  search.brave.com",
        L"Ecosia  ·  ecosia.org"};
    Require(radioCount == 5, "missing setup engine");
    for (unsigned i = 0; i < radioCount; ++i) {
      const auto& choice = engines[i];
      Require(
          winrt::unbox_value<winrt::hstring>(choice.Content()) == names[i] &&
              choice.IsEnabled() == enabled && choice.IsChecked() &&
              choice.IsChecked().Value() == (i == selected),
          "wrong setup engine order, state or availability");
    }
  }
};

struct Probe : HiddenHost<Probe> {
  FindRoot surface;
  Field editor{nullptr};
  Button filter{nullptr}, clear{nullptr};
  std::string_view pending;
  Button entry{nullptr}, rail{nullptr}, exitButton{nullptr}, tab{nullptr};

  uint32_t footerStep = 1;
  float footerY = 0;
  uint32_t setupPage = 1, setupStep = 1;
  SetupControls setup;
  bool composed = false;
  controls::ScrollViewer::ViewChanged_revoker scrolled;
  Button retiredHome{nullptr};

  void Mount() { Attach(aven_workspace_probe_create(2)); }

  void Attach(EidosUi* app) {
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

  void VerifyHeader(const wchar_t* text) {
    surface.root.UpdateLayout();
    auto input = surface.Control<Field>(L"library.search");
    Button button{nullptr};
    FindButton(surface.root, L"Filter Downloads", button);
    Require(input.IsEnabled() && !input.IsReadOnly() && input.Text() == text &&
                input.Visibility() == xaml::Visibility::Visible &&
                input.ActualWidth() > 0 && input.ActualHeight() > 0 &&
                AX::GetName(input) == L"Search Downloads" &&
                input.PlaceholderText() == L"Search Downloads\u2026",
            "wrong Downloads search field");
    Require(button && button.IsEnabled() &&
                button.Visibility() == xaml::Visibility::Visible &&
                button.ActualWidth() > 0 && button.ActualHeight() > 0 &&
                winrt::unbox_value<winrt::hstring>(
                    controls::ToolTipService::GetToolTip(button)) ==
                    L"Filter Downloads",
            "missing or unavailable Downloads filter");
    auto glyphs = button.Content().as<controls::Canvas>().Children();
    Require(glyphs.Size() == 1, "wrong filter content");
    auto glyph = glyphs.GetAt(0).as<controls::TextBlock>();
    Require(glyph.Text() == L"\uF0DB" &&
                AX::GetAccessibilityView(glyph) ==
                    xaml::Automation::Peers::AccessibilityView::Raw &&
                glyph.FontFamily().Source() ==
                    L"ms-appx:///AvenIcons.ttf#Aven Interface Icons",
            "wrong Downloads filter glyph");
    if (editor)
      Require(input == editor && button == filter, "Downloads header replaced");
    editor = input;
    filter = button;
  }

  enum class Results { All, Match, NoMatch, Retired };

  void VerifyGroups(Results state) const {
    const bool yesterday = state == Results::All;
    const bool today = yesterday || state == Results::Match;
    const bool noMatches = state == Results::NoMatch;
    Require(CountText(surface.root, L"Today") == today &&
                CountText(surface.root, L"Yesterday") == yesterday &&
                CountText(surface.root, L"Done.txt") == yesterday &&
                CountText(surface.root, L"R\u00e9sum\u00e9.pdf") == yesterday &&
                CountText(surface.root, L"Cancelled.txt") == yesterday &&
                CountText(surface.root, L"No Matches") == noMatches &&
                CountText(surface.root,
                          L"Try another name, source, or filter.") == noMatches,
            "wrong day groups or search message");
    // The rail's Downloads icon is also present on every Library page.
    Require(CountText(surface.root, L"\uF009") == 1u + noMatches,
            "wrong empty Downloads icon count");
  }

  void Edit(const wchar_t* text, void (Probe::*next)()) {
    Require(pending.empty(), "unexpected marker before search");
    pending = "edit";
    editor.Text(text);
    Later(next);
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
    VerifyHeader(L"");
    VerifyGroups(Results::All);
    Edit(L"Interrupted", &Probe::Match);
  }

  void Match() {
    phase = "Downloads search result";
    if (Await(L"library.clear", &Probe::Match))
      return;
    Require(pending.empty(), "missing first edit");
    VerifyHeader(L"Interrupted");
    VerifyGroups(Results::Match);
    Require(CountText(surface.root, L"Interrupted.zip") == 1 &&
                CountText(surface.root, L"Example.txt") == 0,
            "wrong filtered download rows");
    clear = Ready(L"library.clear");
    Require(AX::GetName(clear) == L"Clear Search", "wrong Clear Search button");
    Edit(L"Interruptedx", &Probe::NoMatches);
  }

  void NoMatches() {
    phase = "Downloads no matches";
    Require(pending.empty(), "missing second edit");
    VerifyHeader(L"Interruptedx");
    VerifyGroups(Results::NoMatch);
    VerifyRows(0);
    Require(Ready(L"library.clear") == clear, "Clear Search replaced");
    Invoke(L"library.clear", "clear", &Probe::Restored);
  }

  void Restored() {
    phase = "Downloads cleared";
    Require(pending.empty(), "missing clear marker");
    VerifyHeader(L"");
    VerifyGroups(Results::All);
    VerifyRows(1);
    xaml::DependencyObject remaining{nullptr};
    Find(surface.root, L"library.clear", remaining);
    Require(!remaining && Ready(spaces) == rail && Ready(back) == exitButton,
            "clear retained or rail replaced");
    Invoke(archive, "archive", &Probe::Spaces);
  }

  void Spaces() {
    phase = "Archived Tabs";
    surface.root.UpdateLayout();
    Button remaining{nullptr};
    FindButton(surface.root, L"Filter Downloads", remaining);
    auto query = surface.Control<Field>(L"library.search");
    Require(!remaining && query != editor &&
                AX::GetName(query) == L"Search Archived Tabs" &&
                query.Text().empty(),
            "Downloads header survived navigation");
    VerifyGroups(Results::Retired);
    filter = clear = nullptr;
    editor = nullptr;
    VerifyRows(0);
    Require(CountText(surface.root, L"\u6771\u4EAC") == 1 &&
                AX::GetItemStatus(Ready(archive)) == L"Selected" &&
                Ready(spaces) == rail && Ready(back) == exitButton,
            "wrong archive content or replaced rail");
    VerifyArchiveRows();
    editor = query;
    Edit(L"Missing", &Probe::EmptyArchive);
  }

  Button VerifyArchiveRows(bool available = true) {
    surface.root.UpdateLayout();
    Button enabled{nullptr}, blocked{nullptr}, other{nullptr};
    FindButton(surface.root, L"Restore \u6771\u4EAC, archive.invalid · recent",
               enabled);
    FindButton(surface.root,
               L"Restore Internal, settings · recent · Unavailable", blocked);
    FindButton(surface.root, L"Restore Archived Tab, archive.invalid · recent",
               other);
    Require(enabled && enabled.IsEnabled() == available && other &&
                other.IsEnabled() == available && enabled.ActualWidth() > 0 &&
                enabled.ActualHeight() >= 52 && blocked &&
                !blocked.IsEnabled() && blocked.ActualHeight() >= 52 &&
                AX::GetHelpText(blocked) ==
                    L"This address or profile is unavailable." &&
                winrt::unbox_value<winrt::hstring>(
                    controls::ToolTipService::GetToolTip(enabled)) ==
                    L"\u6771\u4EAC",
            "wrong archive button state, size, title or unavailable help");
    Require(CountText(enabled, L"\uF0F0") == 1 &&
                CountText(blocked, L"\uF0F0") == 1 &&
                CountText(surface.root, L"\uF0F0") == 3,
            "missing or duplicate archive globes");
    Require(CountText(surface.root, L"archive.invalid  ·  recent") == 2 &&
                CountText(surface.root,
                          L"settings  ·  recent  ·  Unavailable") == 1 &&
                CountText(surface.root, L"\uE777") == 3,
            "wrong archive details or restore glyphs");
    return enabled;
  }

  void EmptyArchive() {
    phase = "Archived Tabs no matches";
    if (Await(L"library.clear", &Probe::EmptyArchive))
      return;
    Require(pending.empty() &&
                surface.Control<Field>(L"library.search") == editor &&
                editor.Text() == L"Missing" &&
                CountText(surface.root, L"\u6771\u4EAC") == 0 &&
                CountText(surface.root, L"No Matches") == 1 &&
                CountText(surface.root, L"Try another search.") == 1 &&
                CountText(surface.root, L"\uE7B8") == 1,
            "wrong empty archive or replaced editor");
    Require(CountText(surface.root, L"\uE777") == 0, "retired restore glyph");
    Require(CountText(surface.root, L"\uF0F0") == 0, "retired archive globe");
    Invoke(L"library.clear", "clear", &Probe::ArchiveRestored);
  }

  void ArchiveRestored() {
    phase = "Archived Tabs cleared";
    Require(pending.empty() &&
                surface.Control<Field>(L"library.search") == editor &&
                editor.Text().empty() &&
                CountText(surface.root, L"\u6771\u4EAC") == 1 &&
                CountText(surface.root, L"No Matches") == 0 &&
                CountText(surface.root, L"Try another search.") == 0 &&
                CountText(surface.root, L"\uE7B8") == 0,
            "archive results did not replace empty message");
    auto row = VerifyArchiveRows();
    unsigned clicks = 0;
    auto revoke = row.Click(winrt::auto_revoke,
                            [&clicks](auto const&, auto const&) { ++clicks; });
    pending = "restore";
    xaml::Automation::Peers::ButtonAutomationPeer(row).Invoke();
    Require(clicks == 1 && !pending.empty() && VerifyArchiveRows(false) == row,
            "expected one deferred restore and disabled retained results");
    Later(&Probe::RestoreDelivered);
  }

  void RestoreDelivered() {
    phase = "Archived Tabs restore";
    Require(pending.empty() && Ready(spaces) == rail &&
                Ready(back) == exitButton &&
                surface.Control<Field>(L"library.search") == editor,
            "restore missing or replaced workspace controls");
    editor = nullptr;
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

    phase = "regular window with footer";
    Attach(aven_footer_probe_create(2));
    NextFooter();
  }

  // Both the snapshot and expected intent have process lifetime.
  std::string_view FooterSample(bool event) const {
    const auto bytes = aven_footer_probe_sample(2, footerStep, event ? 1 : 0);
    Require(bytes.data && bytes.len, "missing regular footer sample");
    return {reinterpret_cast<const char*>(bytes.data), bytes.len};
  }

  void NextFooter() {
    Require(pending.empty(), "missing footer event");
    surface.Snapshot(FooterSample(false));
    Later(&Probe::VerifyFooter);
  }

  void VerifyFooter() {
    phase = "regular footer controls";
    for (auto id : {downloads, createButton, workId, homeId}) {
      if (Await(id, &Probe::VerifyFooter))
        return;
    }
    const auto library = Ready(downloads);
    const auto create = Ready(createButton);
    const auto work = Ready(workId);
    const auto home = Ready(homeId);
    Require(AX::GetName(library) == L"Downloads" &&
                AX::GetName(create) == L"Create New" &&
                AX::GetName(work) == L"Space Work" &&
                AX::GetName(home) == L"Space Home" &&
                AX::GetItemStatus(work) == L"Selected" &&
                AX::GetItemStatus(home).empty(),
            "wrong footer labels or selected Space");
    const auto origin = [&](const Button& button) {
      return button.TransformToVisual(surface.root).TransformPoint({0, 0});
    };
    const auto y = origin(work).Y;
    if (footerStep == 1)
      footerY = y;
    Require(y == footerY, "tab overflow moved the footer");
    for (const auto& button : {library, create, work, home}) {
      Require(button.ActualWidth() == 28 && button.ActualHeight() == 28 &&
                  origin(button).Y == y && y >= 0 && y + 28 <= 670,
              "wrong footer target geometry");
    }
    const bool reversed = footerStep == 2;
    Require(origin(reversed ? create : library).X == 12 &&
                origin(reversed ? library : create).X + 28 == 320 - 12 &&
                origin(work).X + 28 + 8 == origin(home).X &&
                origin(work).X + origin(home).X + 28 == 320,
            "wrong footer order, insets or Space spacing");
    if (footerStep >= 3) {
      Button last{nullptr};
      FindButton(surface.root, L"Page 64", last);
      Require(last && origin(last).Y > y + 28, "missing overflowing tab");
      controls::ScrollViewer list{nullptr};
      using Tree = xaml::Media::VisualTreeHelper;
      for (auto node = Tree::GetParent(last); node;
           node = Tree::GetParent(node)) {
        if ((list = node.try_as<controls::ScrollViewer>()))
          break;
      }
      Require(
          list && list.ViewportHeight() > 0 && list.ScrollableHeight() > 0 &&
              list.TransformToVisual(surface.root).TransformPoint({0, 0}).Y +
                      list.ActualHeight() <=
                  y,
          "missing bounded native tab viewport");
      if (footerStep == 4) {
        retiredHome = home;
        scrolled = list.ViewChanged(winrt::auto_revoke, [this](
                                                            auto const& viewer,
                                                            auto const& event) {
          if (!event.IsIntermediate() &&
              viewer.template as<controls::ScrollViewer>().VerticalOffset() >
                  0) {
            scrolled.revoke();
            Later(&Probe::ScrolledToEnd);
          }
        });
        Require(list.ChangeView(
                    nullptr,
                    winrt::box_value(list.ScrollableHeight())
                        .as<winrt::Windows::Foundation::IReference<double>>(),
                    nullptr, true),
                "tab list scroll rejected");
        return;
      }
    }
    const auto target = footerStep == 1 ? downloads
                        : reversed      ? createButton
                                        : homeId;
    Invoke(target, FooterSample(true), &Probe::FooterDelivered);
  }

  void ScrolledToEnd() {
    phase = "last tab and stationary footer";
    Button last{nullptr};
    FindButton(surface.root, L"Page 64", last);
    Require(last && Ready(homeId) == retiredHome && pending.empty() &&
                retiredHome.TransformToVisual(surface.root)
                        .TransformPoint({0, 0})
                        .Y == footerY,
            "scroll changed footer or triggered action");
    auto y = last.TransformToVisual(surface.root).TransformPoint({0, 0}).Y;
    Require(y >= 0 && y + last.ActualHeight() <= footerY,
            "last tab not revealed");
    ++footerStep;
    surface.Snapshot(FooterSample(false));
    Later(&Probe::ReplayFooter);
  }

  void RequireNoFooter() {
    Require(pending.empty(), "missing or unexpected footer intent");
    surface.root.UpdateLayout();
    for (auto id : {downloads, createButton, workId, homeId}) {
      xaml::DependencyObject found{nullptr};
      Find(surface.root, id, found);
      Require(!found, "retired footer remained visible");
    }
  }

  void FooterDelivered() {
    phase = "consumed footer";
    RequireNoFooter();
    ++footerStep;
    NextFooter();
  }

  void ReplayFooter() {
    phase = "retired regular footer";
    RequireNoFooter();
    xaml::Automation::Peers::ButtonAutomationPeer(retiredHome).Invoke();
    Later(&Probe::FinishFooter);
  }

  void FinishFooter() {
    RequireNoFooter();
    retiredHome = nullptr;
    panel.Children().Clear();
    surface.Dispose();
    StartSetup();
  }

  void StartSetup() {
    phase = composed ? "setup page" : "setup preview";
    setupStep = 1;
    Attach(composed ? aven_setup_page_create(2, setupPage)
                    : aven_setup_probe_create(2, setupPage));
    Check(eidos_windows_host_resize(surface.host, 460, 400));
    NextSetup();
  }

  std::string_view SetupSample(bool event) const {
    const auto sample =
        composed ? aven_setup_page_sample : aven_setup_probe_sample;
    const auto bytes = sample(2, setupPage, setupStep, event ? 1 : 0);
    if (setupStep == 4 && !event) {
      Require(!bytes.len, "nonempty setup retirement");
      return "";
    }
    Require(bytes.data && bytes.len, "missing setup sample");
    return {reinterpret_cast<const char*>(bytes.data), bytes.len};
  }

  void NextSetup() {
    Require(pending.empty(), "missing setup event");
    // Recheck disabled clicks after dispatch, before replacing the controls.
    if (composed && setupStep > 1) {
      if (setup.radioCount)
        setup.VerifyEngines(2, false);
      if (setup.ads && setup.trackers)
        Require(!setup.ads.IsOn() && setup.trackers.IsOn(),
                "disabled setup switch changed after dispatch");
    }
    surface.Snapshot(SetupSample(false));
    Later(&Probe::VerifySetup);
  }

  void VerifySetup() {
    surface.root.UpdateLayout();
    SetupControls next;
    next.Read(surface.root, composed);
    if (!next.loaded) {
      Later(&Probe::VerifySetup);
      return;
    }
    if (setupStep == 4) {
      Require(!next.ads && !next.trackers && !next.defaults &&
                  !next.radioCount && !next.labels && !next.previous &&
                  !next.skip && !next.primary,
              "setup survived clear");
      if (composed)
        TryInactiveSetupAction([this] { ButtonPeer(setup.primary).Invoke(); });
      if (setup.ads)
        setup.ads.IsOn(true);
      if (setup.radioCount) {
        if (composed)
          TryInactiveSetupAction(
              [this] { TogglePeer(setup.engines[4]).Toggle(); });
        else
          TogglePeer(setup.engines[4]).Toggle();
      }
      setup = {};
      Later(&Probe::FinishSetup);
      return;
    }
    const bool finalState = setupStep == 3;
    if (composed)
      VerifyNavigation(next);
    if (setupPage == 1) {
      const bool unavailable = finalState && !composed;
      phase = "setup blocking";
      Require(next.ads && next.trackers && !next.defaults && !next.radioCount &&
                  next.ads != setup.ads && next.trackers != setup.trackers &&
                  next.ads.IsEnabled() == !unavailable &&
                  next.trackers.IsEnabled() == !unavailable &&
                  next.ads.IsOn() == (setupStep == 1) &&
                  next.trackers.IsOn() == !unavailable &&
                  CountText(surface.root, L"Aven Armour") == 1 &&
                  CountText(surface.root, L"\uF1F4") == 1 &&
                  CountText(surface.root,
                            L"Aven Armour is unavailable in this build.") ==
                      unavailable,
              "wrong setup blocking state");
      if (setup.ads)
        setup.ads.IsOn(!setup.ads.IsOn());
    } else if (setupPage == 2) {
      phase = "setup default";
      const auto message =
          setupStep == 1 || (composed && setupStep == 2)
              ? L"Choose Aven for HTTP and HTTPS links in Windows Settings."
          : setupStep == 2
              ? L"Could not open Windows default apps settings."
              : L"Aven is your default browser for HTTP and HTTPS links.";
      Require(!next.ads && !next.trackers && !next.radioCount &&
                  CountText(surface.root, L"Open links in Aven") == 1 &&
                  CountText(surface.root, message) == 1 &&
                  (finalState ? !next.defaults
                              : next.defaults && next.defaults.IsEnabled() &&
                                    next.defaults != setup.defaults &&
                                    CountText(next.defaults,
                                              L"Make Aven Default…") == 1),
              "wrong setup default state");
      if (setup.defaults)
        TryInactiveSetupAction([this] { ButtonPeer(setup.defaults).Invoke(); });
    } else if (setupPage == 3) {
      phase = "setup search";
      Require(!next.ads && !next.trackers && !next.defaults &&
                  CountText(surface.root, L"Choose a search engine") == 1 &&
                  CountText(surface.root, L"Default search engine") == 1 &&
                  next.engines[0] != setup.engines[0],
              "wrong setup search page");
      next.VerifyEngines(setupStep == 1            ? 0
                         : finalState && !composed ? 1
                                                   : 2,
                         true);
      if (composed && setup.radioCount)
        TryInactiveSetupAction(
            [this] { TogglePeer(setup.engines[1]).Toggle(); });
    } else {
      Require(composed && !next.ads && !next.trackers && !next.defaults &&
                  !next.radioCount,
              "unexpected Ready or tour input");
    }
    setup = next;
    Later(composed ? &Probe::EditPage : &Probe::EditSetup);
  }

  void VerifyNavigation(const SetupControls& next) {
    phase = "setup navigation";
    const wchar_t* primary = setupPage == 3 ? L"Save and Continue"
                             : setupPage == 2 && setupStep < 3 ? L"Not Now"
                                                               : L"Continue";
    const wchar_t* help = setupPage == 3   ? L"Choose a search engine"
                          : setupPage == 2 ? L"Open links in Aven"
                                           : L"Aven Armour";
    const wchar_t* previous = L"Back";
    const wchar_t* secondary = L"Skip Setup";
    Require(next.body && next.body.IsLoaded() && next.body.ActualHeight() > 0,
            "missing setup viewport");
    if (setupPage == 5) {
      phase = "setup ready";
      previous = nullptr;
      secondary = L"Take a Tour";
      primary = L"Start Browsing";
      help = L"You’re ready";
      Require(CountText(next.body, help) == 1 &&
                  CountText(next.body,
                            L"Take a short tour now or find it later "
                            L"under Help in the Aven menu.") == 1,
              "wrong Ready captions");
    } else if (setupPage >= 6) {
      const bool replay = setupPage == 7;
      phase = replay ? "setup replay" : "setup tour";
      constexpr struct {
        const wchar_t *step, *title, *detail, *example, *result;
      } lessons[] = {
          {L"Tour  ·  1 of 5", L"Spaces and profiles",
           L"Switch Spaces at the bottom of the sidebar. Use separate profiles "
           L"for different sign-ins.",
           L"Personal", L"Work"},
          {L"Tour  ·  3 of 5", L"Command bar",
           L"Choose New Tab and start typing. Select a matching open tab or "
           L"search the web.",
           L"project", L"Switch to Project notes"},
          {L"Tour  ·  5 of 5", L"Glance",
           L"Choose New Glance from the Aven menu for a separate browsing "
           L"window.",
           L"Your browser", L"Glance"}};
      const auto& lesson = lessons[setupStep - 1];
      help = lesson.title;
      // Glance appears once as the heading and once in the decorative result.
      Require(CountText(next.body, lesson.step) == 1 &&
                  CountText(next.body, lesson.title) ==
                      (setupStep == 3 ? 2u : 1u) &&
                  CountText(next.body, lesson.detail) == 1 &&
                  CountText(next.body, lesson.example) == 1 &&
                  (setupStep == 3 || CountText(next.body, lesson.result) == 1),
              "wrong tour captions or settled examples");
      if (replay && setupStep == 1)
        previous = nullptr;
      secondary = replay ? L"Close Tour" : L"Skip Tour";
      if (setupStep == 3) {
        secondary = nullptr;
        primary = replay ? L"Done" : L"Start Browsing";
      }
    }
    auto bottom =
        next.body.TransformToVisual(surface.root).TransformPoint({0, 0}).Y +
        next.body.ActualHeight();
    auto check = [&](const Button& button, const Button& old,
                     const wchar_t* title) {
      if (!title) {
        Require(!button, "unexpected setup action");
        return;
      }
      Require(button && button != old && button.IsEnabled() &&
                  AX::GetName(button) == title &&
                  CountText(button, title) == 1 && button.ActualHeight() > 0,
              "wrong setup action");
      const auto y =
          button.TransformToVisual(surface.root).TransformPoint({0, 0}).Y;
      Require(y >= bottom, "setup footer not stacked below body");
      bottom = y + button.ActualHeight();
    };
    check(next.previous, setup.previous, previous);
    check(next.skip, setup.skip, secondary);
    check(next.primary, setup.primary, primary);
    Require(bottom <= 400 && AX::GetHelpText(next.primary) == help,
            "wrong setup primary help or bounds");
    for (const auto& old : {setup.previous, setup.skip, setup.primary})
      if (old)
        TryInactiveSetupAction([&] { ButtonPeer(old).Invoke(); });
  }

  void EditPage() {
    Require(pending.empty(), "stale setup page event");
    pending = SetupSample(true);
    if (setupPage == 1 && setupStep == 1)
      SwitchPeer(setup.ads).Toggle();
    else if (setupPage == 2 && setupStep == 2)
      ButtonPeer(setup.defaults).Invoke();
    else if (setupPage == 3 && setupStep == 1)
      TogglePeer(setup.engines[2]).Toggle();
    else if (setupPage == 1)
      ButtonPeer(setupStep == 2 ? setup.previous : setup.skip).Invoke();
    else if ((setupPage == 3 && setupStep == 3) ||
             (setupPage >= 6 && setupStep == 2))
      ButtonPeer(setup.previous).Invoke();
    else if ((setupPage == 5 && setupStep != 2) ||
             (setupPage == 7 && setupStep == 1))
      ButtonPeer(setup.skip).Invoke();
    else
      ButtonPeer(setup.primary).Invoke();
    Require(!pending.empty() &&
                (!setup.previous || !setup.previous.IsEnabled()) &&
                (!setup.skip || !setup.skip.IsEnabled()) &&
                !setup.primary.IsEnabled(),
            "setup navigation not consumed");
    if (setup.ads) {
      Require(!setup.ads.IsEnabled() && !setup.trackers.IsEnabled() &&
                  !setup.ads.IsOn() && setup.trackers.IsOn(),
              "setup switches not consumed");
      TryInactiveSetupAction([this] { SwitchPeer(setup.trackers).Toggle(); });
    }
    if (setup.defaults) {
      Require(!setup.defaults.IsEnabled(), "setup default not consumed");
      TryInactiveSetupAction([this] { ButtonPeer(setup.defaults).Invoke(); });
    }
    if (setup.radioCount) {
      setup.VerifyEngines(2, false);
      TryInactiveSetupAction([this] { TogglePeer(setup.engines[1]).Toggle(); });
    }
    TryInactiveSetupAction([this] { ButtonPeer(setup.primary).Invoke(); });
    ++setupStep;
    Later(&Probe::NextSetup);
  }

  void EditSetup() {
    Require(pending.empty(), "stale setup event");
    if (setupStep < 3) {
      pending = SetupSample(true);
      if (setupPage == 1) {
        SwitchPeer(setupStep == 1 ? setup.ads : setup.trackers).Toggle();
        Require(!setup.ads.IsEnabled() && !setup.trackers.IsEnabled(),
                "setup switches still active");
      } else if (setupPage == 2) {
        ButtonPeer(setup.defaults).Invoke();
        Require(!setup.defaults.IsEnabled(), "setup default still active");
      } else {
        const auto index = setupStep == 1 ? 2u : 1u;
        TogglePeer(setup.engines[index]).Toggle();
        setup.VerifyEngines(index, false);
      }
      Require(!pending.empty(), "expected deferred setup event");
    } else if (setupPage == 1) {
      TryInactiveSetupAction([this] { SwitchPeer(setup.ads).Toggle(); });
      Require(!setup.ads.IsOn(), "disabled setup switch changed");
    } else if (setupPage == 3) {
      TogglePeer(setup.engines[1]).Toggle();
      setup.VerifyEngines(1, true);
    }
    ++setupStep;
    Later(&Probe::NextSetup);
  }

  void FinishSetup() {
    Require(pending.empty(), "retired setup event");
    panel.Children().Clear();
    surface.Dispose();
    if (++setupPage == 4) {
      if (composed) {
        setupPage = 5;  // Ready, first-run tour, replay.
      } else {
        composed = true;
        setupPage = 1;
      }
    } else if (setupPage > 7) {
      Shutdown();
      return;
    }
    StartSetup();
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
