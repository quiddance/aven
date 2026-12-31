#include "WinFixture.h"
#include "../SearchProbe.h"
#include "SearchFrames.h"

namespace {
using AX = xaml::Automation::AutomationProperties;
using Box = controls::AutoSuggestBox;
using Button = controls::Button;
using Item = controls::ListViewItem;
using Peer = xaml::Automation::Peers::ButtonAutomationPeer;
using Items = winrt::Windows::Foundation::Collections::IVector<
    winrt::Windows::Foundation::IInspectable>;
constexpr std::string_view owner = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
constexpr std::string_view session = "AAAAAAAA-BBBB-CCCC-DDDD-000000000003";
static_assert(std::size(frames) == 5);

EidosBytes Bytes(std::string_view value) {
  return {reinterpret_cast<const uint8_t*>(value.data()), value.size()};
}

void Locate(const xaml::DependencyObject& node, Button& back) {
  if (node.try_as<Box>())
    return;
  if (auto button = node.try_as<Button>()) {
    Require(!back && AX::GetName(button) == L"Back",
            "unexpected header button");
    back = button;
    return;
  }
  using Tree = xaml::Media::VisualTreeHelper;
  for (int i = 0; i < Tree::GetChildrenCount(node); ++i)
    Locate(Tree::GetChild(node, i), back);
}

bool popupFailure = false;

void CheckPopup(bool ok, const char* reason) {
  if (!ok) {
    popupFailure = true;
    std::fprintf(stderr, "WinUI missing %s\n", reason);
  }
}

struct Probe : HiddenHost<Probe> {
  FindRoot surface;
  Box field{nullptr};
  Item previous{nullptr};
  std::string expected;

  void Mount() {
    auto* app = aven_search_probe_create(Bytes(owner), Bytes(session));
    Require(app, "missing search factory");
    surface.Attach(panel, app, this, [](void* context, EidosBytes payload) {
      auto& probe = *static_cast<Probe*>(context);
      Require(payload.data, "missing callback data");
      auto event = std::string_view(reinterpret_cast<const char*>(payload.data),
                                    payload.len);
      if (event == "hidden:1" || event == "hidden:4" || event == "visible:1" ||
          event == "visible:4") {
        std::fprintf(stderr, "WinUI %.*s\n", static_cast<int>(event.size()),
                     event.data());
        CheckPopup(event == probe.expected, "expected visibility callback");
        probe.expected.clear();
        return;
      }
      Require(!probe.expected.empty() &&
                  std::string_view(reinterpret_cast<const char*>(payload.data),
                                   payload.len) == probe.expected,
              "unexpected Settings search callback");
      probe.expected.clear();
    });
    Check(eidos_windows_host_resize(surface.host, 640, 360));
    field = surface.Control<Box>(L"SettingsSearch");
    Verify(0);
  }

  Button Verify(unsigned revision) {
    Require(field == surface.Control<Box>(L"SettingsSearch") &&
                field.IsEnabled() == (revision != 0) &&
                field.PlaceholderText() == L"Find a setting" &&
                AX::GetName(field) == L"Find a setting" &&
                !field.UpdateTextOnSelect() && field.Text().empty(),
            "wrong editor identity, name, state or query");
    Button back{nullptr};
    Locate(surface.root, back);
    if (!revision) {
      Require(!back, "Back survived clear");
    } else {
      Require(back && back.IsEnabled() == (revision != 1),
              "wrong Back availability");
      auto content = back.Content().as<controls::Canvas>().Children();
      Require(content.Size() == 1, "wrong Back content");
      auto glyph = content.GetAt(0).as<controls::TextBlock>();
      Require(glyph.Text() == L"\uF018" &&
                  glyph.FontFamily().Source() ==
                      L"ms-appx:///AvenIcons.ttf#Aven Interface Icons" &&
                  AX::GetAccessibilityView(glyph) ==
                      xaml::Automation::Peers::AccessibilityView::Raw,
              "wrong decorative Back glyph");
    }
    if (revision == 0 || revision == 2 || revision == 5)
      Closed();
    return back;
  }

