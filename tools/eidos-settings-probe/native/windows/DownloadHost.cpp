#include "WinFixture.h"
#include "../DownloadProbe.h"
#include "DownloadFrames.h"

#include <vector>

namespace {
using AX = xaml::Automation::AutomationProperties;
using View = xaml::Automation::Peers::AccessibilityView;
using Button = controls::Button;
constexpr std::string_view owner = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
constexpr std::string_view token = "AAAAAAAA-BBBB-CCCC-DDDD-000000000011";
struct Choice {
  const wchar_t* name;
  const wchar_t* glyph;
  const char* suffix;
};
constexpr Choice choices[] = {
    {L"Pause Example.txt", L"\uE769", "21|pause"},
    {L"Cancel Example.txt", L"\uE711", "21|cancel"},
    {L"Resume R\u00E9sum\u00E9.pdf", L"\uE768", "22|resume"},
    {L"Cancel R\u00E9sum\u00E9.pdf", L"\uE711", "22|cancel"},
    {L"Resume Interrupted.zip", L"\uE768", "23|resume"},
};

constexpr Choice revealControls[] = {
    {L"Show Row 0 in File Explorer", L"\uE838", "50|reveal"},
    {L"Actions for Row 0", L"\uE712", nullptr},
};

struct Rows {
  std::vector<winrt::hstring> text;
  std::vector<controls::ProgressBar> bars;
  std::vector<Button> buttons;

  void Collect(const xaml::DependencyObject& node) {
    if (auto button = node.try_as<Button>()) {
      buttons.push_back(button);
      return;
    }
    if (auto bar = node.try_as<controls::ProgressBar>()) {
      bars.push_back(bar);
      return;
    }
    if (auto label = node.try_as<controls::TextBlock>()) {
      text.push_back(label.Text());
      return;
    }
    using Tree = xaml::Media::VisualTreeHelper;
    for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
      Collect(Tree::GetChild(node, i));
  }

  void Verify() const {
    const std::vector<winrt::hstring> labels{L"Example.txt",
                                             L"Downloading \u00B7 2 transfers",
                                             L"R\u00E9sum\u00E9.pdf",
                                             L"Paused \u00B7 Size unknown",
                                             L"Interrupted.zip",
                                             L"Interrupted",
                                             L"Done.txt",
                                             L"Completed",
                                             L"Cancelled.txt",
                                             L"Cancelled"};
    Require(text == labels, "wrong download text or order");
    Require(bars.size() == 2, "wrong progress count");
    for (auto bar : bars)
      Require(bar.Minimum() == 0 && bar.Maximum() == 1 &&
                  !bar.IsIndeterminate() &&
                  bar.Visibility() == xaml::Visibility::Visible,
              "wrong progress range or motion");
    Require(bars[0].Value() == 0.25 && AX::GetName(bars[0]) == labels[0] &&
                AX::GetAccessibilityView(bars[0]) != View::Raw,
            "wrong measured progress");
    Require(bars[1].Value() == 0.28 &&
                AX::GetAccessibilityView(bars[1]) == View::Raw,
            "unknown progress must be stationary and decorative");
    VerifyControls(choices);
  }

  void VerifyReveal() const {
    Require(text == std::vector<winrt::hstring>{L"Row 0", L"Completed"} &&
                bars.empty(),
            "wrong completed Library row");
    VerifyControls(revealControls);
  }

  template <size_t N>
  void VerifyControls(const Choice (&expected)[N]) const {
    Require(buttons.size() == N, "wrong action count");
    for (size_t i = 0; i < buttons.size(); ++i) {
      auto button = buttons[i];
      Require(button.IsEnabled() &&
                  button.Visibility() == xaml::Visibility::Visible &&
                  AX::GetName(button) == expected[i].name &&
                  winrt::unbox_value<winrt::hstring>(
                      controls::ToolTipService::GetToolTip(button)) ==
                      expected[i].name,
              "wrong download action name, tooltip or order");
      auto children = button.Content().as<controls::Canvas>().Children();
      Require(children.Size() == 1, "wrong action content");
      auto glyph = children.GetAt(0).as<controls::TextBlock>();
      Require(glyph.Text() == expected[i].glyph &&
                  AX::GetAccessibilityView(glyph) == View::Raw &&
                  glyph.FontFamily().Source() ==
                      L"ms-appx:///AvenIcons.ttf#Aven Interface Icons",
              "wrong download action glyph");
    }
  }
};

using Label = controls::TextBlock;
using Field = controls::TextBox;
using Tree = xaml::Media::VisualTreeHelper;

struct Library {
  Field field{nullptr};
  Button filter{nullptr};
  Button clear{nullptr};
  std::vector<Label> labels;

