// Synthetic Windows regular-window seam. No browser, popup or focus transfer.
#include "../native/WinFixture.h"
#include "../../../platforms/desktop/prototype/workspace.h"
#include "../../../platforms/windows/chromium/ui_bridge.h"

#include <winrt/Windows.Data.Json.h>

extern "C" EidosUi* aven_find_presented_create();

enum class Command : uint32_t { Reject, Edit, Previous, Next, Close };
extern "C" Command aven_probe_find_command(uint64_t generation,
                                           uint64_t revision,
                                           EidosBytes text,
                                           EidosBytes payload);

namespace {
EidosBytes BytesOf(std::string_view text) {
  return {reinterpret_cast<const uint8_t*>(text.data()), text.size()};
}

// The host must invalidate the document even for a same-URL replacement.
// Admission comes from the owner of the popup and competing command surfaces.
struct Owner {
  uint64_t document{};
  bool admitted{};
  bool composing{};
};

struct Scope {
  uint64_t document{}, generation{}, revision{};
  bool operator==(const Scope&) const = default;
};

// One root and callback context per window, all calls on the owning STA.
// The fixture deliberately permits just one native event per dispatcher turn.
class Binding : public FindRoot {
 public:
  void Mount(const controls::StackPanel& panel, aven::UiCallbacks callbacks) {
    callbacks_ = callbacks;
    auto* app = aven_find_presented_create();
    Require(app && callbacks.find && callbacks.dismiss_find,
            "missing Find binding");
    Attach(panel, app, this, [](void* context, EidosBytes bytes) {
      auto& self = *static_cast<Binding*>(context);
      Require(self.host && self.pending_.empty() && bytes.data && bytes.len &&
                  bytes.len <= (1u << 20),
              "unexpected Find delivery");
      self.origin_ = self.scope_;
      self.pending_.assign(reinterpret_cast<const char*>(bytes.data),
                           bytes.len);
    });
  }

  bool pending() const { return !pending_.empty(); }
  Scope scope() const { return scope_; }

  controls::TextBox Editor() const {
    auto field = Control<controls::TextBox>(L"find.query");
    Require(field.FocusState() == xaml::FocusState::Unfocused,
            "unexpected Find focus");
    return field;
  }

  bool Show(Owner owner, bool focus) {
    if (scope_.document != owner.document)
      Hide();
    // A hidden fixture can never grant activation or keyboard focus.
    if (!host || !owner.document || !owner.admitted || owner.composing || focus)
      return false;
    if (scope_.document)
      return true;
    if (scope_.generation == UINT64_MAX)
      return false;
    scope_ = {owner.document, scope_.generation + 1, 1};
    Publish(true, 0, 0);
    root.Visibility(xaml::Visibility::Visible);
    return true;
  }

  void Hide() {
    scope_.document = 0;
    if (root)
      root.Visibility(xaml::Visibility::Collapsed);
  }

  // Only after Desktop::FindSession has matched the renderer request.
  bool Count(Owner owner, Scope request, int total, int active) {
    if (!Current(owner, request) || Editor().Text() != query_)
      return false;
    Publish(false, total, active);
    return true;
  }

  bool Drain(Owner owner) {
    auto payload = std::exchange(pending_, std::string());
    if (payload.empty())
      return false;
    if (!Current(owner, origin_)) {
      // Never resume an older query after a suppressed edit.
      if (host && scope_.document && origin_ == scope_ &&
          Editor().Text() != query_)
        Hide();
      return false;
    }
    const auto text = Editor().Text();
    auto command = aven_probe_find_command(scope_.generation, scope_.revision,
                                           BytesOf(winrt::to_string(text)),
                                           BytesOf(payload));
    switch (command) {
      case Command::Close:
        Hide();
        callbacks_.dismiss_find(callbacks_.context);
        return true;
      case Command::Edit:
        ++scope_.revision;
        query_ = text;
        Publish(false, 0, 0);
        break;
      case Command::Previous:
      case Command::Next:
        if (query_.empty() || text != query_)
          return false;
        break;
      case Command::Reject:
        Hide();
        return false;
    }
    // As in AvenView, the receiver borrows the string only during the call.
    callbacks_.find(callbacks_.context, text.c_str(),
                    command != Command::Previous, command != Command::Edit);
    return true;
  }

 private:
  bool Current(Owner owner, Scope source) {
    if (scope_.document != owner.document)
      Hide();
    return host && owner.document && owner.admitted && !owner.composing &&
           source == scope_ && root.Visibility() == xaml::Visibility::Visible;
  }

  void Publish(bool opening, int total, int active) {
    const bool enabled = !query_.empty();
    std::string frame =
        R"({"generation":)" + std::to_string(scope_.generation) +
        R"(,"query_revision":)" + std::to_string(scope_.revision);
    if (opening) {
      using winrt::Windows::Data::Json::JsonValue;
      frame +=
          R"(,"replace_query":)" +
          winrt::to_string(JsonValue::CreateStringValue(query_).Stringify());
    }
    frame += enabled ? R"(,"previous":true,"next":true)"
                     : R"(,"previous":false,"next":false)";
    frame += R"(,"close":true,"count":")";
    if (enabled)
      frame += std::to_string(active) + " of " + std::to_string(total);
    frame += R"("})";
    Snapshot(frame);
  }

  aven::UiCallbacks callbacks_{};
  Scope scope_, origin_;
  winrt::hstring query_;
  std::string pending_;
};

