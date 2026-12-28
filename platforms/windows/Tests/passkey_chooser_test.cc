// Inert, single-threaded peers. No browser, authenticator or OS dialogs.
#include <cassert>
#include <cstdint>
#include <functional>
#include <memory>
#include <utility>
#include <vector>

#define FROM_HERE 0
namespace base {
template <class T>
struct WeakPtr {
  T* value = nullptr;
  std::weak_ptr<int> life;
  T* get() const { return life.expired() ? nullptr : value; }
  T* operator->() const { return get(); }
  explicit operator bool() const { return get(); }
  void reset() { life.reset(); }
};
template <class T>
struct WeakPtrFactory {
  T* value;
  std::shared_ptr<int> life = std::make_shared<int>();
  WeakPtr<T> GetWeakPtr() { return {value, life}; }
  void InvalidateWeakPtrs() { life = std::make_shared<int>(); }
};
template <class T>
std::unique_ptr<T> WrapUnique(T* value) {
  return std::unique_ptr<T>(value);
}
template <class T>
struct OnceCallback;
template <class... Args>
struct OnceCallback<void(Args...)> : std::function<void(Args...)> {
  using std::function<void(Args...)>::function;
  void Run(Args... args) && { std::exchange(*this, {})(args...); }
  void Reset() { *this = {}; }
};
using OnceClosure = OnceCallback<void()>;
template <class T>
struct RepeatingCallback;
template <class Result, class... Args>
struct RepeatingCallback<Result(Args...)> : std::function<Result(Args...)> {
  using std::function<Result(Args...)>::function;
  Result Run(Args... args) const {
    return (*this)(std::forward<Args>(args)...);
  }
};
template <class T>
auto BindOnce(void (T::*method)(int), WeakPtr<T> weak, int generation) {
  return [=] {
    if (weak)
      (weak.get()->*method)(generation);
  };
}
template <class Callback, class... Args>
auto BindOnce(Callback callback, Args... args) {
  return std::bind_front(callback, args...);
}
struct SupportsUserData {
  struct Data {
    virtual ~Data() = default;
  };
};
struct SingleThreadTaskRunner {
  std::vector<OnceClosure> tasks;
  static SingleThreadTaskRunner* GetCurrentDefault() {
    static SingleThreadTaskRunner runner;
    return &runner;
  }
  void PostTask(int, OnceClosure task) { tasks.push_back(std::move(task)); }
  static void Drain() {
    for (auto& task : std::exchange(GetCurrentDefault()->tasks, {}))
      std::move(task).Run();
  }
};
struct RepeatingTimer {
  bool active = false;
  template <class T>
  void Start(int, int, T*, void (T::*)()) {
    active = true;
  }
  void Stop() { active = false; }
  bool IsRunning() { return active; }
};
int Milliseconds(int value) {
  return value;
}
}  // namespace base

namespace content {
enum class Visibility { VISIBLE, HIDDEN };
struct WebContents;
struct RenderFrameHost;
struct WeakDocumentPtr {
  base::WeakPtr<RenderFrameHost> frame;
  RenderFrameHost* AsRenderFrameHostIfValid() const { return frame.get(); }
};
struct RenderFrameHost {
  WebContents* page;
  bool active = true;
  base::WeakPtrFactory<RenderFrameHost> document{this};
  WeakDocumentPtr GetWeakDocumentPtr() { return {document.GetWeakPtr()}; }
  bool IsActive() const { return active; }
  bool IsRenderFrameLive() const { return active; }
};
struct WebContents {
  base::WeakPtrFactory<WebContents> weak{this};
  RenderFrameHost main{this}, frame{this};
  RenderFrameHost* focused = &frame;
  std::unique_ptr<base::SupportsUserData::Data> binding;
  int restores = 0;
  Visibility visibility = Visibility::VISIBLE;
  auto GetWeakPtr() { return weak.GetWeakPtr(); }
  static WebContents* FromRenderFrameHost(RenderFrameHost* frame) {
    return frame->page;
  }
  void SetUserData(const void*,
                   std::unique_ptr<base::SupportsUserData::Data> data) {
    binding = std::move(data);
  }
  auto* GetUserData(const void*) { return binding.get(); }
  RenderFrameHost* GetPrimaryMainFrame() { return &main; }
  RenderFrameHost* GetFocusedFrame() { return focused; }
  bool IsBeingDestroyed() { return false; }
  bool IsShowingContextMenu() { return false; }
  Visibility GetVisibility() { return visibility; }
  void Focus() { ++restores; }
};
struct Page {};
struct NavigationHandle {
  bool HasCommitted() { return true; }
};
struct WebContentsObserver {
  explicit WebContentsObserver(WebContents* page) : source(page) {}
  virtual ~WebContentsObserver() = default;
  virtual void OnVisibilityChanged(Visibility) {}
  virtual void PrimaryPageChanged(Page&) {}
  virtual void DidFinishNavigation(NavigationHandle*) {}
  virtual void WebContentsDestroyed() {}
  WebContents* web_contents() { return source; }
  WebContents* source;
};
}  // namespace content