  static void Glyph(const Label& glyph, const wchar_t* text) {
    Require(glyph.Text() == text &&
                AX::GetAccessibilityView(glyph) == View::Raw &&
                glyph.FontFamily().Source() ==
                    L"ms-appx:///AvenIcons.ttf#Aven Interface Icons",
            "wrong Library glyph");
  }

  void Read(const xaml::DependencyObject& node) {
    if (auto input = node.try_as<Field>()) {
      Require(!field && input.IsEnabled() && !input.IsReadOnly() &&
                  input.PlaceholderText() == L"Search Downloads…" &&
                  AX::GetAutomationId(input) == L"library.search" &&
                  AX::GetName(input) == L"Search Downloads",
              "wrong Library search");
      field = input;
      return;
    }
    if (auto button = node.try_as<Button>()) {
      const auto name = AX::GetName(button);
      bool isFilter = name == L"Filter Downloads";
      auto& slot = isFilter ? filter : clear;
      Require(!slot && (isFilter || name == L"Clear Search") &&
                  button.IsEnabled() &&
                  winrt::unbox_value<winrt::hstring>(
                      controls::ToolTipService::GetToolTip(button)) == name,
              "unexpected Library button or tooltip");
      auto children = button.Content().as<controls::Canvas>().Children();
      Require(children.Size() == 1, "wrong Library button content");
      Glyph(children.GetAt(0).as<Label>(), isFilter ? L"\uF0DB" : L"\uF1F1");
      slot = button;
      return;
    }
    if (auto text = node.try_as<Label>()) {
      labels.push_back(text);
      return;
    }
    Require(!node.try_as<controls::ProgressBar>(),
            "unexpected Library progress");
    for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
      Read(Tree::GetChild(node, i));
  }

  void Verify(const xaml::FrameworkElement& root, bool rows, bool empty) const {
    Require(field && filter && static_cast<bool>(clear) == !empty &&
                field.Text() == (empty ? L"" : L"Example") &&
                labels.size() == 4,
            "missing Library header or incorrect results");
    auto visible = [&](const xaml::FrameworkElement& view) {
      Require(view.ActualWidth() > 0 && view.ActualHeight() > 0,
              "collapsed Library control");
      for (xaml::DependencyObject node = view; node;
           node = Tree::GetParent(node)) {
        if (auto element = node.try_as<xaml::UIElement>())
          Require(element.Visibility() == xaml::Visibility::Visible,
                  "hidden Library control");
        if (node == root)
          return;
      }
      Require(false, "detached Library control");
    };
    visible(field);
    visible(filter);
    if (clear)
      visible(clear);
    for (const auto& label : labels)
      visible(label);
    Glyph(labels[0], L"\uF132");
    if (rows) {
      Require(labels[1].Text() == L"Today" &&
                  AX::GetHeadingLevel(labels[1]) ==
                      xaml::Automation::Peers::AutomationHeadingLevel::Level2 &&
                  labels[2].Text() == L"Example.txt" &&
                  labels[3].Text() == L"Completed",
              "wrong day heading or download row");
    } else {
      Glyph(labels[1], L"\uF009");
      Require(
          labels[2].Text() == (empty ? L"No Downloads Yet" : L"No Matches") &&
              AX::GetLiveSetting(labels[2]) ==
                  xaml::Automation::Peers::AutomationLiveSetting::Polite &&
              labels[3].Text() ==
                  (empty ? L"Your downloaded files will appear here."
                         : L"Try another name, source, or filter."),
          "wrong Library empty message");
    }
    auto y = [&](size_t i) {
      return labels[i].TransformToVisual(root).TransformPoint({0, 0}).Y;
    };
    Require(y(1) + labels[1].ActualHeight() <= y(2) &&
                y(2) + labels[2].ActualHeight() <= y(3),
            "wrong Library result placement");
  }
};

struct Probe : HiddenHost<Probe> {
  FindRoot surface;
  size_t index{};
  bool delivered{}, cleared{};

  bool Reveal() const { return index == std::size(choices); }

  void Empty() {
    Rows rows;
    rows.Collect(surface.root);
    Require(rows.text.empty() && rows.buttons.empty() && rows.bars.empty(),
            "download controls remained");
  }

