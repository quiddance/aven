#include "SettingsSearchFixture.h"

namespace {
// The separate factory accepts only the two fixtures that have no popup.
struct Probe : HiddenHost<Probe>, SearchSurface {
  int64_t observer{};

  void Mount() {
    auto* app = aven_closed_search_probe_create(Bytes(owner), Bytes(session));
    Require(app, "missing closed header factory");
    surface.Attach(panel, app, this, [](void* context, EidosBytes payload) {
      auto& probe = *static_cast<Probe*>(context);
      Require(payload.data && !probe.expected.empty() &&
                  std::string_view(reinterpret_cast<const char*>(payload.data),
                                   payload.len) == probe.expected,
              "unexpected closed header callback");
      probe.expected.clear();
    });
    Check(eidos_windows_host_resize(surface.host, 640, 360));
    field = surface.Control<Box>(L"SettingsSearch");
    Verify(0);
    observer = field.RegisterPropertyChangedCallback(
        Box::IsSuggestionListOpenProperty(), [](auto const&, auto const&) {
          Finish(1, "unexpected popup property change");
        });
  }

  void Exercise() {
    phase = "closed header Back";
    surface.Snapshot(frames[1]);
    InvokeBack(Verify(2));
    Closed();
    Later(&Probe::Replace);
  }

  void Replace() {
    Require(expected.empty(), "missing scoped Back delivery");
    phase = "closed header replacement";
    surface.Snapshot(frames[4]);
    Verify(5);
    surface.Snapshot("");
    Verify(0);
    Later(&Probe::Done);
  }

  void Done() {
    Verify(0);
    field.UnregisterPropertyChangedCallback(Box::IsSuggestionListOpenProperty(),
                                            observer);
    panel.Children().Clear();
    surface.Dispose();
    Shutdown();
  }
};
}  // namespace

int wmain() {
  RunHidden<Probe>();
  std::fputs("PASS: WinUI closed Settings header, icons, Back and clear\n",
             stderr);
  return 0;
}
