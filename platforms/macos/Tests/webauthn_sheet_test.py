"""Run Aven's WebAuthn sheet lifetime against non-UI window and task doubles."""

import subprocess
import tempfile
from pathlib import Path

CHROMIUM = Path(__file__).resolve().parents[1] / "chromium"


def main():
    source = (CHROMIUM / "embedder/aven_engine.mm").read_text()
    lifetime = source[
        source.index("namespace {\nclass DocumentPromptLifetime") : source.index(
            "\nbool AvenShowExternalProtocolDialog"
        )
    ]
    presenter = source[
        source.index("NSWindow* EligibleWebAuthnWindow(") : source.index(
            "base::ScopedClosureRunner AvenPresentWebAuthnSheet"
        )
    ]
    move = source[source.index("- (void)viewWillMoveToWindow:") : source.index("- (void)viewDidMoveToWindow")]
    patch = (CHROMIUM / "patches/native-ui.patch").read_text()
    routing = patch[patch.index("diff --git a/chrome/browser/ui/views/webauthn/authenticator_request_dialog_view.cc") :]
    # Compile the actual factory gate, including the unchanged rejection branch.
    start = routing.index("+  if (!manager")
    gate = "\n".join(line[1:] for line in routing[start : routing.index("\n   }", start) + 5].splitlines())
    assert "+    Show();" in routing
    assert "extensions::SecurityDialogTracker::GetInstance()->AddSecurityDialog" in routing
    assert "aven_sheet_ = AvenPresentWebAuthnSheet(" in routing
    assert "AuthenticatorRequestDialogModel::CancelAuthenticatorRequest" in routing
    assert "GetWidget()->SetSize(GetWidget()->GetRootView()->GetPreferredSize({}))" in routing
    discovery = patch[patch.index("diff --git a/chrome/browser/webauthn/chrome_authenticator_request_delegate.cc") :]
    start = discovery.index("+  if (AvenOwnsWebContents(web_contents))")
    configure = "\n".join(
        line[1:] for line in discovery[start : discovery.index("\n   BrowserWindowInterface", start)].splitlines()
    )
    # Initial creation and sign-in, plus both continuations after OS permission.
    start = discovery.index("+    if (cancelled_ ||")
    check = discovery[start : discovery.index("\n+    scoped_refptr", start)]
    assert discovery.count(check) == 4
    dispatch = "\n".join(line[1:] for line in check.splitlines())
    start = discovery.index("+    if (request_guard_ && !request_guard_.Run(RequestPhase::kComplete))")
    complete = "\n".join(line[1:] for line in discovery[start:].splitlines()[:3])
    assert "\n".join(line[1:] for line in discovery.splitlines()).count(complete) == 2
    assert "+    sys_interface_->Cancel();" in discovery
    assert "+  const scoped_refptr<SystemInterface> sys_interface_ = GetSystemInterface();" in discovery
    assert "+  return base::MakeRefCounted<NativeSystemInterface>();" in discovery
    grant = next(line[1:] for line in discovery.splitlines() if line.startswith("+  return entitlement_value_cftype."))
    assert "+  return IsSupported() && GetSystemInterface()->IsConfiguredForPasskeys();" in discovery
    fixture = r"""
#import <Foundation/Foundation.h>
#include <cassert>
#include <functional>
#include <memory>
#include <optional>
#include <utility>
#include <vector>

using NSModalResponse = int;
constexpr int NSModalResponseCancel = 0;
@interface NSWindow : NSObject
@property BOOL isVisible, isKeyWindow;
@property NSWindow* attachedSheet;
@property(weak) NSWindow* sheetParent;
@property(copy) void (^completion)(int);
@end
@implementation NSWindow
- (void)beginSheet:(NSWindow*)dialog completionHandler:(void (^)(int))completion {
  assert(!self.attachedSheet && !dialog.sheetParent);
  self.attachedSheet = dialog;
  dialog.sheetParent = self;
  self.completion = completion;
}
- (void)endSheet:(NSWindow*)sheet returnCode:(int)code {
  assert(sheet && self.attachedSheet == sheet);
  self.attachedSheet = nil;
  sheet.sheetParent = nil;
  self.completion(code);
}
@end
@interface View : NSObject
@property NSWindow* window;
@property BOOL isHiddenOrHasHiddenAncestor;
@property(weak) NSWindow* webAuthnSheet;
@property(copy) void (^invalidatePlatformPasskey)(void);
@end
@implementation View
- (void)viewWillMoveToWindow:(NSWindow*)window {}
@end
@interface Host : View
@end
@implementation Host
__MOVE__
@end

using AVPageNativeHost = Host;
namespace gfx {
struct NativeWindow {
  __weak NSWindow* value = nil;
  NativeWindow() = default;
  explicit NativeWindow(NSWindow* w) : value(w) {}
  explicit operator bool() const { return value != nil; }
  NSWindow* GetNativeNSWindow() const { return value; }
};
}
#define FROM_HERE 0
namespace device::fido::icloud_keychain {
struct Entitlement {
  CFTypeRef value = kCFBooleanTrue;
  CFTypeRef get() const { return value; }
} entitlement_value_cftype;
bool IsSupported() {
__GRANT__
}

enum class RequestPhase { kPresent, kComplete, kCancel };
struct RequestGuard {
  std::function<bool(RequestPhase)> fn;
  explicit operator bool() const { return bool(fn); }
  bool Run(RequestPhase phase) const { return fn(phase); }
};
}
using namespace device::fido::icloud_keychain;
namespace base {
struct OnceClosure {
  std::function<void()> fn;
  explicit operator bool() const { return bool(fn); }
  void Run() { std::exchange(fn, nullptr)(); }
  void operator()() { Run(); }
};
template<class T> auto BindRepeating(bool(T::*fn)(RequestPhase), std::unique_ptr<T> object) {
  return RequestGuard{[t=std::shared_ptr<T>(std::move(object)),fn](RequestPhase phase) {
    return (t.get()->*fn)(phase);
  }};
}
template<class T> struct WeakPtr {
  std::weak_ptr<T> token;
  explicit operator bool() const { return !token.expired(); }
  T* operator->() const { return token.lock().get(); }
};
template<class T> struct WeakPtrFactory {
  std::shared_ptr<T> token;
  WeakPtrFactory(T* target) : token(target, [](T*) {}) {}
  auto GetWeakPtr() { return WeakPtr<T>{token}; }
  void InvalidateWeakPtrs() { token.reset(); }
};
template<class T> auto BindOnce(void(T::*fn)(), WeakPtr<T> weak) {
  return OnceClosure{[=] { if (auto t = weak.token.lock()) (t.get()->*fn)(); }};
}
template<class F, class... Args> auto BindOnce(F fn, Args... args) {
  return OnceClosure{[=]() mutable { fn(std::move(args)...); }};
}
struct SequencedTaskRunner {
  std::vector<std::function<void()>> tasks;
  static auto* GetCurrentDefault() { static SequencedTaskRunner queue; return &queue; }
  void PostTask(int, std::function<void()> task) { tasks.push_back(task); }
};
}
void drain() {
  auto& tasks = base::SequencedTaskRunner::GetCurrentDefault()->tasks;
  for (auto& task : std::exchange(tasks, {})) task();
}

namespace content {
enum class Visibility { VISIBLE, HIDDEN };
struct Page {}; struct NavigationHandle {};
struct RenderFrameHost;
struct WeakDocumentPtr {
  RenderFrameHost* frame;
  auto* AsRenderFrameHostIfValid() const { return frame; }
};
struct WebContents;
struct RenderFrameHost {
  WebContents* contents;
  bool active = true;
  bool IsActive() { return active; }
  WeakDocumentPtr GetWeakDocumentPtr() { return {this}; }
};
struct WebContents {
  RenderFrameHost frame{this};
  static WebContents* FromRenderFrameHost(RenderFrameHost* frame) { return frame->contents; }
  View* view = [View new];
  Visibility visibility = Visibility::VISIBLE;
  auto GetVisibility() { return visibility; }
  auto* GetPrimaryMainFrame() { return &frame; }
  auto& GetNativeView() { return *this; }
  View* GetNativeNSView() { return view; }
};
struct WebContentsObserver;
WebContentsObserver* observer = nullptr;
struct WebContentsObserver {
  WebContents* contents;
  WebContentsObserver(WebContents* c):contents(c) { observer=this; }
  virtual ~WebContentsObserver() = default;
  auto* web_contents() const { return contents; }
  void Observe(WebContents* c) { contents=c; }
  virtual void WebContentsDestroyed() {}
  virtual void PrimaryPageChanged(Page&) {}
  virtual void RenderFrameDeleted(RenderFrameHost*) {}
  virtual void DidFinishNavigation(NavigationHandle*) {}
  virtual void OnVisibilityChanged(Visibility) {}
};
}
@interface AVPageImpl : NSObject {
 @public
  Host* _nativeHost;
  BOOL _closing, _accessLocked, _linkPreview, _visible;
  std::unique_ptr<content::WebContents> _contents;
}
@end
@implementation AVPageImpl
@end
AVPageImpl* owner;
AVPageImpl* AvenPageForContents(content::WebContents* c) {
  return owner && owner->_contents.get()==c ? owner : nil;
}
#define BUILDFLAG(flag) 1
bool AvenOwnsWebContents(content::WebContents* c) { return AvenPageForContents(c)!=nil; }
content::WebContents* route(content::WebContents* web_contents, bool manager) {
__GATE__
  return web_contents;
}
__LIFETIME__
namespace {
__PRESENTER__
struct ChromeAuthenticatorRequestDelegate {
  ChromeAuthenticatorRequestDelegate* dialog_model_=this;
  base::WeakPtrFactory<ChromeAuthenticatorRequestDelegate> weak{this};
  auto AsWeakPtr() { return weak.GetWeakPtr(); }
  int generation=0, cancellations=0;
  bool cancel_callback_=true;
  void OnCancelRequest() { ++cancellations; cancel_callback_=false; }
  content::RenderFrameHost* frame=nullptr;
  auto* GetRenderFrameHost() { return frame; }
  NSWindow* supplied = nil;
  bool views = false;
  RequestGuard guard;
  void set_nswindow(gfx::NativeWindow window, RequestGuard callback) {
    supplied=window.GetNativeNSWindow();
    guard=std::move(callback);
  }
  void configure(content::WebContents* web_contents) {
    frame=&web_contents->frame;
    auto* discovery_factory = this;
__CONFIGURE__
    views=true;
  }
};
using Discovery=ChromeAuthenticatorRequestDelegate;
struct Authenticator {
  RequestGuard request_guard_;
  bool cancelled_=false;
  int calls=0, results=0;
  void complete() {
__COMPLETE__
    ++results;
  }
  void dispatch() {
__DISPATCH__
    ++calls;
  }
};
struct Fixture {
  NSWindow* parent = [NSWindow new];
  NSWindow* dialog = [NSWindow new];
  AVPageImpl* page = [AVPageImpl new];
  int cancelled = 0;
  std::unique_ptr<WebAuthnSheet> sheet;
  Fixture() {
    owner = page;
    parent.isVisible = parent.isKeyWindow = YES;
    page->_visible = YES;
    page->_nativeHost = [Host new];
    page->_nativeHost.window = parent;
    page->_contents = std::make_unique<content::WebContents>();
    page->_contents->view.window = parent;
  }
  auto watch(gfx::NativeWindow window) {
    return AvenWatchPlatformPasskey(&page->_contents->frame,window,
        base::OnceClosure{[this] { ++cancelled; }});
  }
  void start() {
    sheet = std::make_unique<WebAuthnSheet>(page->_contents.get(), dialog,
        base::OnceClosure{[this] { ++cancelled; finish(); }});
    assert(!dialog.sheetParent);
  }
  void finish() { if (sheet) { sheet->Dismiss(); sheet.reset(); } }
  ~Fixture() { finish(); drain(); owner=nil; }
};
int main() { @autoreleasepool {
  { Fixture f;
    CFTypeRef invalid[] = {nullptr, kCFBooleanFalse, CFSTR("true"), (__bridge CFTypeRef)@1};
    for (auto value : invalid) {
      entitlement_value_cftype.value=value;
      Discovery blocked; blocked.configure(f.page->_contents.get());
      assert(!blocked.supplied && !blocked.guard && !blocked.views);
      assert(route(f.page->_contents.get(),false));
    }
    entitlement_value_cftype.value=kCFBooleanTrue;
    Discovery enabled; enabled.configure(f.page->_contents.get());
    assert(enabled.supplied==f.parent && enabled.guard);
  }
  { Fixture f; content::WebContents foreign;
    Discovery other; other.configure(&foreign);
    assert(other.views && !other.supplied);
    Discovery discovery; discovery.configure(f.page->_contents.get());
    assert(!discovery.views && discovery.supplied==f.parent);
    Authenticator active{std::move(discovery.guard)};
    assert(!f.page->_nativeHost.invalidatePlatformPasskey);
    active.dispatch();
    assert(active.calls==1 && f.page->_nativeHost.invalidatePlatformPasskey);
    { Discovery idle; idle.configure(f.page->_contents.get());
      Authenticator other{std::move(idle.guard)};
      other.cancelled_=true; other.dispatch(); assert(!other.calls); }
    active.dispatch();
    assert(active.calls==2 && f.page->_nativeHost.invalidatePlatformPasskey);
    f.parent.attachedSheet=f.dialog;
    f.parent.isKeyWindow=NO;
    active.complete();
    assert(active.results==1 && !f.page->_nativeHost.invalidatePlatformPasskey);
    // Denial can restart conditional discovery before the sheet closes.
    Discovery retry; retry.configure(f.page->_contents.get());
    assert(retry.supplied==f.parent);
    f.parent.attachedSheet=nil;
    f.parent.isKeyWindow=YES;
    Authenticator resumed{std::move(retry.guard)};
    resumed.dispatch();
    assert(resumed.calls==1 && !retry.cancellations);
  }
  { Fixture f;
    auto first=f.watch(AvenWebAuthnWindow(f.page->_contents.get()));
    assert(first.Run(RequestPhase::kPresent));
    assert(first.Run(RequestPhase::kCancel));
    auto next=f.watch(AvenWebAuthnWindow(f.page->_contents.get()));
    assert(next.Run(RequestPhase::kPresent));
    first={};
    assert(f.page->_nativeHost.invalidatePlatformPasskey);
  }
  for (int i=0; i<6; ++i) {
    Fixture f;
    Discovery discovery; discovery.configure(f.page->_contents.get());
    Authenticator auth{std::move(discovery.guard)};
    if (i==0) f.page->_accessLocked=YES;
    if (i==1) f.page->_contents->frame.active=false;
    if (i==2) f.page->_nativeHost.window=nil;
    auth.dispatch();
    assert(auth.calls==(i>=3));
    if (i>=3) {
      content::observer->OnVisibilityChanged(content::Visibility::HIDDEN);
      // Permission completes before the posted cancellation runs.
      auth.dispatch();
      assert(auth.calls==1);
      // A system result (including denial) must not beat owner cancellation.
      auth.complete();
      assert(auth.results==0);
      if (i==4) ++discovery.generation;
      if (i==5) discovery.weak.InvalidateWeakPtrs();
    }
    drain();
    assert(discovery.cancellations==(i<4));
  }
  { Fixture f; auto window=AvenWebAuthnWindow(f.page->_contents.get());
    auto prompt=f.watch(window); assert(prompt.Run(RequestPhase::kPresent));
    content::observer->OnVisibilityChanged(content::Visibility::HIDDEN);
    prompt={}; auto next=f.watch(window);
    drain(); assert(!f.cancelled && next.Run(RequestPhase::kPresent));
  }
  for (int i=0; i<6; ++i) {
    Fixture f; auto window=AvenWebAuthnWindow(f.page->_contents.get());
    auto prompt=f.watch(window);
    assert(prompt.Run(RequestPhase::kPresent));
    content::Page other;
    if (i==0) content::observer->PrimaryPageChanged(other);
    if (i==1) content::observer->OnVisibilityChanged(content::Visibility::HIDDEN);
    if (i==2) content::observer->WebContentsDestroyed();
    if (i==3) [f.page->_nativeHost viewWillMoveToWindow:[NSWindow new]];
    if (i==4) content::observer->RenderFrameDeleted(&f.page->_contents->frame);
    if (i==5) { f.page->_contents->frame.active=false;
      content::NavigationHandle nav; content::observer->DidFinishNavigation(&nav); }
    assert(!f.cancelled && !prompt.Run(RequestPhase::kPresent));
    drain(); assert(f.cancelled==1);
    prompt={}; drain(); assert(f.cancelled==1 && !f.page->_nativeHost.invalidatePlatformPasskey);
  }
  { Fixture f;
    auto window=AvenWebAuthnWindow(f.page->_contents.get());
    NSWindow* replacement=[NSWindow new];
    replacement.isKeyWindow=replacement.isVisible=YES;
    f.page->_nativeHost.window=f.page->_contents->view.window=replacement;
    assert(!f.watch(window).Run(RequestPhase::kPresent));
  }
  { Fixture f; content::WebContents foreign;
    assert(route(f.page->_contents.get(),false));
    assert(!route(&foreign,false));
    assert(route(&foreign,true));
    assert(route(f.page->_contents.get(),true)); }
  { Fixture f; f.start(); f.finish(); drain(); assert(!f.parent.attachedSheet && !f.cancelled); }
  { Fixture f; f.start(); drain(); assert(f.parent.attachedSheet==f.dialog);
    f.finish(); drain(); assert(!f.parent.attachedSheet && !f.cancelled); }
  for (int i=0; i<14; ++i) {
    Fixture f;
    auto window=AvenWebAuthnWindow(f.page->_contents.get());
    if (i==0) f.parent.isKeyWindow=NO;
    f.start();
    if (i==0) f.parent.isKeyWindow=YES;
    if (i==1) f.parent.isKeyWindow=NO;
    if (i==2) f.parent.isVisible=NO;
    if (i==3) f.parent.attachedSheet=[NSWindow new];
    if (i==4) f.page->_closing=YES;
    if (i==5) f.page->_accessLocked=YES;
    if (i==6) f.page->_linkPreview=YES;
    if (i==7) f.page->_visible=NO;
    if (i==8) f.page->_nativeHost.window=[NSWindow new];
    if (i==9) f.page->_contents->view.window=[NSWindow new];
    if (i==10) f.page->_nativeHost.isHiddenOrHasHiddenAncestor=YES;
    if (i==11) f.page->_contents->visibility=content::Visibility::HIDDEN;
    if (i==12) f.page->_contents->frame.active=false;
    if (i==13) owner=nil;
    if (i!=0) assert(!f.watch(window).Run(RequestPhase::kPresent));
    if (i!=0 && i!=12 && i!=13) {
      Discovery discovery; discovery.configure(f.page->_contents.get());
      assert(!discovery.views);
      assert(bool(discovery.supplied)==(i==1 || i==3));
    }
    drain(); assert(!f.dialog.sheetParent && f.cancelled==1);
    if (i==3) assert(f.parent.attachedSheet);
  }
  for (int i=0; i<7; ++i) {
    Fixture f; f.start(); drain(); assert(f.dialog.sheetParent==f.parent);
    content::Page other;
    if (i==0) content::observer->PrimaryPageChanged(other);
    if (i==1) content::observer->OnVisibilityChanged(content::Visibility::HIDDEN);
    if (i==2) content::observer->WebContentsDestroyed();
    if (i==3) [f.page->_nativeHost viewWillMoveToWindow:[NSWindow new]];
    if (i>=4) [f.parent endSheet:f.dialog returnCode:0];
    if (i==5) f.finish();
    if (i==6) f.parent.completion(0);
    assert(!f.parent.attachedSheet && !f.cancelled);
    drain(); assert(f.cancelled==(i==5 ? 0 : 1));
  }
  puts("WebAuthn discovery, platform ownership, route and sheet cases passed");
} }
"""
    fixture = fixture.replace("__CONFIGURE__", configure).replace("__DISPATCH__", dispatch)
    fixture = fixture.replace("__COMPLETE__", complete).replace("__GRANT__", grant)
    fixture = fixture.replace("__MOVE__", move).replace("__LIFETIME__", lifetime)
    fixture = fixture.replace("__PRESENTER__", presenter).replace("__GATE__", gate)
    with tempfile.TemporaryDirectory(prefix="aven-webauthn-") as directory:
        path = Path(directory) / "test.mm"
        path.write_text(fixture)
        binary = path.with_suffix("")
        subprocess.run(
            [
                "xcrun",
                "clang++",
                "-std=c++20",
                "-fobjc-arc",
                "-framework",
                "Foundation",
                "-fsanitize=address,undefined",
                str(path),
                "-o",
                str(binary),
            ],
            check=True,
            timeout=60,
        )
        subprocess.run([str(binary)], check=True, timeout=20)


if __name__ == "__main__":
    main()
