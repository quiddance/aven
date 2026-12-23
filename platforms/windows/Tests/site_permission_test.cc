// Non-window peers for site_permission_test.py. The .inc files contain the
// production methods extracted into a disposable directory by that runner.
#include <cassert>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <utility>
#include <variant>
#include <vector>

namespace base {
template <class T>
struct AutoReset {
  T* location;
  T previous;
  AutoReset(T* ptr, T value)
      : location(ptr), previous(std::exchange(*ptr, value)) {}
  ~AutoReset() { *location = previous; }
};
struct TimeTicks {
  static int Now() { return now; }
  static inline int now = 0;
};
int Milliseconds(int n) {
  return n;
}

template <class T>
struct WeakPtr {
  T* value = nullptr;
  std::weak_ptr<int> lifetime;
  WeakPtr(T* p = nullptr) : value(p), lifetime(p ? p->life : nullptr) {}
  T* get() const { return lifetime.expired() ? nullptr : value; }
  T* operator->() const { return get(); }
  explicit operator bool() const { return get() != nullptr; }
};
template <class T>
struct WeakPtrFactory {
  T* owner;
  WeakPtr<T> GetWeakPtr() { return owner; }
};
}  // namespace base

using GURL = int;
namespace url {
struct Origin {
  int id = 1;
  static Origin Create(GURL n) { return {n}; }
  bool opaque() const { return !id; }
  GURL GetURL() const { return id; }
  bool operator==(const Origin&) const = default;
};
}  // namespace url

namespace content {
enum class Visibility { VISIBLE, OCCLUDED, HIDDEN };
struct RenderFrameHost;
struct WeakDocumentPtr {
  base::WeakPtr<RenderFrameHost> frame;
  RenderFrameHost* AsRenderFrameHostIfValid() const { return frame.get(); }
};
struct RenderFrameHost {
  int id;
  url::Origin origin;
  RenderFrameHost* main = this;
  bool active = true, live = true, error = false;
  std::shared_ptr<int> life = std::make_shared<int>();
  RenderFrameHost* GetMainFrame() { return main; }
  WeakDocumentPtr GetWeakDocumentPtr() { return {this}; }
  url::Origin GetLastCommittedOrigin() { return origin; }
  int GetGlobalId() { return id; }
  bool IsActive() { return active; }
  bool IsRenderFrameLive() { return live; }
  bool IsErrorDocument() { return error; }
  void Navigate() { life = std::make_shared<int>(); }
};
struct WebContents {
  RenderFrameHost* frame;
  Visibility visibility = Visibility::VISIBLE;
  bool destroying = false;
  std::shared_ptr<int> life = std::make_shared<int>();
  RenderFrameHost* GetPrimaryMainFrame() { return frame; }
  Visibility GetVisibility() { return visibility; }
  bool IsBeingDestroyed() { return destroying; }
};
}  // namespace content

enum class ContentSettingsType { NORMAL, GEOLOCATION_WITH_OPTIONS };
struct GeolocationPromptOptions {
  int accuracy;
};
using PromptOptions = std::variant<std::monostate, GeolocationPromptOptions>;
struct SitePermissionPrompt;
struct Delegate;
namespace permissions {
struct PermissionRequest {
  int type = 1, frame_id, principal;
  uint64_t aven_owner_ = 0;
  content::WeakDocumentPtr aven_document_;
  std::shared_ptr<int> life = std::make_shared<int>();
  base::WeakPtrFactory<PermissionRequest> weak_factory_{this};
  PermissionRequest(content::RenderFrameHost* frame, int origin)
      : frame_id(frame->id), principal(origin) {
    BindAvenDocument(frame->GetWeakDocumentPtr(), 8);
  }
  bool cancelled = false;
  void Cancelled() { cancelled = true; }
  int get_requesting_frame_id() { return frame_id; }
  int requesting_origin() { return principal; }
  int request_type() { return type; }
  ContentSettingsType GetContentSettingsType() {
    return type == 3 ? ContentSettingsType::GEOLOCATION_WITH_OPTIONS
                     : ContentSettingsType::NORMAL;
  }
#include "request.inc"
};
struct PermissionPrompt {
  using Delegate = ::Delegate;
};
std::optional<int> RequestTypeToContentSettingsType(int n) {
  return n < 0 ? std::nullopt : std::make_optional(n);
}
struct PermissionUtil {
  static bool DoesSupportTemporaryGrants(int n) { return n == 1 || n == 3; }
};
}  // namespace permissions

