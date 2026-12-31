#include "SettingsSearchFixture.h"

namespace {
bool popupFailure = false;

void CheckPopup(bool ok, const char* reason) {
  if (!ok) {
    popupFailure = true;
    std::fprintf(stderr, "WinUI check failed %s\n", reason);
  }
}

struct Probe : HiddenHost<Probe>, SearchSurface {
  Item previous{nullptr};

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

  void Observe(const char* step) {
    auto source = field.ItemsSource();
    std::fprintf(stderr,
                 "WinUI %s open=%d source=%d count=%u enabled=%d loaded=%d "
                 "root=%d xaml=%d focus=%d\n",
                 step, field.IsSuggestionListOpen(), bool(source),
                 source ? source.as<Items>().Size() : 0u, field.IsEnabled(),
                 field.IsLoaded(), surface.root.IsLoaded(),
                 bool(field.XamlRoot()), static_cast<int>(field.FocusState()));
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
    InvokeBack(back);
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
