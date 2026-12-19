"""Run Aven's actual external-app prompt code with isolated, non-UI peers."""

import json
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]


def main():
    source = (ROOT / "platforms/macos/chromium/embedder/aven_engine.mm").read_text()
    start = source.index("namespace {\nclass DocumentPromptLifetime")
    end = source.index("\nbool AvenAllowsCredentialUse", start)
    implementation = source[start:end]
    lock = json.loads((ROOT / "platforms/macos/chromium/lock.json").read_text())
    coordinator = (
        ROOT / ".local/engines" / lock["commit"] / "src/chrome/browser/ui/login/http_auth_coordinator.cc"
    ).read_text()
    gate_start = coordinator.index("  if (!manager\n")
    gate_end = coordinator.index("\n#endif", coordinator.index("    return;\n  }", gate_start))
    gate = coordinator[gate_start:gate_end]
    fixture = r"""
#import <Foundation/Foundation.h>
#include <cassert>
#include <memory>
#include <optional>
#include <string>
#include <functional>
#define CHECK(x) assert(x)
#define BUILDFLAG(x) 1
constexpr int NSModalResponseCancel = 0;
@interface NSWindow : NSObject
@property BOOL isVisible;
@property NSWindow* attachedSheet;
@property NSWindow* sheetParent;
- (void)endSheet:(NSWindow*)sheet returnCode:(int)code;
@end
@implementation NSWindow
- (void)endSheet:(NSWindow*)sheet returnCode:(int)code {}
@end
@interface Host : NSObject
@property NSWindow* window;
@end
@implementation Host
@end
namespace url { struct Origin { bool trusted = true; }; }
struct GURL { std::string GetScheme() const { return "figma"; } };
struct Prefs { bool remember = true; bool GetBoolean(const char*) { return remember; } };
struct Profile {
 bool private_mode = false; Prefs prefs;
 bool IsOffTheRecord() { return private_mode; }
 Prefs* GetPrefs() { return &prefs; }
 static Profile* FromBrowserContext(Profile* p) { return p; }
};
namespace prefs { constexpr const char* kExternalProtocolDialogShowAlwaysOpenCheckbox = "remember"; }
namespace content {
struct WebContents;
struct RenderFrameHost { bool valid = true, active = true; WebContents* contents; bool IsActive() { return active; } };
struct WeakDocumentPtr {
 RenderFrameHost* frame = nullptr;
 RenderFrameHost* AsRenderFrameHostIfValid() const { return frame && frame->valid ? frame : nullptr; }
};
struct ContentsWeakPtr { WebContents* value; explicit operator bool() const { return value; } WebContents* get() const { return value; } };
struct WebContents {
 Profile profile;
 ContentsWeakPtr GetWeakPtr() { return {this}; }
 Profile* GetBrowserContext() { return &profile; }
 WebContents* GetOutermostWebContents() { return this; }
 static WebContents* FromRenderFrameHost(RenderFrameHost* f) { return f->contents; }
};
struct Page {}; struct NavigationHandle {};
enum class Visibility { VISIBLE, HIDDEN };
class WebContentsObserver;
WebContentsObserver* observer = nullptr;
class WebContentsObserver {
 WebContents* contents_;
 public:
 explicit WebContentsObserver(WebContents* c): contents_(c) { observer = this; }
 virtual ~WebContentsObserver() { if (observer == this) observer = nullptr; }
 WebContents* web_contents() const { return contents_; }
 void Observe(WebContents* c) { contents_ = c; }
 virtual void WebContentsDestroyed() {}
 virtual void PrimaryPageChanged(Page&) {}
 virtual void RenderFrameDeleted(RenderFrameHost*) {}
 virtual void DidFinishNavigation(NavigationHandle*) {}
 virtual void OnVisibilityChanged(Visibility) {}
};
}
@interface AVPageImpl : NSObject {
 @public
 BOOL _closing, _accessLocked, _linkPreview, _visible;
 Host* _nativeHost;
 std::unique_ptr<content::WebContents> _contents;
}
@end
@implementation AVPageImpl
@end
AVPageImpl* current_page;
bool owned = true;
AVPageImpl* AvenPageForContents(content::WebContents* c) {
 return owned && current_page && current_page->_contents.get() == c ? current_page : nil;
}
bool AvenOwnsWebContents(content::WebContents* c) { return AvenPageForContents(c) != nil; }
namespace base {
 NSString* SysUTF16ToNSString(std::u16string_view) { return @"Fixture"; }
 std::u16string SysNSStringToUTF16(NSString* s) { return s ? u"credential" : u""; }
 template<class T> struct WeakPtr {
  T* pointer; std::shared_ptr<bool> alive;
  explicit operator bool() const { return *alive; }
  T* operator->() const { assert(*alive); return pointer; }
 };
 template<class T> struct WeakPtrFactory {
  T* pointer; std::shared_ptr<bool> alive = std::make_shared<bool>(true);
  explicit WeakPtrFactory(T* p): pointer(p) {}
  ~WeakPtrFactory() { InvalidateWeakPtrs(); }
  WeakPtr<T> GetWeakPtr() { return {pointer, alive}; }
  void InvalidateWeakPtrs() { *alive = false; }
 };
}
template<class T> using raw_ptr = T*;
namespace net { struct AuthChallengeInfo {}; }
namespace content { struct LoginDelegate { using LoginAuthRequiredCallback = std::function<void(bool)>; }; }
namespace password_manager {
struct HttpAuthObserver {
 virtual void OnAutofillDataAvailable(std::u16string_view, std::u16string_view) = 0;
 virtual void OnLoginModelDestroying() = 0;
};
struct HttpAuthManager {
 HttpAuthObserver* observer = nullptr;
 void SetObserverAndDeliverCredentials(HttpAuthObserver* o, int) { observer = o; o->OnAutofillDataAvailable(u"saved", u"password"); }
 void DetachObserver(HttpAuthObserver* o) { assert(observer == o); observer = nullptr; }
};
}
struct LoginHandler {
 struct LoginModelData { password_manager::HttpAuthManager* model; int* form; };
 content::WebContents* contents;
 content::LoginDelegate::LoginAuthRequiredCallback callback;
 LoginHandler(const net::AuthChallengeInfo&, content::WebContents* c, content::LoginDelegate::LoginAuthRequiredCallback cb): contents(c), callback(std::move(cb)) {}
 virtual ~LoginHandler() = default;
 std::function<void()> on_prepare;
 void PrepareForDestruction() {
  callback = nullptr;
  if (on_prepare) on_prepare();
 }
 content::WebContents* web_contents() { return contents; }
 virtual bool BuildViewImpl(const std::u16string&, const std::u16string&, LoginModelData*) = 0;
 virtual void CloseDialog() = 0;
 void SetAuth(std::u16string_view username, std::u16string_view password) {
  assert(!username.empty() && !password.empty());
  if (!callback) return;
  auto cb = std::move(callback); CloseDialog(); cb(true);
 }
 void CancelAuth(bool) { if (!callback) return; auto cb = std::move(callback); CloseDialog(); cb(false); }
};
NSWindow* sheet;
void (^authentication_reply)(NSString*, NSString*);
int fills;
NSWindow* ShowAuthentication(NSWindow*, NSString*, NSString*, void (^cb)(NSString*, NSString*)) {
 authentication_reply = cb; sheet = [NSWindow new]; return sheet;
}
void FillAuthentication(NSWindow*, NSString*, NSString*) { ++fills; }
NSWindow* (*show_authentication_prompt_ui)(NSWindow*, NSString*, NSString*, void (^)(NSString*, NSString*)) = ShowAuthentication;
void (*fill_authentication_prompt_ui)(NSWindow*, NSString*, NSString*) = FillAuthentication;

namespace gfx { void ElideString(const std::u16string& s, int, std::u16string* out) { *out = s; } }
namespace url_formatter { std::u16string FormatOriginForSecurityDisplay(const url::Origin&) { return u"https://fixture.test"; } }
struct ExternalProtocolHandler {
 enum BlockState { DONT_BLOCK, BLOCK };
 static inline int launches = 0, saves = 0;
 static bool MayRememberAllowDecisionsForThisOrigin(const url::Origin* o) { return o && o->trusted; }
 static void RecordHandleStateMetrics(bool, BlockState) {}
 static void SetBlockState(const std::string& scheme, const url::Origin& origin, BlockState s, Profile* p) {
  assert(scheme == "figma" && origin.trusted && s == DONT_BLOCK && !p->private_mode); ++saves;
 }
 static void LaunchUrlWithoutSecurityCheck(const GURL&, content::WebContents*, content::WeakDocumentPtr doc) {
  assert(doc.AsRenderFrameHostIfValid()); ++launches;
 }
};
void (^reply)(BOOL, BOOL);
bool offered_remember;
NSWindow* Show(NSWindow*, NSString*, NSString*, BOOL remember, void (^completion)(BOOL, BOOL)) {
 offered_remember = remember; reply = completion; sheet = [NSWindow new]; return sheet;
}
NSWindow* (*show_external_application_prompt_ui)(NSWindow*, NSString*, NSString*, BOOL, void (^)(BOOL, BOOL)) = Show;
__IMPLEMENTATION__
struct AuthFlowGate {
 struct Contents { content::WebContents* value; content::WebContents* get() { return value; } } web_contents_;
 struct Reply { bool cancelled = false; void Run(std::nullopt_t) { cancelled = true; } } callback_;
 bool manager = false, proceeded = false;
 void Check() {
__AUTH_GATE__
  proceeded = true;
 }
};
struct Fixture {
 AVPageImpl* page = [AVPageImpl new];
 NSWindow* window = [NSWindow new];
 content::RenderFrameHost frame;
 std::optional<url::Origin> origin = url::Origin{};
 Fixture() {
  owned = true; current_page = page; reply = nil; offered_remember = false;
  show_external_application_prompt_ui = Show;
  ExternalProtocolHandler::launches = ExternalProtocolHandler::saves = 0;
  page->_contents = std::make_unique<content::WebContents>();
  page->_visible = YES; window.isVisible = YES;
  page->_nativeHost = [Host new]; page->_nativeHost.window = window;
  frame.contents = page->_contents.get();
 }
 ~Fixture() { reply = nil; sheet = nil; current_page = nil; }
 bool Present(std::u16string name = u"Figma") {
  return AvenShowExternalProtocolDialog(GURL{}, page->_contents.get(), origin, {&frame}, name);
 }
 void Denied() { assert(Present() && !reply && ExternalProtocolHandler::launches == 0); }
 void Reply(bool accepted, bool remember) { assert(reply); reply(accepted, remember); }
 void NoEffects() { assert(ExternalProtocolHandler::launches == 0 && ExternalProtocolHandler::saves == 0); }
};
int main() { @autoreleasepool {
 { Fixture f; owned = false; assert(!f.Present() && !reply); }
 { Fixture f; f.page->_accessLocked = YES; f.Denied(); }
 { Fixture f; f.page->_closing = YES; f.Denied(); }
 { Fixture f; f.page->_linkPreview = YES; f.Denied(); }
 { Fixture f; f.page->_visible = NO; f.Denied(); }
 { Fixture f; f.window.isVisible = NO; f.Denied(); }
 { Fixture f; f.window.attachedSheet = [NSWindow new]; f.Denied(); }
 { Fixture f; f.frame.valid = false; f.Denied(); }
 { Fixture f; f.frame.active = false; f.Denied(); }
 { Fixture f; content::WebContents other; f.frame.contents = &other; f.Denied(); }
 { Fixture f; show_external_application_prompt_ui = nullptr; f.Denied(); }
 { Fixture f; assert(f.Present(u"") && !reply); }
 { Fixture f; f.Present(); assert(offered_remember); f.Reply(false, true); f.NoEffects(); }
 { Fixture f; f.Present(); f.Reply(true, false); assert(ExternalProtocolHandler::launches == 1 && ExternalProtocolHandler::saves == 0); }
 { Fixture f; f.Present(); f.Reply(true, true); assert(ExternalProtocolHandler::launches == 1 && ExternalProtocolHandler::saves == 1);
   f.Reply(true, true); assert(ExternalProtocolHandler::launches == 1 && ExternalProtocolHandler::saves == 1); }
 for (int mode = 0; mode != 4; ++mode) {
  Fixture f;
  if (mode == 0) f.page->_contents->profile.private_mode = true;
  if (mode == 1) f.origin->trusted = false;
  if (mode == 2) f.origin.reset();
  if (mode == 3) f.page->_contents->profile.prefs.remember = false;
  f.Present(); assert(!offered_remember); f.Reply(true, true);
  assert(ExternalProtocolHandler::launches == 1 && ExternalProtocolHandler::saves == 0);
 }
 for (int event = 0; event != 9; ++event) {
  Fixture f; f.Present(); assert(reply);
  if (event == 0) content::observer->WebContentsDestroyed();
  if (event == 1) { content::Page p; content::observer->PrimaryPageChanged(p); }
  if (event == 2) content::observer->RenderFrameDeleted(&f.frame);
  if (event == 3) content::observer->OnVisibilityChanged(content::Visibility::HIDDEN);
  if (event == 4) { f.frame.valid = false; content::observer->DidFinishNavigation(nullptr); }
  if (event == 5) f.page->_accessLocked = YES;
  if (event == 6) f.page->_visible = NO;
  if (event == 7) f.window.isVisible = NO;
  if (event == 8) f.page->_nativeHost.window = [NSWindow new];
  f.Reply(true, true); f.NoEffects();
 }
 puts("External app prompt: 28 admission, consent, persistence and lifetime cases passed");
 for (int mode = 0; mode != 8; ++mode) {
  Fixture f; authentication_reply = nil; fills = 0;
  int accepted = 0, cancelled = 0;
  auto handler = AvenCreateLoginHandler({}, f.page->_contents.get(), [&](bool allowed) { allowed ? ++accepted : ++cancelled; });
  password_manager::HttpAuthManager model; int form = 0;
  LoginHandler::LoginModelData data{&model, &form};
  if (mode == 0) f.page->_accessLocked = YES;
  bool shown = handler->BuildViewImpl(u"server", u"explanation", &data);
  if (mode == 0) { assert(!shown && !authentication_reply && !model.observer); continue; }
  assert(shown && authentication_reply && model.observer && fills == 1);
  if (mode == 2) f.page->_accessLocked = YES;
  if (mode == 3) content::observer->OnVisibilityChanged(content::Visibility::HIDDEN);
  if (mode == 4) { content::Page page; content::observer->PrimaryPageChanged(page); }
  if (mode == 5) {
   bool prepared = false;
   handler->on_prepare = [&] {
    assert(model.observer && content::observer->web_contents() == f.page->_contents.get());
    prepared = true;
   };
   handler.reset();
   assert(prepared);
  }
  if (mode == 6) f.page->_nativeHost.window = [NSWindow new];
  authentication_reply(mode == 7 ? nil : @"name", @"password");
  NSDate* deadline = [NSDate dateWithTimeIntervalSinceNow:0.02];
  while ([deadline timeIntervalSinceNow] > 0) [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:deadline];
  assert(accepted == (mode == 1 ? 1 : 0));
  assert(cancelled == (mode == 1 || mode == 5 ? 0 : 1));
  assert(!model.observer);
  authentication_reply = nil;
 }
 puts("HTTP authentication: 8 consent, autofill and lifetime cases passed");
 for (bool has_manager: {false, true}) for (bool aven: {false, true}) {
  Fixture f; owned = aven;
  AuthFlowGate gate; gate.web_contents_ = {f.page->_contents.get()}; gate.manager = has_manager; gate.Check();
  assert(gate.proceeded == (has_manager || aven));
  assert(gate.callback_.cancelled == !(has_manager || aven));
 }
 puts("HTTP authentication: 4 upstream coordinator routing cases passed");
} }
"""
    with tempfile.TemporaryDirectory(prefix="aven-external-protocol-") as directory:
        path = Path(directory)
        source_path = path / "test.mm"
        source_path.write_text(fixture.replace("__IMPLEMENTATION__", implementation).replace("__AUTH_GATE__", gate))
        binary = path / "test"
        subprocess.run(
            [
                "xcrun",
                "clang++",
                "-std=c++20",
                "-fobjc-arc",
                "-fblocks",
                "-framework",
                "Foundation",
                "-fsanitize=address,undefined",
                str(source_path),
                "-o",
                str(binary),
            ],
            check=True,
            timeout=60,
        )
        subprocess.run([str(binary)], check=True, timeout=20)


if __name__ == "__main__":
    main()