struct Delegate {
  SitePermissionPrompt* current = nullptr;
  content::WebContents* page = nullptr;
  int origin = 1, response = -1, calls = 0, shown = 0, dismiss_on_close = 0,
      decided = 0, accuracy = -1;
  std::shared_ptr<int> life = std::make_shared<int>();
  std::vector<std::unique_ptr<permissions::PermissionRequest>> requests;
  std::unique_ptr<SitePermissionPrompt>* retire = nullptr;
  auto* GetCurrentPrompt() { return current; }
  auto* GetAssociatedWebContents() { return page; }
  auto& Requests() { return requests; }
  GURL GetEmbeddingOrigin() { return origin; }
  GURL GetRequestingOrigin() { return requests.front()->requesting_origin(); }
  int GetInitialGeolocationAccuracySelection() { return 42; }
  void SetPromptShown() { ++shown; }
  void SetDismissOnTabClose() { ++dismiss_on_close; }
  void SetDecisionTime() { ++decided; }
  void Reply(int, const PromptOptions&);
  void Accept(const PromptOptions& p) { Reply(1, p); }
  void AcceptThisTime(const PromptOptions& p) { Reply(2, p); }
  void Deny(const PromptOptions& p) { Reply(3, p); }
  void Dismiss(const PromptOptions& p) { Reply(0, p); }
  void Ignore(const PromptOptions& p) { Reply(4, p); }
};

namespace permissions {
struct PermissionRequestManager : ::Delegate {
  static inline PermissionRequestManager* instance = nullptr;
  static PermissionRequestManager* FromWebContents(content::WebContents* page) {
    return instance && instance->page == page ? instance : nullptr;
  }
  uint64_t aven_owner_ = 8;
  bool can_preempt_current_request_ = true;
  bool ignore_callbacks_from_prompt_ = false;
  base::WeakPtr<SitePermissionPrompt> view_;
  std::vector<std::unique_ptr<PermissionRequest>>& requests_ = requests;
  int cancellations = 0, finalized = 0;
  std::function<void()> during_cancel;

  void CancelStaleAvenPrompt(const PermissionPrompt* expected);
  void CancelRequestIncludingDuplicates(PermissionRequest* request) {
    assert(!can_preempt_current_request_ && !request->cancelled);
    request->Cancelled();
    ++cancellations;
    if (during_cancel)
      during_cancel();
  }
  void FinalizeCurrentRequests();
};
}  // namespace permissions

#include "documents.inc"

struct SitePermissionPage {
  uint64_t owner = 8;
  base::WeakPtr<SitePermissionPrompt> prompt;
  void Refresh() {}
  static inline SitePermissionPage* instance;
  static SitePermissionPage* Get(content::WebContents*) { return instance; }
};
struct SitePermissionPrompt : permissions::PermissionPrompt {
  std::shared_ptr<int> life = std::make_shared<int>();
  base::WeakPtr<content::WebContents> page_;
  SitePermissionDocuments documents_;
  SitePermissionPage* state_;
  base::WeakPtr<Delegate> delegate_;
  bool answered_ = false, shown_ = false;
  int shown_at_ = 0;
  uint64_t token() const { return 7; }
  SitePermissionPrompt(Delegate* d, SitePermissionPage* state)
      : page_(d->page), documents_(d->page, d), state_(state), delegate_(d) {
    state->prompt = this;
    d->current = this;
  }
#include "prompt.inc"
};
void Delegate::Reply(int value, const PromptOptions& p) {
  response = value;
  ++calls;
  if (auto* g = std::get_if<GeolocationPromptOptions>(&p))
    accuracy = g->accuracy;
  if (retire)
    retire->reset();
}

namespace permissions {
void PermissionRequestManager::FinalizeCurrentRequests() {
  ++finalized;
  current = nullptr;
  view_ = nullptr;
  requests_.clear();
  if (retire)
    retire->reset();
}
#include "cancel.inc"
}  // namespace permissions