  void Closed() {
    Require(!field.IsSuggestionListOpen() && !field.ItemsSource(),
            "stale suggestions");
  }

  void Observe(const char* step) {
    auto source = field.ItemsSource();
    std::fprintf(stderr,
                 "WinUI %s open=%d source=%d count=%u enabled=%d loaded=%d "
                 "root=%d xaml=%d\n",
                 step, field.IsSuggestionListOpen(), bool(source),
                 source ? source.as<Items>().Size() : 0u, field.IsEnabled(),
                 field.IsLoaded(), surface.root.IsLoaded(),
                 bool(field.XamlRoot()));
  }

  Item Rows(std::initializer_list<const wchar_t*> names, bool enabled) {
    Observe("snapshot");
    CheckPopup(field.IsSuggestionListOpen() && field.ItemsSource(),
               "list did not open");
    if (!field.ItemsSource())
      return nullptr;
    auto rows = field.ItemsSource().as<Items>();
    Require(rows.Size() == names.size(), "wrong suggestion count");
    unsigned i = 0;
    Item first{nullptr};
    for (auto name : names) {
      auto item = rows.GetAt(i++).as<Item>();
      Require(item != previous && item != first && AX::GetName(item) == name &&
                  winrt::unbox_value<winrt::hstring>(item.Content()) == name &&
                  item.IsEnabled() == enabled,
              "wrong suggestion identity, order or availability");
      if (!enabled)
        Require(!item.IsTabStop() && !item.IsHitTestVisible(),
                "interactive empty state");
      if (!first)
        first = item;
    }
    return first;
  }

  void Exercise() {
    phase = "first search";
    expected = "visible:1";
    surface.Snapshot(frames[0]);
    Verify(1);
    previous = Rows({L"Content blocking  \u00B7  Privacy",
                     L"Site exceptions  \u00B7  Privacy"},
                    true);
    Later(&Probe::Dismiss);
  }

  void Dismiss() {
    Observe("settled");
    CheckPopup(expected.empty() && field.IsSuggestionListOpen(),
               "missing open observation");
    expected = "hidden:1";
    field.IsSuggestionListOpen(false);
    Later(&Probe::Back);
  }

  void Back() {
    phase = "Back invocation";
    Observe("dismissed");
    CheckPopup(expected.empty(), "dismissal");
    Closed();
    surface.Snapshot(frames[1]);
    auto back = Verify(2);
    expected =
        "1|" + std::string(owner) + "|" + std::string(session) + "|2|back";
    Peer(back).Invoke();
    Require(!expected.empty() && !back.IsEnabled(),
            "Back was not consumed before callback");
    Later(&Probe::Replace);
  }

  void Replace() {
    phase = "empty and replacement";
    Require(expected.empty(), "missing scoped Back callback");
    expected = "visible:4";
    surface.Snapshot(frames[2]);
    auto stale = Verify(3);
    auto empty = Rows({L"No matching settings"}, false);
    surface.Snapshot(frames[3]);
    Require(Verify(4) != stale, "retargeted stale Back");
    auto next = Rows({L"Search  \u00B7  Profiles",
                      L"Command bar search providers  \u00B7  Profiles"},
                     true);
    CheckPopup(next && next != empty, "retargeted empty state");
    if (stale.IsEnabled())
      Peer(stale).Invoke();
    Later(&Probe::Clear);
  }

  void Clear() {
    phase = "retirement";
    Observe("replacement");
    CheckPopup(expected.empty() && field.IsSuggestionListOpen(),
               "replacement observation");
    surface.Snapshot(frames[4]);
    Verify(5);
    surface.Snapshot("");
    Verify(0);
    Later(&Probe::Done);
  }

  void Done() {
    Verify(0);
    panel.Children().Clear();
    surface.Dispose();
    Shutdown();
  }
};
}  // namespace

int wmain() {
  RunHidden<Probe>();
  if (popupFailure) {
    std::fputs("FAIL: Settings popup observations after Back and clear\n",
               stderr);
    return 1;
  }
  std::fputs("PASS: WinUI Settings search rows, dismissal, Back and clear\n",
             stderr);
  return 0;
}