  void Mount() {
    const EidosBytes windowId{reinterpret_cast<const uint8_t*>(owner.data()),
                              owner.size()};
    auto* app = Reveal() ? aven_download_reveal_probe_create(windowId, 2)
                         : aven_download_probe_create(windowId, 2);
    Require(app != nullptr, "missing download factory");
    surface.Attach(panel, app, this, [](void* context, EidosBytes payload) {
      auto& probe = *static_cast<Probe*>(context);
      Require(payload.data && !probe.delivered &&
                  probe.index <= std::size(choices) && probe.cleared,
              "duplicate or premature download delivery");
      const auto expected = "1|" + std::string(owner) + "|" +
                            std::string(token) +
                            "|AAAAAAAA-BBBB-CCCC-DDDD-0000000000" +
                            (probe.Reveal() ? revealControls[0].suffix
                                            : choices[probe.index].suffix);
      Require(std::string_view(reinterpret_cast<const char*>(payload.data),
                               payload.len) == expected,
              "wrong download scope or decision");
      probe.delivered = true;
    });
    Check(eidos_windows_host_resize(surface.host, 360, 400));
    Empty();
  }

  void Exercise() {
    phase = "download snapshot";
    if (Reveal()) {
      phase = "download Reveal snapshot";
      surface.Snapshot("reveal");
    } else {
      surface.Snapshot(snapshot);
    }
    Rows rows;
    rows.Collect(surface.root);
    if (Reveal())
      rows.VerifyReveal();
    else
      rows.Verify();
    phase = "download invocation";
    auto button = rows.buttons[Reveal() ? 0 : index];
    unsigned clicks = 0;
    auto revoke = button.Click(
        winrt::auto_revoke, [&clicks](auto const&, auto const&) { ++clicks; });
    xaml::Automation::Peers::ButtonAutomationPeer(button).Invoke();
    Require(clicks == 1 && !delivered, "expected one deferred download action");
    for (auto choice : rows.buttons)
      Require(!choice.IsEnabled(), "consumed choice still enabled");
    surface.Snapshot("");
    cleared = true;
    Empty();
    Later(&Probe::Next);
  }

  Field editor{nullptr};
  Button filter{nullptr};
  bool emptyLibrary{};

  void MountLibrary() {
    phase = emptyLibrary ? "empty" : "rows";
    const EidosBytes windowId{reinterpret_cast<const uint8_t*>(owner.data()),
                              owner.size()};
    auto* app = emptyLibrary ? aven_download_empty_probe_create(windowId, 2)
                             : aven_download_filter_probe_create(windowId, 2);
    Require(app != nullptr, "missing Library factory");
    surface.Attach(panel, app, this, [](void*, EidosBytes) {
      Require(false, "unexpected Library intent");
    });
    Check(eidos_windows_host_resize(surface.host, 420, 400));
    surface.Snapshot(phase);
    Later(&Probe::VerifyLibrary);
  }

  void VerifyLibrary() {
    surface.root.UpdateLayout();
    Library library;
    library.Read(surface.root);
    bool rows = !emptyLibrary && !editor;
    library.Verify(surface.root, rows, emptyLibrary);
    if (rows) {
      editor = library.field;
      filter = library.filter;
      phase = "matches";
      surface.Snapshot(phase);
      Later(&Probe::VerifyLibrary);
      return;
    }
    if (!emptyLibrary)
      Require(editor == library.field && filter == library.filter,
              "Library header replaced");
    phase = "Library clear";
    surface.Snapshot("");
    Later(&Probe::ClearLibrary);
  }

  void ClearLibrary() {
    surface.root.UpdateLayout();
    Library library;
    library.Read(surface.root);
    Require(!library.field && !library.filter && !library.clear &&
                library.labels.empty(),
            "Library controls remained");
    panel.Children().Clear();
    surface.Dispose();
    editor = nullptr;
    filter = nullptr;
    if (!emptyLibrary) {
      emptyLibrary = true;
      MountLibrary();
      return;
    }
    Shutdown();
  }

  void Next() {
    Require(delivered, "missing download delivery");
    Empty();
    panel.Children().Clear();
    surface.Dispose();
    if (++index > std::size(choices)) {
      MountLibrary();
      return;
    }
    delivered = cleared = false;
    Mount();
    Later(&Probe::Exercise);
  }
};
}  // namespace

int wmain() {
  RunHidden<Probe>();
  std::fputs("PASS: WinUI Library filter, day, empty states and clear\n",
             stderr);
  std::fputs("PASS: WinUI Library Reveal, scoped delivery and clear\n", stderr);
  std::fputs("PASS: WinUI download rows, progress, scoped controls and clear\n",
             stderr);
  return 0;
}