struct Fixture {
  content::RenderFrameHost main{1, {1}}, child{2, {2}, &main},
      other{3, {2}, &main};
  content::WebContents page{&main};
  permissions::PermissionRequestManager d;
  SitePermissionPage state;
  std::unique_ptr<SitePermissionPrompt> prompt;
  Fixture(bool embedded = false,
          bool delegated = false,
          bool group = false,
          bool stale = false) {
    SitePermissionPage::instance = &state;
    d.page = &page;
    permissions::PermissionRequestManager::instance = &d;
    auto* source = embedded ? &child : &main;
    for (int i = 0; i < (group ? 2 : 1); ++i)
      d.requests.push_back(std::make_unique<permissions::PermissionRequest>(
          source, delegated ? 1 : source->origin.id));
    if (stale)
      source->Navigate();
    prompt = std::make_unique<SitePermissionPrompt>(&d, &state);
    d.view_ = prompt.get();
  }
  void Open() {
    assert(prompt->Current());
    prompt->Shown();
    assert(d.shown == 1 && d.dismiss_on_close == 1);
    assert(!prompt->CanDecide());
    base::TimeTicks::now += 499;
    prompt->Respond(1);
    assert(d.calls == 0);
    ++base::TimeTicks::now;
    assert(prompt->CanDecide());
  }
};

using HWND = int;
enum class SitePermissionDecision { kDismiss, kAllow, kAllowOnce, kBlock };
struct Target {
  base::WeakPtr<content::WebContents> page;
  int id = 1;
};
struct Window : Fixture {
  std::shared_ptr<int> life = std::make_shared<int>();
  base::WeakPtrFactory<Window> weak_factory_{this};
  std::optional<Target> target = Target{&page};
  std::optional<Target> pinned_page_action_target_ = target;
  base::WeakPtr<SitePermissionPrompt> pinned_permission_ = prompt.get();
  bool available = true, mounted = true, space = true, foreground = true;
  bool accessible = true;
  bool split_layout_ = false;
  HWND host_ = 10;
  std::function<void()> on_close;
  Window* pinned_page_actions_ = this;
  bool can_act(HWND, int) { return foreground; }
  int PresentationContext() { return 0; }
  std::function<bool(HWND)> can_use_page_history_ = [this](HWND) {
    return available;
  };
  bool InActiveSpace(content::WebContents*) const { return space; }
  bool RegularPageMounted(content::WebContents*) const { return mounted; }
  bool IsWorkspacePageAccessible(content::WebContents*) const {
    return accessible;
  }
  HWND GetForegroundWindow() { return foreground ? host_ : 0; }
  auto CurrentPinnedPageActionTarget() { return target; }
  bool SamePinnedPageActionTarget(Target a, Target b) { return a.id == b.id; }
  void ClosePinnedPageActions(bool) {
    pinned_page_action_target_.reset();
    if (on_close)
      on_close();
  }
  void UpdatePinnedPageActions() {}
#include "owner.inc"
};

struct Queue {
  using Request = permissions::PermissionRequest;
  uint64_t aven_owner_ = 8;
  std::vector<std::unique_ptr<Request>> requests_;
  void Attach(Request* request, content::RenderFrameHost* source_frame) {
#include "attach.inc"
  }
  void Duplicate(Request* request, content::RenderFrameHost* source_frame) {
    auto* existing_request = requests_.front().get();
#include "duplicate.inc"
  }
  bool ShouldGroupRequests(Request*, Request*) { return true; }
  bool Group(Request* front) {
#include "group.inc"
    return true;
  }
};

void CheckQueue() {
  Fixture f(true, true);
  Queue q;
  q.requests_ = std::move(f.d.requests);
  Queue::Request same(&f.child, 1), sibling(&f.other, 1);
  q.Duplicate(&same, &f.child);
  assert(!same.cancelled && q.Group(&same));
  q.Duplicate(&sibling, &f.other);
  assert(sibling.cancelled && !q.Group(&sibling));
  f.child.Navigate();
  Queue::Request retry(&f.child, 1);
  q.Duplicate(&retry, &f.child);
  assert(retry.cancelled && !q.Group(&retry));
  ++q.aven_owner_;
  q.Attach(&retry, &f.child);
  assert(retry.AvenDocument(q.aven_owner_) == &f.child);
  assert(!retry.AvenDocument(q.aven_owner_ - 1));
  q.aven_owner_ = 0;
  Queue::Request unbound(&f.child, 1);
  q.Duplicate(&unbound, &f.other);
  assert(!unbound.cancelled && q.Group(&unbound));
}

