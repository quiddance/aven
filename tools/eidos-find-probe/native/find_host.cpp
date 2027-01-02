#include "WinFixture.h"

namespace {
struct Surface : FindRoot {
  std::string expected;
  std::string current;
  unsigned accepted{}, stale{};
  unsigned received{};

  void Mount(const controls::StackPanel& panel) {
    Attach(panel, nullptr, this, [](void* context, EidosBytes bytes) {
      auto& surface = *static_cast<Surface*>(context);
      Require(surface.host && !surface.expected.empty() && bytes.data &&
                  std::string_view(reinterpret_cast<const char*>(bytes.data),
                                   bytes.len) == surface.expected,
              "unexpected or misrouted Find intent");
      if (!surface.current.empty()) {
        if (surface.expected == surface.current)
          ++surface.accepted;
        else
          ++surface.stale;
      }
      surface.expected.clear();
      ++surface.received;
    });
  }
  void Verify(const wchar_t* query,
              const wchar_t* count,
              bool previous,
              bool next,
              bool close) const {
    Require(Control<controls::TextBox>(L"find.query").Text() == query &&
                Control<controls::TextBlock>(L"find.count").Text() == count,
            "unexpected Find text");
    Require(
        Control<controls::Button>(L"find.previous").IsEnabled() == previous &&
            Control<controls::Button>(L"find.next").IsEnabled() == next &&
            Control<controls::Button>(L"find.close").IsEnabled() == close,
        "unexpected Find availability");
  }

  void Invoke(const wchar_t* id, std::string_view intent) {
    Require(expected.empty(), "previous intent pending");
    expected = intent;
    Click(id);
    Require(!expected.empty(), "intent delivered synchronously");
  }

  // Use literal JSON number tokens. A double would merge the adjacent tags.
  void Replace(const char* tags, const char* query) {
    auto editor = Control<controls::TextBox>(L"find.query");
    auto next = Control<controls::Button>(L"find.next");
    Snapshot(
        std::string("{") + tags + R"(,"replace_query":")" + query +
        R"(","count":"1 of 2","previous":false,"next":true,"close":true})");
    Require(root == eidos_windows_root(host) &&
                editor == Control<controls::TextBox>(L"find.query") &&
                next == Control<controls::Button>(L"find.next"),
            "scoped snapshot replaced controls");
    Verify(winrt::to_hstring(query).c_str(), L"1 of 2", false, true, true);
    current = std::string(R"({"action":"find.next",)") + tags + "}";
  }
};
struct Probe : HiddenHost<Probe> {
  Surface one, two;
  void Mount() {
    phase = "first root";
    one.Mount(panel);
    phase = "second root";
    two.Mount(panel);
  }
  void Exercise() {
    phase = "snapshot checks";
    Require(one.root != two.root && one.root.XamlRoot() && two.root.XamlRoot(),
            "expected two attached roots");
    one.Verify(L"", L"", false, false, false);
    two.Verify(L"", L"", false, false, false);
    auto editor = one.Control<controls::TextBox>(L"find.query");
    Require(editor != two.Control<controls::TextBox>(L"find.query"),
            "shared editor");
    one.Snapshot(
        R"({"replace_query":"alpha","count":"1 of 2","previous":false,"next":true,"close":true})");
    one.Snapshot(
        R"({"count":"2 of 3","previous":true,"next":true,"close":true})");
    Require(editor == one.Control<controls::TextBox>(L"find.query"),
            "snapshot replaced editor");
    Check(eidos_windows_host_resize(one.host, 480, 72));
    Require(editor == one.Control<controls::TextBox>(L"find.query"),
            "resize replaced editor");
    constexpr uint8_t invalid[] = {'{'};
    Require(
        eidos_windows_host_snapshot(one.host, {invalid, sizeof invalid}) == 0,
        "malformed snapshot accepted");
    Require(one.root == eidos_windows_root(one.host) &&
                editor == one.Control<controls::TextBox>(L"find.query"),
            "bad snapshot replaced root or editor");
    one.Verify(L"alpha", L"2 of 3", true, true, true);
    two.Verify(L"", L"", false, false, false);
    phase = "Next";
    one.Invoke(L"find.next", R"({"action":"find.next"})");
    Later(&Probe::CloseFirst);
  }

  void CloseFirst() {
    Require(one.received == 1 && !two.received, "missing Next intent");
    phase = "Close";
    one.Invoke(L"find.close", R"({"action":"find.close"})");
    Later(&Probe::UseSibling);
  }

  void UseSibling() {
    Require(one.received == 2 && !two.received, "missing Close intent");
    phase = "sibling after disposal";
    panel.Children().RemoveAt(0);
    one.Dispose();
    two.Snapshot(
        R"({"replace_query":"beta","count":"2 of 2","previous":true,"next":false,"close":true})");
    two.Verify(L"beta", L"2 of 2", true, false, true);
    two.Invoke(L"find.previous", R"({"action":"find.previous"})");
    Later(&Probe::StartScoped);
  }

  void StartScoped() {
    Require(one.received == 2 && two.received == 1, "missing Previous intent");
    phase = "delayed generation";
    two.Replace(R"("generation":1)", "first");
    Switch(R"("generation":2)", "second");
  }

  void Switch(const char* tags, const char* query) {
    two.Invoke(L"find.next", two.current);
    two.Replace(tags, query);
    Require(!two.expected.empty() && two.expected != two.current,
            "callback ran during replacement or tags unchanged");
    Later(&Probe::CheckStale);
  }

  void CheckStale() {
    Require(two.expected.empty() && two.stale == two.accepted + 1,
            "missing delayed action or accepted stale action");
    two.Invoke(L"find.next", two.current);
    Later(&Probe::CheckCurrent);
  }

  void CheckCurrent() {
    Require(two.expected.empty() && two.accepted == two.stale,
            "missing or rejected current action");
    if (two.accepted == 1) {
      phase = "delayed query revision";
      two.Replace(
          R"("generation":18446744073709551614,"query_revision":18446744073709551614)",
          "before");
      Switch(
          R"("generation":18446744073709551614,"query_revision":18446744073709551615)",
          "after");
    } else if (two.accepted == 2) {
      phase = "delayed document change";
      Switch(
          R"("generation":18446744073709551615,"query_revision":18446744073709551615)",
          "rebound");
    } else {
      Later(&Probe::Complete);
    }
  }

  void Complete() {
    Require(one.received == 2 && two.received == 7 && two.accepted == 3 &&
                two.stale == 3,
            "unexpected scoped intent totals");
    panel.Children().Clear();
    two.Dispose();
    Shutdown();
  }
};
}  // namespace
int wmain() {
  RunHidden<Probe>();
  std::fputs(
      "PASS: two hidden WinUI Find roots, snapshots, routing and disposal\n",
      stderr);
  std::fputs(
      "PASS: delayed Find generations and query revisions retained exact "
      "UInt64 tags\n",
      stderr);
  return 0;
}
