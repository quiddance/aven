"""Exercise the actual address-prompt route with non-UI boundary doubles."""

import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]


def main():
    source = (ROOT / "platforms/macos/chromium/embedder/aven_engine.mm").read_text()
    lifetime = source[source.index("namespace {\nclass DocumentPromptLifetime") :]
    lifetime = lifetime[: lifetime.index("\nbool AvenShowExternalProtocolDialog")]
    policy = source[source.index("bool AvenAllowsCredentialUse(") : source.index("bool AvenOfferPasswordSave(")]
    implementation = source[source.index("void AvenOfferAddressSave(") : source.index("bool AvenUpdateDevTools(")]
    shared = (ROOT / "platforms/desktop/chromium/local_form_policy.h").read_text()
    policy += shared[shared.index("namespace aven {") : shared.index("inline void DismissPasswordSuggestions")] + "}\n"
    patch = (ROOT / "platforms/macos/chromium/patches/native-ui.patch").read_text()
    assert "+    AvenOfferAddressSave(web_contents(), profile, original_profile," in patch
    assert "+                         save_address_bubble_type, std::move(callback));\n+    return;" in patch
    fixture = r"""
#import <Foundation/Foundation.h>
#include <cassert>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#define CHECK(x) assert(x)
constexpr int NSModalResponseCancel = 0;
void (^reply)(NSString*);
@interface NSWindow : NSObject
@property BOOL isVisible;
@property BOOL isKeyWindow;
@property NSWindow* attachedSheet;
@property NSWindow* sheetParent;
- (void)endSheet:(NSWindow*)sheet returnCode:(int)code;
@end
@implementation NSWindow
- (void)endSheet:(NSWindow*)sheet returnCode:(int)code { if (reply) reply(nil); }
@end
@interface Host : NSObject
@property NSWindow* window;
@end
@implementation Host
@end
namespace url {
constexpr const char* kHttpsScheme = "https";
struct Origin {
 std::string protocol = "https", host = "fixture.test";
 std::string scheme() const { return protocol; }
 std::string Serialize() const { return protocol + "://" + host; }
 bool operator==(const Origin&) const = default;
};
}
struct Prefs { bool enabled = true; };
struct Profile {
 bool private_mode = false; Prefs prefs;
 bool IsOffTheRecord() { return private_mode; }
 Prefs* GetPrefs() { return &prefs; }
 static Profile* FromBrowserContext(Profile* p) { return p; }
};
namespace content {
struct WeakDocumentPtr;
struct RenderFrameHost {
 bool valid = true, active = true; url::Origin origin;
 bool IsActive() { return active; }
 url::Origin GetLastCommittedOrigin() { return origin; }
 WeakDocumentPtr GetWeakDocumentPtr();
};
struct WeakDocumentPtr {
 RenderFrameHost* frame;
 RenderFrameHost* AsRenderFrameHostIfValid() const { return frame && frame->valid ? frame : nullptr; }
};
WeakDocumentPtr RenderFrameHost::GetWeakDocumentPtr() { return {this}; }
struct WebContents {
 Profile profile; RenderFrameHost frame; bool secure = true;
 Profile* GetBrowserContext() { return &profile; }
 RenderFrameHost* GetPrimaryMainFrame() { return &frame; }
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
namespace security_state { enum Level { INSECURE, SECURE }; }
namespace chrome_security_state {
security_state::Level GetSecurityLevel(content::WebContents* c) {
 return c->secure ? security_state::SECURE : security_state::INSECURE;
}
}
@protocol AVEngineEvents <NSObject>
- (BOOL)canSaveProfileEntry:(NSURL*)url page:(id)page profile:(NSString*)profile;
- (void)saveProfileFields:(NSDictionary*)fields url:(NSURL*)url page:(id)page profile:(NSString*)profile;
@end
@interface Engine : NSObject <AVEngineEvents>
@property BOOL supported;
@property int saved;
@property id<AVEngineEvents> eventSink;
@end
@implementation Engine
- (BOOL)canSaveProfileEntry:(NSURL*)url page:(id)page profile:(NSString*)profile {
 return _supported && [url.host isEqual:@"fixture.test"] && page && [profile isEqual:@"profile"];
}
- (void)saveProfileFields:(NSDictionary*)fields url:(NSURL*)url page:(id)page profile:(NSString*)profile {
 assert([fields[@"email"] isEqual:@"test@example.test"] && [fields[@"country"] isEqual:@"US"]);
 ++_saved;
}
@end
@interface AVPageImpl : NSObject {
 @public
 BOOL _closing, _accessLocked, _visible, _linkPreview;
 Host* _nativeHost;
 Engine* _engine;
 NSString* _profileID;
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
bool AvenIsLinkPreview(content::WebContents*) { return current_page->_linkPreview; }
namespace base {
NSString* SysUTF16ToNSString(const std::u16string& s) {
 return [[NSString alloc] initWithCharacters:reinterpret_cast<const unichar*>(s.data()) length:s.size()];
}
NSString* SysUTF8ToNSString(const std::string& s) { return [NSString stringWithUTF8String:s.c_str()]; }
}
namespace autofill {
enum FieldType { EMAIL_ADDRESS, PHONE_HOME_WHOLE_NUMBER, NAME_FULL, ADDRESS_HOME_LINE1, ADDRESS_HOME_LINE2,
 ADDRESS_HOME_CITY, ADDRESS_HOME_STATE, ADDRESS_HOME_ZIP, ADDRESS_HOME_COUNTRY };
struct AutofillProfile {
 enum class RecordType { kLocalOrSyncable, kAccount };
 RecordType type = RecordType::kLocalOrSyncable;
 std::u16string address = u"Test Person\nStreet 1\nUnit 2\nCity 12345\nCountry";
 std::u16string GetRawInfo(FieldType) const { return u"US"; }
 RecordType record_type() const { return type; }
 std::u16string GetInfo(FieldType field, const std::string&) const {
  return field == EMAIL_ADDRESS ? u"test@example.test" : u"+1 555 0100";
 }
};
std::u16string GetEnvelopeStyleAddress(const AutofillProfile& p, const std::string&, bool recipient, bool country) {
 assert(recipient && country); return p.address;
}
struct AutofillClient {
 enum class SaveAddressBubbleType { kSave, kMigrateToAccount, kHomeWorkNameEmailMerge };
 enum class AddressPromptUserDecision { kAutoDeclined, kAccepted, kDeclined, kIgnored };
 struct AddressProfileSavePromptCallback {
  std::function<void(AddressPromptUserDecision)> fn;
  bool is_null() const { return !fn; }
  void Run(AddressPromptUserDecision d, std::nullopt_t) {
   auto callback = std::exchange(fn, nullptr); assert(callback); callback(d);
  }
 };
};
namespace prefs { bool IsAutofillProfileEnabled(Prefs* p) { return p->enabled; } }
}
struct Locale {
 Locale* application_locale_storage() { return this; }
 Locale GetTag() { return {}; }
 std::string_view tag_string() { return "en-US"; }
 Locale* GetFeatures() { return this; }
} process;
Locale* g_browser_process = &process;
NSWindow* sheet;
NSString *title, *message, *shown_origin, *accept;
int presentation = 0;
NSWindow* Show(NSWindow* parent, NSString* t, NSString* m, NSString* o, NSString* input,
               NSString* a, NSString* cancel, BOOL destructive, BOOL guarded, void (^cb)(NSString*)) {
 assert(!input && cancel && !destructive && guarded);
 title=t; message=m; shown_origin=o; accept=a; reply=cb;
 if (presentation == 1) return nil;
 if (presentation == 2) { cb(nil); return nil; }
 sheet=[NSWindow new]; sheet.sheetParent=parent; return sheet;
}
NSWindow* (*show_web_prompt_ui)(NSWindow*,NSString*,NSString*,NSString*,NSString*,NSString*,NSString*,BOOL,BOOL,void (^)(NSString*)) = Show;
__IMPLEMENTATION__
using Client=autofill::AutofillClient;
using Decision=Client::AddressPromptUserDecision;
struct Fixture {
 AVPageImpl* page=[AVPageImpl new]; NSWindow* window=[NSWindow new];
 autofill::AutofillProfile profile, original;
 int calls=0; Decision decision=Decision::kIgnored;
 Fixture() {
  owned=true; current_page=page; reply=nil; presentation=0; show_web_prompt_ui=Show;
  page->_contents=std::make_unique<content::WebContents>(); page->_visible=YES;
  window.isVisible=YES; window.isKeyWindow=YES;
  page->_nativeHost=[Host new]; page->_nativeHost.window=window;
  original.address=u"Previous Person\nPrevious Street\nPrevious City\nCountry";
 }
 ~Fixture() { reply=nil; sheet=nil; current_page=nil; }
 content::WebContents* contents() { return page->_contents.get(); }
 void Present(bool update=false, Client::SaveAddressBubbleType type=Client::SaveAddressBubbleType::kSave) {
  AvenOfferAddressSave(contents(),profile,update?&original:nullptr,type,{[this](Decision d){++calls;decision=d;}});
 }
 void Check(Decision expected) { assert(calls==1 && decision==expected); }
};
int main() { @autoreleasepool {
 for (bool update: {false,true}) {
  Fixture f; f.Present(update); assert(reply && f.calls==0);
  assert([title isEqualToString:update?@"Update address?":@"Save address?"]);
  assert([accept isEqualToString:update?@"Update Address":@"Save Address"]);
  assert([shown_origin isEqualToString:@"https://fixture.test"]);
  for (NSString* part in @[@"Unit 2",@"City 12345",@"Country",@"test@example.test",@"+1 555 0100"])
   assert([message containsString:part]);
  assert([message containsString:@"Previous City"]==update);
  reply(@""); f.Check(Decision::kAccepted); reply(@""); f.Check(Decision::kAccepted);
 }
 { Fixture f; f.Present(); reply(nil); f.Check(Decision::kDeclined); }
 for (int mode=0; mode!=15; ++mode) {
  Fixture f;
  if(mode==0) owned=false;
  if(mode==1) f.page->_closing=YES;
  if(mode==2) f.page->_accessLocked=YES;
  if(mode==3) f.page->_visible=NO;
  if(mode==4) f.window.isKeyWindow=NO;
  if(mode==5) f.window.attachedSheet=[NSWindow new];
  if(mode==6) show_web_prompt_ui=nullptr;
  if(mode==7) f.contents()->profile.private_mode=true;
  if(mode==8) f.contents()->frame.origin.protocol="http";
  if(mode==9) f.contents()->secure=false;
  if(mode==10) f.page->_linkPreview=YES;
  if(mode==11) f.contents()->profile.prefs.enabled=false;
  if(mode==12) f.profile.type=autofill::AutofillProfile::RecordType::kAccount;
  if(mode==13) f.original.type=autofill::AutofillProfile::RecordType::kAccount;
  f.Present(mode==13,mode==14?Client::SaveAddressBubbleType::kMigrateToAccount:Client::SaveAddressBubbleType::kSave);
  f.Check(Decision::kAutoDeclined); assert(!reply);
 }
 for (int event=0; event!=13; ++event) {
  Fixture f; f.Present(); assert(reply); auto* contents=f.contents();
  if(event==0) content::observer->WebContentsDestroyed();
  if(event==1) { content::Page p; content::observer->PrimaryPageChanged(p); }
  if(event==2) content::observer->RenderFrameDeleted(&contents->frame);
  if(event==3) content::observer->OnVisibilityChanged(content::Visibility::HIDDEN);
  if(event==4) { contents->frame.valid=false; content::observer->DidFinishNavigation(nullptr); }
  if(event==5) f.page->_accessLocked=YES;
  if(event==6) f.page->_visible=NO;
  if(event==7) f.window.isVisible=NO;
  if(event==8) f.page->_nativeHost.window=[NSWindow new];
  if(event==9) contents->profile.prefs.enabled=false;
  if(event==10) contents->frame.origin.host="different.test";
  if(event==11) f.page->_closing=YES;
  if(event==12) { content::observer->WebContentsDestroyed(); current_page=nil; f.page=nil; }
  reply(@""); f.Check(Decision::kIgnored); reply(@""); f.Check(Decision::kIgnored);
 }
 for(int mode: {1,2}) { Fixture f; presentation=mode; f.Present(); f.Check(mode==1?Decision::kIgnored:Decision::kDeclined); }
 { Fixture f; f.Present(); content::observer->OnVisibilityChanged(content::Visibility::VISIBLE);
  content::observer->DidFinishNavigation(nullptr); reply(@""); f.Check(Decision::kAccepted); }
 for (int scenario = 0; scenario != 4; ++scenario) {
  Fixture f;
  Engine* sink = [Engine new];
  f.page->_engine = [Engine new];
  f.page->_engine.eventSink = sink;
  f.page->_profileID = @"profile";
  sink.supported = scenario != 0;
  f.Present(scenario == 2);
  reply(scenario == 1 ? nil : @"");
  f.Check(scenario == 1 ? Decision::kDeclined : scenario == 3 ? Decision::kIgnored : Decision::kAccepted);
  reply(@"");
  assert(sink.saved == (scenario == 3 ? 1 : 0));
 }
 puts("Address save: 38 actual-source admission, full-detail, save/update, cancellation and lifetime cases passed");
} }
"""
    with tempfile.TemporaryDirectory(prefix="aven-address-save-") as directory:
        path = Path(directory)
        source_path = path / "test.mm"
        source_path.write_text(fixture.replace("__IMPLEMENTATION__", lifetime + policy + implementation))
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