struct Probe : HiddenHost<Probe> {
  Binding find;
  Owner owner{1, true, false};
  Scope first, reopened;
  unsigned searches{}, dismissals{};
  AvenCoreFindAction action{};
  winrt::hstring query;

  void Mount() {
    aven::UiCallbacks callbacks{};
    callbacks.context = this;
    callbacks.find = [](void* context, const wchar_t* text, bool forward,
                        bool next) {
      auto& self = *static_cast<Probe*>(context);
      self.query = text;
      self.action = aven::desktop::ResolveFindAction(
          winrt::to_string(self.query), forward, next);
      ++self.searches;
    };
    callbacks.dismiss_find = [](void* context) {
      ++static_cast<Probe*>(context)->dismissals;
    };
    find.Mount(panel, callbacks);
  }

  void Exercise() {
    phase = "open Find";
    Require(!find.Show(owner, true) && !find.Show({0, true}, false) &&
                !find.Show({1, false}, false) && find.Show(owner, false),
            "Find admission");
    find.Editor().Text(L"東京");
    Later(&Probe::Search);
  }

  void Search() {
    phase = "search and count";
    Require(find.Drain(owner) && action == AVEN_FIND_SEARCH_INITIAL_FORWARD &&
                query == L"東京" && searches == 1 && !find.Drain(owner),
            "committed search");
    first = find.scope();
    auto editor = find.Editor();
    editor.Select(0, 1);
    Require(find.Count(owner, first, 3, 2) && find.Editor() == editor &&
                editor.SelectionStart() == 0 && editor.SelectionLength() == 1 &&
                editor.Text() == query &&
                find.Control<controls::TextBlock>(L"find.count").Text() ==
                    L"2 of 3",
            "count replaced editor or selection");
    find.Click(L"find.next");
    Later(&Probe::Next);
  }

  void Next() {
    phase = "navigate";
    Require(find.Drain(owner) && action == AVEN_FIND_SEARCH_NEXT_FORWARD &&
                query == L"東京" && searches == 2,
            "next");
    find.Click(L"find.previous");
    Later(&Probe::Previous);
  }

  void Previous() {
    Require(find.Drain(owner) && action == AVEN_FIND_SEARCH_NEXT_BACKWARD &&
                searches == 3,
            "previous");
    find.Click(L"find.next");
    Later(&Probe::Block);
  }

  void Block() {
    phase = "competing surface";
    owner.admitted = false;
    Require(find.pending() && !find.Drain(owner), "blocked popup navigation");
    owner.admitted = true;
    find.Click(L"find.previous");
    Later(&Probe::Compose);
  }

  void Compose() {
    phase = "composition";
    owner.composing = true;
    Require(find.pending() && !find.Drain(owner) && searches == 3,
            "composition navigation");
    owner.composing = false;
    find.Click(L"find.close");
    Later(&Probe::Replace);
  }

  void Replace() {
    phase = "document replaced before Close";
    ++owner.document;
    Require(find.pending() && !find.Count(owner, first, 8, 4) &&
                !find.scope().document && find.Show(owner, false) &&
                !find.Drain(owner) && dismissals == 0 &&
                find.Editor().Text() == L"東京",
            "stale dismissal or lost window query");
    reopened = find.scope();
    find.Editor().Text(L"suppressed");
    Later(&Probe::SuppressEdit);
  }

  void SuppressEdit() {
    phase = "admission withdrawn after edit";
    owner.admitted = false;
    Require(find.pending() && !find.Drain(owner) && !find.scope().document &&
                searches == 3 && dismissals == 0,
            "suppressed edit did not retire opening");
    owner.admitted = true;
    Require(!find.Count(owner, reopened, 3, 2) && find.Show(owner, false) &&
                find.Editor().Text() == L"東京" && searches == 3,
            "retired count or suppressed query survived");
    Later(&Probe::Reopened);
  }

  void Reopened() {
    Require(!find.pending(), "reopening emitted an edit");
    reopened = find.scope();
    find.Editor().Text(L"");
    Later(&Probe::Clear);
  }

  void Clear() {
    phase = "clear";
    Require(find.Drain(owner) && searches == 4 && query.empty() &&
                action == AVEN_FIND_STOP &&
                !find.Count(owner, reopened, 8, 4) &&
                !find.Control<controls::Button>(L"find.next").IsEnabled() &&
                !find.Control<controls::Button>(L"find.previous").IsEnabled(),
            "clear or stale arrows");
    find.Click(L"find.close");
    Later(&Probe::Complete);
  }

  void Complete() {
    phase = "retire";
    Require(find.Drain(owner) && dismissals == 1 && searches == 4 &&
                !find.scope().document && !find.Drain(owner),
            "close must be separate and single use");
    panel.Children().Clear();
    find.Dispose();
    Shutdown();
  }
};
}  // namespace

int wmain() {
  RunHidden<Probe>();
  std::fputs("PASS: WinUI browser Find callback fixture\n", stderr);
  return 0;
}