void CheckStaleCancellation() {
  Fixture f(true, true, true, true);
  assert(!f.d.shown);
  auto& manager = f.d;
  // A new window may already own the page. The old group still needs retiring.
  ++manager.aven_owner_;
  ++f.state.owner;
  manager.CancelStaleAvenPrompt(nullptr);
  permissions::PermissionPrompt unrelated;
  manager.CancelStaleAvenPrompt(&unrelated);
  manager.aven_owner_ = 0;
  f.prompt->Refresh();
  manager.aven_owner_ = f.state.owner;
  manager.can_preempt_current_request_ = false;
  f.prompt->Refresh();
  manager.can_preempt_current_request_ = true;
  manager.ignore_callbacks_from_prompt_ = true;
  f.prompt->Refresh();
  manager.ignore_callbacks_from_prompt_ = false;
  permissions::PermissionRequestManager different;
  different.page = &f.page;
  different.view_ = f.prompt.get();
  different.CancelStaleAvenPrompt(f.prompt.get());
  assert(!different.finalized);
  different.requests.push_back(
      std::make_unique<permissions::PermissionRequest>(&f.child, 1));
  permissions::PermissionRequestManager::instance = &different;
  f.prompt->Refresh();
  assert(!different.cancellations && !different.finalized);
  permissions::PermissionRequestManager::instance = &manager;
  assert(!manager.cancellations && !manager.finalized && !f.prompt->answered_);
  // A cancellation callback can reenter the timer. The group must finish once.
  manager.during_cancel = [&] {
    if (manager.cancellations == 1)
      f.prompt->Refresh();
  };
  manager.retire = &f.prompt;
  f.prompt->Refresh();
  assert(!f.prompt && manager.can_preempt_current_request_);
  assert(manager.cancellations == 2 && manager.finalized == 1);
  assert(!manager.calls && !manager.decided && manager.response == -1);
}