namespace views {
class Widget {
 public:
  base::WeakPtrFactory<Widget> weak{this};
  base::OnceClosure close_now;
  ~Widget() {
    if (close_now)
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE, std::move(close_now));
  }
  int handle = 2;
  int hides = 0;
  bool closed = false;
  auto GetWeakPtr() { return weak.GetWeakPtr(); }
  bool IsClosed() { return closed; }
  void Hide() { ++hides; }
};
int HWNDForWidget(Widget* widget) {
  return widget->handle;
}
}  // namespace views
using HWND = int;
constexpr int GA_ROOT = 1, GW_OWNER = 2;
int GetWindow(int window, int) {
  return window == 2 ? 1 : 0;
}
int GetAncestor(int window, int) {
  return window == 3 ? 1 : window;
}
int foreground_window = 1;
int GetForegroundWindow() {
  return foreground_window;
}
namespace javascript_dialogs {
struct AppModalDialogQueue {
  static AppModalDialogQueue* GetInstance() {
    static AppModalDialogQueue queue;
    return &queue;
  }
  bool HasActiveDialog() { return false; }
};
}  // namespace javascript_dialogs

#include "passkey_chooser.h"
namespace aven {
#include "owner.inc"

struct Window {
  base::WeakPtrFactory<Window> weak_factory_{this};
  base::WeakPtr<WindowsPasskeyChooser> passkey_chooser_;
  content::WebContents page, replacement;
  content::WebContents* selected = &page;
  std::unique_ptr<views::Widget> renderer_ = std::make_unique<views::Widget>();
  int host_ = 1;
  int& foreground = foreground_window;
  Window() {
    foreground = host_;
    renderer_->handle = 3;
  }
  bool mounted = true, unlocked = true, enabled = true, command_open_ = false;
  bool pinned_library_ = false, pinned_quick_view_surface_ = false,
       web_prompt_opening_ = false;
  bool (*can_use_page_history_)(int) = [](int) { return true; };
  struct {
    void Cancel() {}
    int id() { return 0; }
  } web_prompt_, page_focus_handoff_;
  content::WebContents* active() { return selected; }
  bool RegularPageMounted(content::WebContents*) { return mounted; }
  bool IsWorkspacePageAccessible(content::WebContents*) { return unlocked; }
  bool IsPinnedRegularOwner() { return true; }
  int GetForegroundWindow() const { return foreground; }
  bool IsWindowEnabled(int handle) const { return handle != host_ || enabled; }
  bool GetCapture() const { return false; }
  bool ShortcutGate(bool editor_popup) const {
    const auto native_ = host_;
    const bool browser_shortcut_routing_ = true;
    struct Input {
      bool IsLoaded() const { return true; }
      bool composing() const { return false; }
    } root_, command_bar_, find_bar_, library_;
#include "shortcut.inc"
    return true;
  }

  // Real WinUI paint and focus gates share the disabled native owner.
  int hwnd_ = 1, pinned_focus_viewport_ = 3;
  bool primary_ready_ = true, primary_close_queued_ = false,
       regular_close_queued_ = false;
  bool island_ = true, unload_dialog_ = false, full_regular_window_ = false;
  bool restore_regular_window_ = false, entering_pinned_tab_focus_ = false;
  struct View {
    bool CanPresentRegularPages() const { return true; }
  } view;
  View* view_ = &view;
  struct QuickView {
    int context, key;
  }* pinned_quick_view_ = nullptr;
  bool OwnsPinnedQuickView(int, int) const { return false; }
  bool IsWindowVisible(int) const { return mounted; }
  bool IsIconic(int) const { return false; }
  int GetParent(int) const { return host_; }
  bool CanRestorePageFocus(int) const { return true; }
#include "presentation.inc"
#include "input.inc"

  struct NativeLayout {
    bool visible = true;
    int width = 800;
    bool operator==(const NativeLayout&) const = default;
  } painted;
  NativeLayout ReadSettingsDockLayout(int) const { return painted; }
  struct Fade {
    bool ready() const { return true; }
    bool painting() const { return false; }
  } library_page_fade_;
  uint64_t pinned_library_serial_ = 0;
  bool sidebar_page_shape_ = false;
  int sidebar_clip_left_ = 0, sidebar_clip_right_ = 0;
#include "parent.inc"
#include "retain.inc"

