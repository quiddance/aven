// Host peers for the actual Windows consent adapter. No UI, profile or browser.
#include <algorithm>
#include <cassert>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#define FROM_HERE 0
using GURL = int;
int foreground = 1;
bool enabled = true, captured = false;
int GetForegroundWindow() {
  return foreground;
}
bool IsWindowEnabled(int) {
  return enabled;
}
bool GetCapture() {
  return captured;
}
namespace base {
template <class T>
using WeakPtr = std::shared_ptr<T>;
template <class T>
struct NoDestructor {
  T value;
  T& operator*() { return value; }
};
int now;
struct TimeTicks {
  int value;
  static TimeTicks Now() { return {now}; }
  int operator-(TimeTicks other) const { return value - other.value; }
};
int Milliseconds(int n) {
  return n;
}
int Seconds(int n) {
  return 1000 * n;
}
auto BindRepeating(void (*fn)(void*), void* token) {
  return [=] { fn(token); };
}
struct RepeatingTimer {
  static inline std::function<void()> tick;
  void Start(int, int interval, std::function<void()> task) {
    assert(interval == 100);
    tick = std::move(task);
  }
  void Stop() { tick = {}; }
};
std::wstring UTF8ToWide(const std::string& s) {
  return {s.begin(), s.end()};
}
std::wstring UTF16ToWide(const std::u16string& s) {
  return {s.begin(), s.end()};
}
}  // namespace base
namespace url {
struct Origin {
  int id = 1;
  bool operator==(const Origin&) const = default;
  bool IsSameOriginWith(GURL url) const { return id == url; }
  std::string Serialize() const { return "https://fixture.test"; }
};
}  // namespace url
struct Profile {
  bool address = true, card = true, regular = true;
  static auto* FromBrowserContext(Profile* p) { return p; }
  auto* GetPrefs() { return this; }
};
namespace autofill::prefs {
bool IsAutofillProfileEnabled(const Profile* p) {
  return p->address;
}
bool IsAutofillPaymentMethodsEnabled(const Profile* p) {
  return p->card;
}
}  // namespace autofill::prefs
namespace blink {
using LocalFrameToken = int;
}
namespace content {
enum class Visibility { HIDDEN, VISIBLE };
struct RenderFrameHost;
struct WeakDocumentPtr {
  RenderFrameHost* frame;
  RenderFrameHost* AsRenderFrameHostIfValid() const;
};
struct RenderFrameHost {
  bool live = true, valid = true;
  int id = 1;
  RenderFrameHost* parent = nullptr;
  url::Origin origin;
  bool IsActive() { return valid; }
  bool IsRenderFrameLive() { return live; }
  bool IsErrorDocument() { return false; }
  auto GetFrameToken() { return id; }
  auto* GetMainFrame() { return parent ? parent : this; }
  auto GetLastCommittedOrigin() { return origin; }
  WeakDocumentPtr GetWeakDocumentPtr() { return {this}; }
};
RenderFrameHost* WeakDocumentPtr::AsRenderFrameHostIfValid() const {
  return frame->valid ? frame : nullptr;
}
struct NavigationHandle {
  bool submitted = true, commit = true, error = false;
  int id = 1, initiator = 1;
  GURL destination = 1;
  std::vector<int> chain{1};
  bool IsInPrimaryMainFrame() { return true; }
  bool IsSameDocument() { return false; }
  bool IsFormSubmission() { return submitted; }
  bool HasCommitted() { return commit; }
  bool IsErrorPage() { return error; }
  auto GetInitiatorOrigin() { return std::optional<url::Origin>({{1}}); }
  auto GetInitiatorFrameToken() { return std::optional<int>(initiator); }
  int GetNavigationId() { return id; }
  int GetURL() { return destination; }
  const auto& GetRedirectChain() { return chain; }
};
struct WebContents {
  Profile profile;
  RenderFrameHost frame, other;
  RenderFrameHost* main = &frame;
  RenderFrameHost* focused = nullptr;
  bool pending = false, busy = false, secure = true, destroyed = false;
  auto* GetPrimaryMainFrame() { return main; }
  auto* GetFocusedFrame() { return focused; }
  auto* GetBrowserContext() { return &profile; }
  auto GetVisibility() { return Visibility::VISIBLE; }
  auto& GetController() { return *this; }
  bool GetPendingEntry() { return pending; }
  bool IsLoading() { return busy; }
  bool IsShowingContextMenu() { return false; }
  bool IsBeingDestroyed() { return destroyed; }
};
struct WebContentsObserver {
  static inline WebContentsObserver* current;
  WebContents* page;
  explicit WebContentsObserver(WebContents* p) : page(p) { current = this; }
  virtual ~WebContentsObserver() { current = nullptr; }
  WebContents* web_contents() const { return page; }
  virtual void DidStartNavigation(NavigationHandle*) = 0;
  virtual void DidFinishNavigation(NavigationHandle*) = 0;
  virtual void OnVisibilityChanged(Visibility) = 0;
};
}  // namespace content
namespace views {
struct Widget : std::enable_shared_from_this<Widget> {
  auto GetWeakPtr() { return shared_from_this(); }
};
}  // namespace views
struct PasswordPage {
  static bool AllowsCredentials(content::WebContents* p, url::Origin o) {
    return p && !p->destroyed && p->secure && p->profile.regular &&
           p->main->origin == o;
  }
};
struct ShortcutRouteKey {
  int window;
  bool operator==(const ShortcutRouteKey&) const = default;
};
using EndAvenPrompt = void (*)(void*, bool);
using Answer = void (*)(void*, bool, const wchar_t*, size_t, bool);
Answer answer;
void* presented;
bool available = true;
int restores, announcements;
std::wstring title, details;
enum class PromptKind { kFormSave };
enum class PinnedToastSymbol { kPage, kCheckmark };
struct ScopedDisallowPictureInPicture {};
using PinnedRendererFocusTarget = int;
struct PinnedPageActionTarget {
  std::shared_ptr<content::WebContents> page;
  int viewport = 1;
  int entry;
};
struct CoreSettingsProfile {
  std::string id, name;
  bool accessible = true;
};
struct Model {
  std::string selected;
  std::vector<CoreSettingsProfile> profiles;
};
std::optional<Model> ReadCoreProfileSettings(const Model& m,
                                             const std::string&) {
  return m;
}
enum class LocalFormType { kAddress, kAddressUpdate, kCard };
enum class LocalFormDecision { kAccept, kDecline, kIgnore };
struct LocalFormPending {
  const bool* value = nullptr;
  explicit operator bool() const { return value; }
  bool Run() const { return *value; }
  void Reset() { value = nullptr; }
};
struct LocalFormReply {
  std::function<void(LocalFormDecision)> done;
  void Run(LocalFormDecision d) {
    assert(done);
    std::exchange(done, {})(d);
  }
};
struct WindowsWindow : std::enable_shared_from_this<WindowsWindow> {
  struct {
    WindowsWindow* self;
    auto GetWeakPtr() { return self->shared_from_this(); }
  } weak_factory_{this};
  static auto& LegacyCallbacks() {
    static std::map<int, std::shared_ptr<WindowsWindow>> owners;
    return owners;
  }
  static void* NextPresentationToken() {
    static int i;
    return reinterpret_cast<void*>(++i);
  }
  std::shared_ptr<content::WebContents> page =
      std::make_shared<content::WebContents>();
  std::shared_ptr<views::Widget> renderer_ = std::make_shared<views::Widget>();
  std::string profile = "work", space_id = "blue";
  bool split_layout_ = true, selected = true, accessible = true, mounted = true,
       active_ = true;
  int host_ = 1, entry = 1;
  bool pinned_library_ = false, pinned_quick_view_surface_ = false,
       pinned_permission_ = false, pinned_password_ = false;
  bool pinned_page_action_target_ = false, command_open_ = false,
       prompt_key_ = true;
  struct {
    int id() { return 0; }
  } web_prompt_;
  struct {
    void Cancel() {}
  } page_focus_handoff_;
  std::optional<Model> GetProfileSettingsCore() const {
    return Model{profile, {{profile, "Work"}}};
  }
  bool IsWorkspaceProfileAccessible(const std::string&) const {
    return accessible;
  }
  const std::string* ProfileID(content::WebContents*) const { return &profile; }
  bool IsWorkspacePageAccessible(content::WebContents*) const {
    return accessible;
  }
  bool SelectedSplitPaneMounted(content::WebContents*) const {
    return selected;
  }
  bool InActiveSpace(content::WebContents*) const { return true; }
  bool RegularPageMounted(content::WebContents*) const { return mounted; }
  auto* active() { return active_ ? page.get() : nullptr; }
  bool ApplicationQuitPending() { return false; }
  auto& Sidebar() { return *this; }
  ShortcutRouteKey RegularApplicationQuitSource() { return {host_}; }
  bool (*can_use_page_history_)(int) = [](int) { return true; };
  auto CurrentPinnedPanelTarget() {
    return std::optional<PinnedPageActionTarget>({page, 1, entry});
  }
  static bool SamePinnedPageActionTarget(auto& a, auto& b) {
    return a.entry == b.entry && a.page == b.page;
  }
  int PresentationContext() { return 1; }
  int CapturePinnedRendererFocusTarget(auto&, int, int) { return 1; }
  int UniquePinnedRendererFocusChild(auto&, int) { return 1; }
  void RestorePageToolFocus(auto&, std::optional<int>) { ++restores; }
  void (*show_pinned_toast_)(int, int, const wchar_t*, PinnedToastSymbol) =
      [](int, int, const wchar_t*, PinnedToastSymbol) { ++announcements; };
  using Show = bool (*)(ShortcutRouteKey,
                        PromptKind,
                        const wchar_t*,
                        const wchar_t*,
                        size_t,
                        const wchar_t*,
                        const wchar_t*,
                        size_t,
                        const wchar_t*,
                        const wchar_t*,
                        bool,
                        void*,
                        Answer);
  Show show_prompt_ = [](ShortcutRouteKey key,
                         PromptKind,
                         const wchar_t* t,
                         const wchar_t* m,
                         size_t count,
                         const wchar_t* origin,
                         const wchar_t* input,
                         size_t n,
                         const wchar_t*,
                         const wchar_t* cancel,
                         bool hosts,
                         void* token,
                         Answer fn) {
    assert(key.window == foreground &&
           std::wstring(origin) == L"https://fixture.test");
    assert(!input && !n && !hosts && std::wstring(cancel) == L"Cancel");
    if (!available)
      return false;
    answer = fn;
    presented = token;
    title = t;
    details.assign(m, count);
    return true;
  };
  WindowsWindow() {
    end_prompt_ = [](void* token, bool accept) {
      assert(!accept && presented == token);
      answer(token, true, L"", 0, false);
    };
  }
#include "../chromium/local_form_native.h"
};
#include "local_form_methods.inc"
using Result = LocalFormDecision;
using Form = LocalFormType;
using Observer = content::WebContentsObserver;
struct Fixture {
  std::shared_ptr<WindowsWindow> owner = std::make_shared<WindowsWindow>();
  content::WebContents& page = *owner->page;
  int calls = 0;
  Result result = Result::kIgnore;
  bool retire_on_reply = false;
  Fixture() {
    assert(!Observer::current);
    WindowsWindow::LegacyCallbacks()[1] = owner;
    captured = false;
    enabled = true;
    foreground = 1;
    available = true;
    answer = nullptr;
    presented = nullptr;
    restores = announcements = 0;
    base::now = 0;
  }
  ~Fixture() {
    assert(calls == 1 && !Observer::current);
    WindowsWindow::LegacyCallbacks().clear();
  }
  bool provider_current = true;
  void Offer(Form type = Form::kAddress) {
    WindowsWindow::BeginLocalForm(&page, type, u"Summary", {[&](Result r) {
      assert(++calls == 1);
      result = r;
      if (retire_on_reply)
        owner->active_ = false;
    }},
                                  {&provider_current});
  }
  void Tick(int elapsed = 400) {
    base::now = elapsed;
    auto tick = base::RepeatingTimer::tick;
    assert(tick);
    tick();
  }
  void Decide(bool yes = true) {
    assert(answer);
    answer(presented, yes, nullptr, 0, false);
    answer(presented, !yes, nullptr, 0, false);
  }
};
int main() {
  for (int replacement = 0; replacement < 3; ++replacement) {
    Fixture f;
    f.Offer(Form::kCard);
    if (replacement)
      f.Tick();
    f.provider_current = false;
    if (replacement == 2)
      f.Decide();
    else
      f.Tick(700);
    assert(f.result == Result::kIgnore && !restores && !announcements);
    assert(!!presented == !!replacement);
  }
  for (auto type : {Form::kAddress, Form::kAddressUpdate, Form::kCard}) {
    Fixture f;
    f.owner->split_layout_ = type != Form::kAddress;
    f.Offer(type);
    f.Tick(300);
    using Session = WindowsWindow::LocalFormSession;
    assert(!presented && !Session::IsPresenting(*f.owner));
    f.Tick();
    WindowsWindow other;
    assert(Session::IsPresenting(*f.owner) && !Session::IsPresenting(other));
    assert(details == L"Aven profile — Work\n\nSummary");
    assert(title == (type == Form::kAddress         ? L"Save address?"
                     : type == Form::kAddressUpdate ? L"Update address?"
                                                    : L"Save payment card?"));
    f.Decide();
    assert(!Session::IsPresenting(*f.owner));
    assert(f.result == Result::kAccept && restores == 1 && announcements == 1);
  }
  {
    Fixture f;
    f.Offer(Form::kCard);
    f.Tick();
    f.Decide(false);
    assert(f.result == Result::kDecline && restores == 1);
  }
  {
    Fixture f;
    f.Offer();
    f.Tick();
    f.retire_on_reply = true;
    f.Decide();
    assert(f.result == Result::kAccept && !restores && !announcements);
  }
  {
    Fixture f;
    f.page.pending = true;
    f.Offer();
    f.Tick(4900);
    assert(!presented);
    f.Tick(5000);
    assert(f.calls == 1 && !presented);
  }
  {
    Fixture f;
    f.Offer();
    available = false;
    f.Tick();
    assert(f.calls == 1 && !presented);
  }
  for (int i = 0; i < 6; i++) {
    Fixture f;
    if (i == 0)
      f.page.profile.regular = false;
    if (i == 1)
      f.page.secure = false;
    if (i == 2)
      f.owner->selected = false;
    if (i == 3)
      f.owner->accessible = false;
    if (i == 4)
      f.owner->active_ = false;
    if (i == 5) {
      f.page.focused = &f.page.other;
      f.page.other.parent = &f.page.frame;
      f.page.other.origin.id = 2;
    }
    f.Offer();
    assert(f.calls == 1 && !presented && f.result == Result::kIgnore);
  }
  for (int i = 0; i < 10; i++) {
    Fixture f;
    f.page.pending = true;
    f.Offer();
    content::NavigationHandle nav;
    if (i == 1)
      nav.initiator = 2;
    if (i == 2)
      nav.chain = {1, 2, 1};
    if (i == 3)
      nav.submitted = false;
    if (i == 4)
      nav.destination = 2;
    if (i == 5)
      nav.commit = false;
    if (i == 6)
      nav.error = true;
    if (i != 9)
      Observer::current->DidStartNavigation(&nav);
    if (i == 7)
      Observer::current->DidStartNavigation(&nav);
    if (i == 8)
      nav.id++;
    f.page.main = &f.page.other;
    Observer::current->DidFinishNavigation(&nav);
    f.page.pending = false;
    f.Tick();
    if (i == 0 || i == 9) {
      f.Decide();
      assert(f.result == Result::kAccept);
    } else
      assert(f.calls == 1 && !presented && f.result == Result::kIgnore);
  }
  for (int i = 0; i < 18; i++) {
    Fixture f;
    f.page.other.parent = &f.page.frame;
    f.page.focused = &f.page.other;
    f.Offer(i == 0 ? Form::kCard : Form::kAddress);
    f.Tick();
    assert(presented);
    if (i == 0)
      f.page.profile.card = false;
    if (i == 1)
      f.page.profile.address = false;
    if (i == 2)
      f.owner->active_ = false;
    if (i == 3)
      f.owner->selected = false;
    if (i == 4)
      f.owner->profile = "personal";
    if (i == 5)
      f.owner->entry++;
    if (i == 6)
      f.page.other.valid = false;
    if (i == 7)
      f.owner->host_++;
    if (i == 8)
      foreground = 2;
    if (i == 9)
      f.owner->space_id = "red";
    if (i == 10)
      f.page.secure = false;
    if (i == 11)
      f.owner->accessible = false;
    if (i == 12)
      f.owner->pinned_password_ = true;
    if (i == 13)
      f.owner->pinned_permission_ = true;
    if (i == 14)
      f.page.main = &f.page.other;
    if (i == 15)
      Observer::current->OnVisibilityChanged(content::Visibility::HIDDEN);
    if (i == 16)
      Observer::current->page = nullptr;
    if (i == 17) {
      content::NavigationHandle nav;
      Observer::current->DidStartNavigation(&nav);
    }
    if (i % 2)
      f.Tick(700);
    f.Decide();
    assert(f.result == Result::kIgnore && !restores && !announcements);
  }
}
