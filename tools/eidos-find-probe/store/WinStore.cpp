// Non-shipping integration check. The only destination is the shared
// action resolver, never a browser or a live page.
#include "../native/WinFixture.h"
#include "../../../platforms/desktop/prototype/workspace.h"

#include <winrt/Windows.Data.Json.h>

extern "C" EidosUi* aven_find_presented_create();

namespace {
struct Probe : HiddenHost<Probe> {
  FindRoot find;
  std::string pending;
  std::string query;
  unsigned calls{};

  void Mount() {
    auto* app = aven_find_presented_create();
    Require(app != nullptr, "missing Find factory");
    find.Attach(panel, app, this, [](void* context, EidosBytes bytes) {
      auto& self = *static_cast<Probe*>(context);
      Require(self.find.host && self.pending.empty() && bytes.data && bytes.len,
              "duplicate or unexpected intent");
      self.pending.assign(reinterpret_cast<const char*>(bytes.data), bytes.len);
    });
  }

  controls::TextBox Editor() {
    auto field = find.Control<controls::TextBox>(L"find.query");
    Require(field.FocusState() == xaml::FocusState::Unfocused,
            "unexpected focus");
    return field;
  }

  // Check exact scoped bytes before decoding only the edit or button value.
  void Resolve(std::string_view expected, AvenCoreFindAction result) {
    Require(pending == expected, "missing or incorrectly scoped intent");
    auto payload = winrt::Windows::Data::Json::JsonObject::Parse(
        winrt::to_hstring(pending));
    pending.clear();
    bool step = payload.HasKey(L"action");
    bool forward = true;
    if (step) {
      auto action = payload.GetNamedString(L"action");
      Require(action == L"find.next" || action == L"find.previous",
              "unexpected button");
      forward = action == L"find.next";
    } else {
      query = winrt::to_string(payload.GetNamedString(L"edit"));
    }
    Require(query == winrt::to_string(Editor().Text()),
            "unexpected bound query");
    Require(aven::desktop::ResolveFindAction(query, forward, step) == result,
            "incorrect shared Find action");
    ++calls;
  }

  void Exercise() {
    phase = "initial edit";
    find.Snapshot(
        R"({"generation":1,"query_revision":1,"replace_query":"","count":"","previous":false,"next":false,"close":true})");
    Editor().Text(L"東京");
    Later(&Probe::Search);
  }

  void Search() {
    Resolve(R"({"edit":"東京","generation":1,"query_revision":2})",
            AVEN_FIND_SEARCH_INITIAL_FORWARD);
    find.Snapshot(
        R"({"generation":1,"query_revision":2,"count":"1 of 2","previous":true,"next":true,"close":true})");
    phase = "forward step";
    find.Click(L"find.next");
    Later(&Probe::Next);
  }

  void Next() {
    Resolve(R"({"action":"find.next","generation":1,"query_revision":2})",
            AVEN_FIND_SEARCH_NEXT_FORWARD);
    phase = "backward step";
    find.Click(L"find.previous");
    Later(&Probe::Previous);
  }

  void Previous() {
    Resolve(R"({"action":"find.previous","generation":1,"query_revision":2})",
            AVEN_FIND_SEARCH_NEXT_BACKWARD);
    phase = "whitespace edit";
    Editor().Text(L" ");
    Later(&Probe::Space);
  }

  void Space() {
    Resolve(R"({"edit":" ","generation":1,"query_revision":3})",
            AVEN_FIND_SEARCH_INITIAL_FORWARD);
    phase = "empty edit";
    Editor().Text(L"");
    Later(&Probe::Clear);
  }

  void Clear() {
    Resolve(R"({"edit":"","generation":1,"query_revision":4})", AVEN_FIND_STOP);
    phase = "close";
    find.Click(L"find.close");
    Later(&Probe::Complete);
  }

  void Complete() {
    Require(
        pending == R"({"action":"find.close","generation":1})" && calls == 5,
        "unexpected Close or resolver count");
    panel.Children().Clear();
    find.Dispose();
    Shutdown();
  }
};
}  // namespace

int wmain() {
  RunHidden<Probe>();
  std::fputs(
      "PASS: WinUI Find edits and steps reached AvenCoreDesktopBridge, Close "
      "stayed separate\n",
      stderr);
  return 0;
}