  bool Refresh(NativeLayout layout) {
    const HWND viewport = views::HWNDForWidget(renderer_.get());
    const auto owns_viewport = [&] { return host_ == hwnd_ && renderer_; };
    const auto library_serial = pinned_library_serial_;
#include "refresh.inc"
    // A refused present settles the viewport hidden in ApplyLayout.
    mounted = layout.visible && CanPresentRegularPages(host_);
    return mounted;
  }

  void Configure() {
    WindowsPasskeyChooser::Configure(
        &page, [this](auto... args) { return PasskeyParent(args...); });
  }
};
}  // namespace aven

int main() {
  using Chooser = aven::WindowsPasskeyChooser;
  using Runner = base::SingleThreadTaskRunner;
  aven::Window owner;
  auto& page = owner.page;
  auto capture = [&] { return Chooser::Capture(&page.frame); };
  assert(!capture() && !Chooser::Capture(nullptr));
  owner.Configure();
  int cancelled = 0;
  auto cancel = [&](int) { ++cancelled; };
  auto modal = std::make_unique<views::Widget>();
  views::Widget dialog;
  auto request = capture();
  assert(!owner.passkey_chooser_);
  assert(request->Begin(1, cancel) == owner.renderer_.get());
  request->CheckOwner();
  // The modal widget itself takes focus and disables its owner.
  owner.foreground = 2;
  owner.enabled = false;
  assert(!owner.CanPresentRegularPages(owner.host_));
  assert(owner.Refresh(owner.painted));  // Reentrant layout before Attach.
  assert(request->Attach(modal.get()));
  assert(owner.Refresh(owner.painted) && owner.mounted);
  request->CheckOwner();
  assert(request->Current() && !modal->hides);
  assert(!owner.CanTraversePinnedTabFocus(owner.host_,
                                          owner.pinned_focus_viewport_));
  owner.foreground = 1;
  assert(!owner.ShortcutGate(false) && !owner.ShortcutGate(true));
  assert(!owner.CanTraversePinnedTabFocus(owner.host_,
                                          owner.pinned_focus_viewport_));
  owner.foreground = 2;
  // Start Over updates this widget in place while the original window is
  // disabled.
  assert(request->CurrentStep(2) && owner.Refresh(owner.painted));
  assert(!modal->hides && !owner.enabled && owner.foreground == 2);
  modal->close_now = [&] {
    owner.foreground = 1;
    owner.enabled = true;
  };
  request->Finish(true, std::move(modal));
  assert(!owner.enabled && !page.restores);
  Runner::Drain();
  assert(page.restores == 1 && !cancelled && owner.ShortcutGate(false));
  assert(owner.CanTraversePinnedTabFocus(owner.host_,
                                         owner.pinned_focus_viewport_));

  {
    aven::Window unrelated;
    unrelated.enabled = false;
    assert(!unrelated.Refresh(unrelated.painted));
  }
  for (int reason = 0; reason < 4; ++reason) {
    aven::Window window;
    window.Configure();
    auto chooser = Chooser::Capture(&window.page.frame);
    views::Widget step;
    assert(chooser->Begin(1, cancel) && chooser->Attach(&step));
    window.enabled = false;
    auto next = window.painted;
    if (reason == 0)
      window.selected = &window.replacement;
    if (reason == 1)
      window.page.main.document.InvalidateWeakPtrs();
    if (reason == 2)
      next.visible = false;
    if (reason == 3)
      ++next.width;
    assert(!window.Refresh(next) && !window.mounted);
    assert(!chooser->Current());
    chooser->Finish(false, nullptr);
  }
  // The HWND closes after returning from the controller destructor. Never
  // redirect focus to a replacement window or a new binding during that gap.
  for (int reason = 0; reason < 2; ++reason) {
    aven::Window window;
    window.Configure();
    auto chooser = Chooser::Capture(&window.page.frame);
    auto step = std::make_unique<views::Widget>();
    assert(chooser->Begin(1, cancel) && chooser->Attach(step.get()));
    window.foreground = 2;
    window.enabled = false;
    step->close_now = [&] {
      window.enabled = true;
      window.foreground = reason == 0 ? 3 : 1;
      if (reason == 1)
        window.Configure();
    };
    chooser->Finish(true, std::move(step));
    Runner::Drain();
    assert(!window.page.restores && !cancelled);
  }
  // A cancellation queued for a previous step cannot close a restarted one.
  {
    aven::Window window;
    window.Configure();
    int generation = 0;
    auto chooser = Chooser::Capture(&window.page.frame);
    views::Widget step;
    assert(chooser->Begin(7, [&](int value) { generation = value; }) &&
           chooser->Attach(&step));
    window.enabled = false;
    chooser->Invalidate();
    assert(chooser->CurrentStep(8));
    Runner::Drain();
    assert(!generation && chooser->Current());
    window.unlocked = false;
    assert(!chooser->Current());
    Runner::Drain();
    assert(generation == 8);
  }

  {
    aven::Window window;
    window.Configure();
    auto chooser = Chooser::Capture(&window.page.frame);
    views::Widget step;
    int generation = 0;
    assert(chooser->Begin(4, [&](int value) { generation = value; }) &&
           chooser->Attach(&step));
    window.enabled = false;
    chooser->Invalidate();
    window.foreground = 4;
    assert(!chooser->CurrentStep(5));
    Runner::Drain();
    assert(generation == 5);
  }
  owner.foreground = owner.host_;
  // A rapid retry disarms queued focus and a stale dismissal on the same model.
  assert(request->Begin(1, cancel) && request->Attach(&dialog));
  request->Finish(true, nullptr);
  assert(request->Begin(1, cancel) && request->Attach(&dialog));
  request->Invalidate();
  request->Finish(false, nullptr);
  assert(request->Begin(1, cancel) && request->Attach(&dialog));
  Runner::Drain();
  assert(!cancelled && page.restores == 1 && request->Current());
  auto concurrent = capture();
  assert(!concurrent->Begin(1, cancel));
  Runner::Drain();
  assert(cancelled == 1 && request->Current());
  concurrent->Finish(false, nullptr);
  request->Finish(true, nullptr);
  page.focused = &page.main;
  Runner::Drain();
  assert(page.restores == 1);

  auto moved = capture();
  owner.Configure();
  assert(!moved->Begin(1, cancel));
  Runner::Drain();
  assert(cancelled == 2);

  // Refuse stale or busy owners before constructing any modal widget.
  int refused = 0;
  for (int reason = 0; reason < 6; ++reason) {
    aven::Window window;
    window.Configure();
    auto chooser = Chooser::Capture(&window.page.frame);
    switch (reason) {
      case 0:
        window.foreground = 2;
        break;
      case 1:
        window.enabled = false;
        break;
      case 2:
        window.page.visibility = content::Visibility::HIDDEN;
        break;
      case 3:
        window.renderer_->handle = 4;
        break;
      case 4:
        window.page.main.document.InvalidateWeakPtrs();
        break;
      case 5:
        window.unlocked = false;
        break;
    }
    assert(!chooser->Begin(1, [&](int) { ++refused; }));
    Runner::Drain();
    assert(refused == reason + 1);
  }

  // A new owner during widget creation can never see the old dialog.
  {
    aven::Window window;
    window.Configure();
    auto chooser = Chooser::Capture(&window.page.frame);
    views::Widget step;
    assert(chooser->Begin(1, cancel));
    window.Configure();
    assert(!chooser->Attach(&step));
    chooser.reset();
    Runner::Drain();
    assert(cancelled == 2);
  }

  for (int reason = 0; reason < 10; ++reason) {
    aven::Window window;
    window.Configure();
    views::Widget step;
    auto chooser = Chooser::Capture(&window.page.frame);
    assert(chooser->Begin(1, cancel) && chooser->Attach(&step));
    content::WebContentsObserver& observer = *chooser;
    content::NavigationHandle navigation;
    content::Page replacement;
    switch (reason) {
      case 0:
        observer.OnVisibilityChanged(content::Visibility::HIDDEN);
        break;
      case 1:
        observer.PrimaryPageChanged(replacement);
        break;
      case 2:
        observer.WebContentsDestroyed();
        break;
      case 3:
        window.Configure();
        break;
      case 4:
        window.unlocked = false;
        break;
      case 5:
        window.mounted = false;
        break;
      case 6:
        step.handle = 4;
        break;
      case 7:
        window.renderer_.reset();
        break;
      case 8:
        window.page.frame.document.InvalidateWeakPtrs();
        observer.DidFinishNavigation(&navigation);
        break;
      case 9:
        window.command_open_ = true;
        break;
    }
    chooser->CheckOwner();
    assert(step.hides == 1 && !chooser->Current());
    observer.OnVisibilityChanged(content::Visibility::VISIBLE);
    chooser->Invalidate();
    assert(cancelled == 2 + reason);
    Runner::Drain();
    chooser->Finish(true, nullptr);
    Runner::Drain();
    assert(cancelled == 3 + reason && step.hides == 1 && !window.page.restores);
  }
}
