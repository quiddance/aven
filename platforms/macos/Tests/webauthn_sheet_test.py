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
        source.index("class WebAuthnSheet {") : source.index("base::ScopedClosureRunner AvenPresentWebAuthnSheet")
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
    fixture = r"""
#import <Foundation/Foundation.h>
#include <cassert>
#include <functional>
#include <memory>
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
@end
@implementation View
- (void)viewWillMoveToWindow:(NSWindow*)window {}
@end
@interface Host : View
@end
@implementation Host
__MOVE__
@end

#define FROM_HERE 0
namespace base {
struct OnceClosure {
  std::function<void()> fn;
  explicit operator bool() const { return bool(fn); }
  void Run() { std::exchange(fn, nullptr)(); }
};
template<class T> struct WeakPtr {
  std::weak_ptr<T> token;
  explicit operator bool() const { return !token.expired(); }
};
template<class T> struct WeakPtrFactory {
  std::shared_ptr<T> token;
  WeakPtrFactory(T* target) : token(target, [](T*) {}) {}
  auto GetWeakPtr() { return WeakPtr<T>{token}; }
  void InvalidateWeakPtrs() { token.reset(); }
};
template<class T> auto BindOnce(void(T::*fn)(), WeakPtr<T> weak) {
  return [=] { if (auto t = weak.token.lock()) (t.get()->*fn)(); };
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
struct RenderFrameHost {
  bool active = true;
  bool IsActive() { return active; }
  WeakDocumentPtr GetWeakDocumentPtr() { return {this}; }
};
struct WebContents {
  RenderFrameHost frame;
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
  void start() {
    sheet = std::make_unique<WebAuthnSheet>(page->_contents.get(), dialog,
        base::OnceClosure{[this] { ++cancelled; finish(); }});
    assert(!dialog.sheetParent);
  }
  void finish() { if (sheet) { sheet->Dismiss(); sheet.reset(); } }
  ~Fixture() { finish(); drain(); owner=nil; }
};
int main() { @autoreleasepool {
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
  puts("27 WebAuthn route and sheet cases passed");
} }
"""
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