int main() {
  CheckQueue();
  CheckStaleCancellation();
  for (int decision : {0, 1, 2, 3, 4, -1}) {
    Fixture f;
    f.Open();
    f.prompt->Respond(decision);
    assert(f.d.calls == (decision >= 0 && decision <= 3 ? 1 : 0));
    if (f.d.calls) {
      assert(f.d.response == decision && f.d.decided == 1);
      f.prompt->Respond(1);
      f.prompt->Respond(0);
      assert(f.d.calls == 1);
    }
  }
  for (bool delegated : {false, true}) {
    Fixture f(true, delegated, true);
    f.Open();
    assert(f.prompt->RequestingOrigin() == 2);
    f.d.retire = &f.prompt;
    f.prompt->Respond(2);
    assert(!f.prompt && f.d.response == 2 && f.d.calls == 1);
  }
  auto refuse = [](auto change) {
    Fixture f(true, true, true);
    f.Open();
    change(f);
    f.prompt->Respond(2);
    f.prompt->Refresh();
    assert(f.d.calls == 0);
  };
  refuse([](Fixture& f) { f.prompt->page_ = nullptr; });
  refuse([](Fixture& f) { f.prompt->state_ = nullptr; });
  refuse([](Fixture& f) { f.prompt->delegate_ = nullptr; });
  refuse([](Fixture& f) { f.d.current = nullptr; });
  refuse([](Fixture& f) { f.d.requests.clear(); });
  refuse([](Fixture& f) { f.d.page = nullptr; });
  refuse([](Fixture& f) { f.prompt->shown_ = false; });
  refuse([](Fixture& f) { f.prompt->answered_ = true; });
  refuse([](Fixture& f) { f.d.requests.back()->type = 0; });
  refuse([](Fixture& f) { f.d.requests.front()->type = -1; });
  refuse([](Fixture& f) { f.state.prompt = nullptr; });
  refuse([](Fixture& f) { f.d.requests.pop_back(); });
  refuse([](Fixture& f) {
    f.d.requests.front() =
        std::make_unique<permissions::PermissionRequest>(&f.child, 1);
  });
  refuse([](Fixture& f) { f.page.destroying = true; });
  refuse([](Fixture& f) { std::swap(f.d.requests[0], f.d.requests[1]); });

  auto expire = [](auto change) {
    Fixture f(true, true, true);
    f.Open();
    change(f);
    assert(!f.prompt->Current());
    f.prompt->Respond(1);
    assert(!f.d.calls);
    f.prompt->Refresh();
    f.prompt->Refresh();
    assert(f.d.cancellations == 2 && f.d.finalized == 1);
    assert(!f.d.calls && !f.d.decided && f.d.response == -1);
  };
  expire([](Fixture& f) { f.main.Navigate(); });
  expire([](Fixture& f) { f.child.Navigate(); });
  expire([](Fixture& f) { f.child.active = false; });
  expire([](Fixture& f) { f.child.live = false; });
  expire([](Fixture& f) { f.child.error = true; });
  expire([](Fixture& f) { f.child.origin.id = 0; });
  expire([](Fixture& f) { f.child.main = &f.other; });
  expire([](Fixture& f) { f.page.frame = &f.other; });
  expire([](Fixture& f) { f.d.origin = 2; });
  expire([](Fixture& f) { f.d.requests.back()->principal = 2; });
  expire([](Fixture& f) { f.d.requests.back()->frame_id = 3; });
  expire([](Fixture& f) {
    f.d.requests.back()->BindAvenDocument(f.other.GetWeakDocumentPtr(), 8);
  });
  expire([](Fixture& f) { ++f.state.owner; });
  {
    Fixture f(true, true, false, true);
    f.prompt->Shown();
    assert(!f.d.shown);
    f.d.retire = &f.prompt;
    f.prompt->Refresh();
    assert(!f.prompt && f.d.cancellations == 1 && f.d.finalized == 1);
    assert(!f.d.calls && !f.d.decided && f.d.response == -1);
  }
  for (auto visibility :
       {content::Visibility::HIDDEN, content::Visibility::OCCLUDED}) {
    Fixture f;
    f.Open();
    f.page.visibility = visibility;
    f.prompt->Respond(1);
    f.prompt->Refresh();
    assert(!f.d.calls);
    f.page.visibility = content::Visibility::VISIBLE;
    f.d.requests.front()->type = 3;
    f.prompt->Respond(2);
    assert(f.d.calls == 1 && f.d.accuracy == 42);
  }
  {
    Window w;
    w.Open();
    w.accessible = false;
    assert(!w.CurrentSitePermission(&w.page));
    w.RunSitePermission(7, SitePermissionDecision::kAllow);
    assert(!w.d.calls && w.pinned_page_action_target_);
    w.accessible = true;
    w.split_layout_ = true;
    assert(!w.CurrentSitePermission(&w.page));
    w.RunSitePermission(7, SitePermissionDecision::kAllow);
    assert(!w.d.calls);
    w.split_layout_ = false;
    w.RunSitePermission(8, SitePermissionDecision::kAllow);
    assert(!w.d.calls);
    w.foreground = false;
    w.RunSitePermission(7, SitePermissionDecision::kAllow);
    assert(!w.d.calls);
    w.foreground = true;
    w.RunSitePermission(7, SitePermissionDecision::kAllow);
    assert(w.d.calls == 1 && w.d.response == 1);
  }
  auto refuse_after_close = [](auto change) {
    Window w;
    w.Open();
    w.on_close = [&] { change(w); };
    w.RunSitePermission(7, SitePermissionDecision::kAllow);
    assert(!w.d.calls);
  };
  refuse_after_close([](Window& w) { w.target.reset(); });
  refuse_after_close([](Window& w) { ++w.target->id; });
  refuse_after_close([](Window& w) { w.foreground = false; });
  refuse_after_close([](Window& w) { w.available = false; });
  refuse_after_close([](Window& w) { w.pinned_permission_ = nullptr; });
  refuse_after_close([](Window& w) { ++w.host_; });
  refuse_after_close([](Window& w) { w.life.reset(); });
  refuse_after_close(
      [](Window& w) { w.page.visibility = content::Visibility::OCCLUDED; });
  refuse_after_close([](Window& w) { w.space = false; });
  refuse_after_close([](Window& w) { w.accessible = false; });
  refuse_after_close([](Window& w) { w.mounted = false; });
  refuse_after_close(
      [](Window& w) { w.pinned_page_action_target_ = w.target; });
}
